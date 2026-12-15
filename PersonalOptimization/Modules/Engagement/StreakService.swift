import Foundation
import SwiftData
import os

enum StreakServiceError: LocalizedError {
    case noFreezesAvailable
    case alreadyCompletedToday

    var errorDescription: String? {
        switch self {
        case .noFreezesAvailable: return "No streak freezes left this month."
        case .alreadyCompletedToday: return "Today is already completed for this domain."
        }
    }
}

/// Per-domain streak engine with freeze inventory, monthly reset, and travel/sick day grace.
///
/// Day-completion source of truth (per domain), evaluated at recompute time:
/// - workout: a `WorkoutEvent.completed == true` row exists for that day
/// - fasting: `DailyLog.fastEnd != nil` for that day
/// - hydration: `DailyLog.waterOz` >= the day's hydration target minimum
/// - learning: ProtocolRules.learningDone (any module clears its threshold, or 20 total minutes)
/// - protocolAdherence: every other domain that was scheduled for that day completed
///   (fasting + hydration + learning + workout-on-training-weekdays; decision 018)
///
/// Grace mechanisms (any of these also count a day as completed):
/// - `userProfile.sickDayActiveUntil` covers the day
/// - `userProfile.travelModeActiveUntil` covers the day
/// - a `FreezeApplication` exists for the domain on that day
///   (workout domain may instead have `WorkoutEvent` with `source == .freeze|.travel|.sickDay`)
///
/// Auto rest days (workout domain only): any ISO weekday with no training block in the
/// user's schedule template bridges the streak without incrementing it. A missed rest day
/// does not break the chain; a completed workout on a rest day still records a
/// `WorkoutEvent` but the streak count reflects scheduled-training-day adherence.
/// Falls back to Sat/Sun when the schedule is empty (e.g., in tests without seeded data).
@MainActor
final class StreakService {
    static let maxFreezesPerMonth: Int = 2

    private let modelContext: ModelContext
    private let timezone: TimeZone
    private let hydrationTargets: HydrationTargetsOz?
    private let logger = Logger.app

    init(modelContext: ModelContext,
         timezone: TimeZone = TimeZone.current,
         hydrationTargets: HydrationTargetsOz? = nil) {
        self.modelContext = modelContext
        self.timezone = timezone
        self.hydrationTargets = hydrationTargets
    }

    // MARK: - Public API

    /// Recomputes and persists the StreakCounter for `domain`.
    @discardableResult
    func recompute(domain: StreakDomain, asOf: Date = Date()) throws -> StreakCounter {
        let counter = upsertCounter(domain: domain)
        applyMonthlyResetIfNeeded(counter: counter, asOf: asOf)

        let history = try buildCompletionHistory(domain: domain, asOf: asOf)
        let cal = domainCalendar()
        let today = cal.startOfDay(for: asOf)
        let restDays = autoRestDays(domain: domain)

        var current = 0
        if history[today] == true { current = 1 }
        // Today is in-progress: a missed today doesn't break the chain. Past days must be
        // either completed or auto-rest (weekend for workout) to keep the chain alive.
        var cursor = cal.date(byAdding: .day, value: -1, to: today) ?? today
        let maxLookback = 730
        for _ in 0..<maxLookback {
            if history[cursor] == true {
                current += 1
            } else if restDays.contains(isoWeekday(for: cursor)) {
                // rest day bridges the streak without incrementing
            } else {
                break
            }
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        let longest = computeLongest(history: history, restDays: restDays, calendar: cal)
        let lastCompleted = mostRecentCompletedDay(history: history)

        counter.currentStreak = current
        counter.longestStreak = max(counter.longestStreak, longest)
        counter.lastCompletedDate = lastCompleted
        try modelContext.save()
        logger.info("Streak \(domain.rawValue, privacy: .public) current=\(current, privacy: .public) longest=\(counter.longestStreak, privacy: .public)")
        return counter
    }

    /// Public read of the completed-day set for `domain` (start-of-day keys in
    /// the user's calendar). Reuses the exact completion rules `recompute` uses
    /// so instrumentation (EngagementMetricsService) never drifts from the
    /// streak engine. Pure read; does not mutate or persist.
    func completedDays(domain: StreakDomain, asOf: Date = Date()) throws -> Set<Date> {
        let history = try buildCompletionHistory(domain: domain, asOf: asOf)
        return Set(history.compactMap { $0.value ? $0.key : nil })
    }

    /// Spends one freeze on `domain` to mark today completed.
    @discardableResult
    func applyFreeze(domain: StreakDomain, asOf: Date = Date()) throws -> StreakCounter {
        let counter = upsertCounter(domain: domain)
        applyMonthlyResetIfNeeded(counter: counter, asOf: asOf)
        guard counter.freezesAvailable > 0 else {
            throw StreakServiceError.noFreezesAvailable
        }
        let cal = domainCalendar()
        let today = cal.startOfDay(for: asOf)

        if domain == .workout {
            // For workouts use the WorkoutEvent ledger so character/master metric also see it.
            modelContext.insert(WorkoutEvent(date: today, completed: true, source: .freeze))
        } else {
            modelContext.insert(FreezeApplication(domain: domain, date: today))
        }

        counter.freezesAvailable -= 1
        counter.freezesUsedThisMonth += 1
        try modelContext.save()
        return try recompute(domain: domain, asOf: asOf)
    }

    /// Duolingo-style auto-grace (build sheet Gap 2: forgiveness from day one).
    /// If YESTERDAY would otherwise break `domain`'s streak and a freeze is
    /// available, spends one freeze to protect it. Honest by construction: it
    /// records a `FreezeApplication` (or a `WorkoutEvent` source=.freeze for the
    /// workout domain), never a fake completion; it draws from the finite monthly
    /// pool; and it returns the protected day so the UI can surface it. Run once
    /// at launch.
    ///
    /// Only fires when it actually SAVES a chain: it requires the streak to have
    /// been alive through the day before yesterday, so it never spends a freeze
    /// on a zero streak or revives a multi-day lapse. Idempotent: a day already
    /// completed or grace-covered is skipped.
    @discardableResult
    func autoApplyGraceIfNeeded(domain: StreakDomain = .protocolAdherence, asOf: Date = Date()) throws -> Date? {
        let counter = upsertCounter(domain: domain)
        applyMonthlyResetIfNeeded(counter: counter, asOf: asOf)
        guard counter.freezesAvailable > 0 else { return nil }

        let cal = domainCalendar()
        let today = cal.startOfDay(for: asOf)
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: today),
              let dayBefore = cal.date(byAdding: .day, value: -2, to: today) else { return nil }

        let history = try buildCompletionHistory(domain: domain, asOf: asOf)
        let restDays = autoRestDays(domain: domain)

        // Nothing to protect if yesterday is already done/covered or is a rest day.
        if history[yesterday] == true { return nil }
        if restDays.contains(isoWeekday(for: yesterday)) { return nil }
        // Only protect a real chain: the streak must have been alive through the
        // day before yesterday. Otherwise this is a fresh miss, not a save.
        guard streakAlive(endingAt: dayBefore, history: history, restDays: restDays, calendar: cal) else { return nil }
        // The chain actually leans on the most recent COMPLETED day at/behind
        // dayBefore (rest days only bridge). Auto-grace bridges a SINGLE off-day
        // after a GENUINELY completed day; if that anchor was itself only kept
        // alive by grace, refuse, so a multi-day lapse cannot chain through and
        // drain the pool even when a rest day separates the two misses.
        if let anchor = resolveAnchor(from: dayBefore, history: history, restDays: restDays, calendar: cal),
           dayIsGraceCovered(domain: domain, day: anchor) {
            return nil
        }

        if domain == .workout {
            modelContext.insert(WorkoutEvent(date: yesterday, completed: true, source: .freeze))
        } else {
            modelContext.insert(FreezeApplication(domain: domain, date: yesterday))
        }
        counter.freezesAvailable -= 1
        counter.freezesUsedThisMonth += 1
        try modelContext.save()
        try recompute(domain: domain, asOf: asOf)
        logger.info("Auto-grace protected \(domain.rawValue, privacy: .public) for yesterday; freezes left=\(counter.freezesAvailable, privacy: .public)")
        return yesterday
    }

    /// True when `day` was kept alive by a grace mechanism (a FreezeApplication
    /// for non-workout domains, or a grace-sourced WorkoutEvent for the workout
    /// domain) rather than a genuine completion. Used so auto-grace cannot anchor
    /// on a previously-graced day and chain through a multi-day lapse.
    private func dayIsGraceCovered(domain: StreakDomain, day: Date) -> Bool {
        let cal = domainCalendar()
        let d = cal.startOfDay(for: day)
        if domain == .workout {
            let graceSources: Set<String> = [
                WorkoutEventSource.freeze.rawValue,
                WorkoutEventSource.travel.rawValue,
                WorkoutEventSource.sickDay.rawValue
            ]
            let events = modelContext.fetchOrEmpty(
                FetchDescriptor<WorkoutEvent>(predicate: #Predicate<WorkoutEvent> { $0.date == d })
            )
            return events.contains { graceSources.contains($0.source) }
        } else {
            let key = domain.rawValue
            let freezes = modelContext.fetchOrEmpty(
                FetchDescriptor<FreezeApplication>(predicate: #Predicate<FreezeApplication> { $0.domain == key && $0.date == d })
            )
            return !freezes.isEmpty
        }
    }

    /// Walks rest days back from `day` to the most recent COMPLETED day the chain
    /// leans on (mirrors `streakAlive`'s traversal). Returns nil when no completed
    /// anchor is reachable. For domains without rest days this just returns `day`
    /// when it is completed.
    private func resolveAnchor(from day: Date, history: [Date: Bool], restDays: Set<Int>, calendar: Calendar) -> Date? {
        var cursor = day
        for _ in 0..<730 {
            if history[cursor] == true { return cursor }
            if restDays.contains(isoWeekday(for: cursor)) {
                guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { return nil }
                cursor = prev
                continue
            }
            return nil
        }
        return nil
    }

    /// True when `domain`'s chain was alive ending at `day`: either `day` is
    /// completed, or it is a rest day that bridges back to a completed day.
    private func streakAlive(endingAt day: Date, history: [Date: Bool], restDays: Set<Int>, calendar: Calendar) -> Bool {
        var cursor = day
        for _ in 0..<730 {
            if history[cursor] == true { return true }
            if restDays.contains(isoWeekday(for: cursor)) {
                guard let prev = calendar.date(byAdding: .day, value: -1, to: cursor) else { return false }
                cursor = prev
                continue
            }
            return false
        }
        return false
    }

    /// Resets the per-month freeze counter when the calendar month changes.
    /// Idempotent within the same month.
    func resetMonthlyFreezes(asOf: Date = Date()) throws {
        let cal = domainCalendar()
        let monthAnchor = cal.date(from: cal.dateComponents([.year, .month], from: asOf)) ?? asOf
        for domain in StreakDomain.allCases {
            let counter = upsertCounter(domain: domain)
            if counter.freezeMonthAnchor != monthAnchor {
                counter.freezesAvailable = StreakService.maxFreezesPerMonth
                counter.freezesUsedThisMonth = 0
                counter.freezeMonthAnchor = monthAnchor
            }
        }
        try modelContext.save()
    }

    /// Marks today's WorkoutEvent ledger so all the workout-related domains read as completed.
    func recordWorkoutLedger(date: Date, source: WorkoutEventSource, sourceID: UUID? = nil) throws {
        let cal = domainCalendar()
        let day = cal.startOfDay(for: date)
        let event = WorkoutEvent(date: day, completed: true, source: source, sourceID: sourceID)
        modelContext.insert(event)
        try modelContext.save()
    }

    /// Activates sick day for today: writes a WorkoutEvent (source=sickDay) plus
    /// FreezeApplication rows for non-workout domains, and sets profile.sickDayActiveUntil
    /// so banners and mascot reason can reflect the state.
    func activateSickDay(asOf: Date = Date()) throws {
        let cal = domainCalendar()
        let day = cal.startOfDay(for: asOf)
        let endOfDay = cal.date(byAdding: DateComponents(day: 1, second: -1), to: day) ?? asOf

        try writeGraceLedger(day: day, source: .sickDay)

        let profile = ensureProfile()
        profile.sickDayActiveUntil = endOfDay
        try modelContext.save()
    }

    /// Activates travel mode covering today and the next `days - 1` calendar days.
    func activateTravelMode(days: Int, asOf: Date = Date()) throws {
        precondition(days >= 1, "Travel mode must cover at least one day")
        let cal = domainCalendar()
        let today = cal.startOfDay(for: asOf)
        var cursor = today
        for _ in 0..<days {
            try writeGraceLedger(day: cursor, source: .travel)
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        let lastCovered = cal.date(byAdding: .day, value: days - 1, to: today) ?? today
        let endOfWindow = cal.date(byAdding: DateComponents(day: 1, second: -1), to: lastCovered) ?? lastCovered

        let profile = ensureProfile()
        profile.travelModeActiveUntil = endOfWindow
        try modelContext.save()
    }

    /// Clears travel mode immediately. Existing ledger entries remain (they preserved
    /// past streaks honestly via the source enum).
    func deactivateTravelMode() throws {
        let profile = ensureProfile()
        profile.travelModeActiveUntil = nil
        try modelContext.save()
    }

    private func writeGraceLedger(day: Date, source: WorkoutEventSource) throws {
        // Workout domain: write WorkoutEvent. Avoid duplicates same day same source.
        let dayConst = day
        let sourceRaw = source.rawValue
        let workoutDescriptor = FetchDescriptor<WorkoutEvent>(
            predicate: #Predicate<WorkoutEvent> { $0.date == dayConst && $0.source == sourceRaw }
        )
        // MARK: try? justified - best-effort; nil/empty result is acceptable at this call site.
        if (try? modelContext.fetch(workoutDescriptor))?.isEmpty ?? true {
            modelContext.insert(WorkoutEvent(date: day, completed: true, source: source))
        }

        // Non-workout domains: write FreezeApplication entries. Skip duplicates.
        for domain in StreakDomain.allCases where domain != .workout {
            let domainKey = domain.rawValue
            let descriptor = FetchDescriptor<FreezeApplication>(
                predicate: #Predicate<FreezeApplication> { $0.domain == domainKey && $0.date == dayConst }
            )
            // MARK: try? justified - best-effort; nil/empty result is acceptable at this call site.
            if (try? modelContext.fetch(descriptor))?.isEmpty ?? true {
                modelContext.insert(FreezeApplication(domain: domain, date: day))
            }
        }
    }

    private func ensureProfile() -> UserProfile {
        if let existing = modelContext.fetchFirstOrNil(FetchDescriptor<UserProfile>()) {
            return existing
        }
        let p = UserProfile()
        modelContext.insert(p)
        return p
    }

    // MARK: - History assembly

    private func buildCompletionHistory(domain: StreakDomain, asOf: Date) throws -> [Date: Bool] {
        let cal = domainCalendar()
        let profile = modelContext.fetchFirstOrNil(FetchDescriptor<UserProfile>())
        let today = cal.startOfDay(for: asOf)
        var history: [Date: Bool] = [:]

        // Walk back enough days to cover the longest plausible streak (2 years).
        let lookbackDays = 730
        let earliest = cal.date(byAdding: .day, value: -lookbackDays, to: today) ?? today

        switch domain {
        case .workout:
            for event in try modelContext.fetch(FetchDescriptor<WorkoutEvent>(predicate: #Predicate<WorkoutEvent> { $0.date >= earliest })) {
                let day = cal.startOfDay(for: event.date)
                if event.completed { history[day] = true }
            }
        case .fasting:
            for log in try modelContext.fetch(FetchDescriptor<DailyLog>(predicate: #Predicate<DailyLog> { $0.date >= earliest && $0.supersededAt == nil })) {
                let day = cal.startOfDay(for: log.date)
                if log.fastEnd != nil { history[day] = true }
            }
        case .hydration:
            let trainingOz = HydrationTrainingAdjustment.dailyAdjustments(from: earliest, modelContext: modelContext,
                                                                          calendar: cal)
            for log in try modelContext.fetch(FetchDescriptor<DailyLog>(predicate: #Predicate<DailyLog> { $0.date >= earliest && $0.supersededAt == nil })) {
                let day = cal.startOfDay(for: log.date)
                let target = hydrationTargetMin(for: day, trainingOz: trainingOz)
                if log.waterOz >= target { history[day] = true }
            }
        case .learning:
            // Generalized learning completion (shared rule): any tracked
            // module clears its threshold OR total tracked minutes >= 20, so
            // a different OptimizationFocus still counts its day.
            for log in try modelContext.fetch(FetchDescriptor<DailyLog>(predicate: #Predicate<DailyLog> { $0.date >= earliest && $0.supersededAt == nil })) {
                let day = cal.startOfDay(for: log.date)
                if ProtocolRules.learningDone(log: log) {
                    history[day] = true
                }
            }
        case .protocolAdherence:
            // Audit reconcile (decision 018): the master protocol streak now
            // uses the SAME scheduled-aware 4-domain rule as the tally
            // (DailySummaryService.todayProtocol / ProtocolGoalSnapshot):
            // fasting AND hydration AND learning AND, on scheduled training
            // weekdays, a completed workout. Previously this case required
            // only fasting+hydration ("for now"), so the headline streak
            // could advance while the tally read 2/4.
            // Workout is part of the protocol ONLY on weekdays that have a
            // training block scheduled — identical to the tally's
            // `workoutScheduled` test (DailySummaryService / ProtocolGoalSnapshot
            // add workout to the total only when a training block exists that
            // day). When no schedule is seeded, no weekday requires a workout,
            // so the protocol is fasting+hydration+learning. This is true
            // parity, not the workout-streak's Sat/Sun rest-day fallback.
            let trainingWeekdays = Set(
                modelContext.fetchOrEmpty(FetchDescriptor<ScheduleBlock>()).compactMap { block -> Int? in
                    (!block.isOverride && block.type == .training && block.module != nil) ? block.dayOfWeek : nil
                }
            )
            var workoutDays: Set<Date> = []
            for event in try modelContext.fetch(FetchDescriptor<WorkoutEvent>(predicate: #Predicate<WorkoutEvent> { $0.date >= earliest })) where event.completed {
                workoutDays.insert(cal.startOfDay(for: event.date))
            }
            let trainingOz = HydrationTrainingAdjustment.dailyAdjustments(from: earliest, modelContext: modelContext,
                                                                          calendar: cal)
            // Fasting is part of the protocol only while the user fasts.
            let fastingRequired = FastingPlan.read(from: profile).enabled
            for log in try modelContext.fetch(FetchDescriptor<DailyLog>(predicate: #Predicate<DailyLog> { $0.date >= earliest && $0.supersededAt == nil })) {
                let day = cal.startOfDay(for: log.date)
                let fastingDone = !fastingRequired || log.fastEnd != nil
                let hydrationDone = log.waterOz >= hydrationTargetMin(for: day, trainingOz: trainingOz)
                let learningDone = ProtocolRules.learningDone(log: log)
                let workoutRequired = trainingWeekdays.contains(isoWeekday(for: day))
                let workoutSatisfied = !workoutRequired || workoutDays.contains(day)
                if fastingDone && hydrationDone && learningDone && workoutSatisfied {
                    history[day] = true
                }
            }
        }

        // Apply freeze applications (non-workout domains write FreezeApplication;
        // workout domain freezes are encoded directly into WorkoutEvent above).
        if domain != .workout {
            for freeze in try modelContext.fetch(FetchDescriptor<FreezeApplication>(predicate: #Predicate<FreezeApplication> { $0.date >= earliest })) where freeze.domain == domain.rawValue {
                history[cal.startOfDay(for: freeze.date)] = true
            }
        }

        // Today-only grace: if the user toggled sick day for today, treat today as completed
        // even if no ledger row exists yet (the view layer writes the ledger via activateSickDay).
        if let until = profile?.sickDayActiveUntil, until >= today {
            history[today] = true
        }
        // Travel mode written ledger covers historical days; the today-fallback handles the
        // current day even before the ledger write commits.
        if let until = profile?.travelModeActiveUntil, until >= today {
            history[today] = true
        }
        _ = earliest
        return history
    }

    /// The day's hydration minimum with its recorded training. `trainingOz`
    /// (HydrationTrainingAdjustment.dailyAdjustments, keyed by start of day)
    /// has no key for a day without records, so that day keeps its weekday
    /// target and its streak verdict does not change.
    private func hydrationTargetMin(for day: Date, trainingOz: [Date: Double]) -> Double {
        let cal = domainCalendar()
        return ProtocolRules.hydrationTargetMin(for: day, targets: hydrationTargets, calendar: cal,
                                                trainingAdjustmentOz: trainingOz[cal.startOfDay(for: day)] ?? 0)
    }

    private func computeLongest(history: [Date: Bool], restDays: Set<Int>, calendar: Calendar) -> Int {
        let days = history.filter { $0.value }.keys.sorted()
        guard !days.isEmpty else { return 0 }
        var longest = 1
        var current = 1
        for i in 1..<days.count {
            let prev = days[i - 1]
            let cur = days[i]
            if daysBridge(from: prev, to: cur, restDays: restDays, calendar: calendar) {
                current += 1
                longest = max(longest, current)
            } else {
                current = 1
            }
        }
        return longest
    }

    /// Returns true when every calendar day strictly between `prev` and `cur` is either absent
    /// (no gap) or an auto rest day. Rest days bridge the chain without incrementing it.
    private func daysBridge(from prev: Date, to cur: Date, restDays: Set<Int>, calendar: Calendar) -> Bool {
        guard var cursor = calendar.date(byAdding: .day, value: 1, to: prev) else { return false }
        while cursor < cur {
            if !restDays.contains(isoWeekday(for: cursor)) { return false }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { return false }
            cursor = next
        }
        return calendar.isDate(cursor, inSameDayAs: cur)
    }

    /// ISO weekdays (Mon=1..Sun=7) that bridge the streak without incrementing it.
    /// Derived from the schedule template for the workout domain: any weekday with no
    /// training block is a rest day. Falls back to Sat/Sun when the schedule is unseeded.
    /// Other domains have no auto rest days.
    private func autoRestDays(domain: StreakDomain) -> Set<Int> {
        guard domain == .workout else { return [] }
        let blocks = modelContext.fetchOrEmpty(FetchDescriptor<ScheduleBlock>())
        let trainingDays = Set(
            blocks.compactMap { block -> Int? in
                guard !block.isOverride, block.type == .training, block.module != nil else { return nil }
                return block.dayOfWeek
            }
        )
        if trainingDays.isEmpty { return [6, 7] }
        return Set(1...7).subtracting(trainingDays)
    }

    private func mostRecentCompletedDay(history: [Date: Bool]) -> Date? {
        history.filter { $0.value }.keys.max()
    }

    private func applyMonthlyResetIfNeeded(counter: StreakCounter, asOf: Date) {
        let cal = domainCalendar()
        let anchor = cal.date(from: cal.dateComponents([.year, .month], from: asOf)) ?? asOf
        if counter.freezeMonthAnchor != anchor {
            counter.freezesAvailable = StreakService.maxFreezesPerMonth
            counter.freezesUsedThisMonth = 0
            counter.freezeMonthAnchor = anchor
        }
    }

    private func upsertCounter(domain: StreakDomain) -> StreakCounter {
        let key = domain.rawValue
        let descriptor = FetchDescriptor<StreakCounter>(
            predicate: #Predicate<StreakCounter> { $0.domain == key }
        )
        if let existing = modelContext.fetchFirstOrNil(descriptor) {
            return existing
        }
        let counter = StreakCounter(domain: domain)
        modelContext.insert(counter)
        return counter
    }

    /// Calendar in the service's injected timezone (device/user tz via
    /// UserCalendar at the call sites). Renamed from `jstCalendar` — the old
    /// name described a pinned JST behavior that no longer exists.
    private func domainCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        return cal
    }

    private func isoWeekday(for date: Date) -> Int {
        ProtocolRules.isoWeekday(for: date, calendar: domainCalendar())
    }
}

/// Records when auto-grace last protected the streak so TodayView can surface a
/// one-time "grace day applied" note. UserDefaults (not SwiftData) because it is
/// transient UI state, not activity history; injectable for tests.
enum AutoGraceLog {
    private static let key = "\(BuildConfig.bundlePrefix).autoGrace.lastAppliedAt"

    static func record(at date: Date = Date(), into defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: key)
    }

    static func lastApplied(from defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: key) as? Date
    }
}
