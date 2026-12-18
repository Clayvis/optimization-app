import Foundation
import SwiftData
import os

enum DayType: String, Sendable, CaseIterable {
    case rest, lift, basketball, swim
}

@MainActor
final class HydrationService {
    private let modelContext: ModelContext
    private let timezone: TimeZone
    private let targets: HydrationTargetsOz
    private let now: () -> Date
    private let logger = Logger.app

    init(modelContext: ModelContext, timezone: TimeZone = TimeZone.current, targets: HydrationTargetsOz,
         now: @escaping () -> Date = Date.init) {
        self.modelContext = modelContext
        self.timezone = timezone
        self.targets = targets
        self.now = now
    }

    /// The service on the user's calendar (or `timezone` when given) with the
    /// bundled targets. A config that cannot be read falls back to
    /// `HydrationTargetsOz.placeholder` (logged), which only affects the
    /// target, never logging.
    static func forUser(modelContext: ModelContext, timezone: TimeZone? = nil) -> HydrationService {
        let targets: HydrationTargetsOz
        do {
            targets = try ScheduleConfigLoader.loadCached().hydrationTargetsOz
                .followingSchedule(modelContext: modelContext)
        } catch {
            Logger.app.error("Hydration targets unavailable: \(error.localizedDescription, privacy: .public)")
            targets = .placeholder
        }
        return HydrationService(modelContext: modelContext,
                                timezone: timezone ?? UserCalendar.timezone(modelContext: modelContext),
                                targets: targets)
    }

    /// The day-type for `date`: the user's own choice for that day first
    /// ("I need a rest day" rests it, "Train today" turns a scheduled rest
    /// day into a training day), else the schedule.
    func dayType(for date: Date) -> DayType {
        dayType(for: date, log: existingLog(for: date))
    }

    /// `dayType(for:)` with the day's live DailyLog already fetched.
    private func dayType(for date: Date, log: DailyLog?) -> DayType {
        let scheduled = scheduledDayType(for: date)
        switch DailyLogStore.dayChoice(log) {
        case .rest?: return .rest
        case .train?: return scheduled == .rest ? .lift : scheduled
        case nil: return scheduled
        }
    }

    /// The user's choice saved for the day of `date`, if any.
    func dayChoice(for date: Date) -> DailyLogStore.DayChoice? {
        DailyLogStore.dayChoice(existingLog(for: date))
    }

    /// Saves the user's rest-or-train choice for the day of `date`.
    /// - Throws: SwiftData save errors (the change is rolled back).
    func setDayChoice(_ choice: DailyLogStore.DayChoice, for date: Date) throws {
        let log = upsertDailyLog(for: date)
        let previous = log.metadataBlob
        DailyLogStore.setDayChoice(choice, on: log)
        do {
            try modelContext.save()
        } catch {
            log.metadataBlob = previous
            throw error
        }
    }

    /// The weekday's type from the schedule. Priority: basketball > swim >
    /// lift > rest. Falls back to .rest if no explicit appliesTo match.
    func scheduledDayType(for date: Date) -> DayType {
        let weekday = isoWeekday(for: date)
        if targets.basketball.appliesTo.contains(weekday) { return .basketball }
        if targets.swim.appliesTo.contains(weekday) { return .swim }
        if targets.lift.appliesTo.contains(weekday) { return .lift }
        if targets.rest.appliesTo.contains(weekday) { return .rest }
        return .rest
    }

    /// The (min, max) target oz for this date: the day-type's range, raised
    /// by the day's recorded training (HydrationRules.targetRange). A day
    /// without recorded training gets exactly the day-type's range.
    func targetRange(for date: Date) -> ClosedRange<Double> {
        targetRange(for: date, trainingAdjustmentOz: trainingAdjustmentOz(for: date))
    }

    /// The target range with a training adjustment the caller already has.
    func targetRange(for date: Date, trainingAdjustmentOz: Double) -> ClosedRange<Double> {
        HydrationRules.targetRange(table: dayTypeRange(for: date), restMin: targets.rest.min,
                                   trainingAdjustmentOz: trainingAdjustmentOz)
    }

    /// The day-type's own range from the weekday table, before training.
    func dayTypeRange(for date: Date) -> ClosedRange<Double> {
        dayTypeRange(for: date, log: existingLog(for: date))
    }

    /// `dayTypeRange(for:)` with the day's live DailyLog already fetched.
    private func dayTypeRange(for date: Date, log: DailyLog?) -> ClosedRange<Double> {
        switch dayType(for: date, log: log) {
        case .basketball: return targets.basketball.min...targets.basketball.max
        case .swim:       return targets.swim.min...targets.swim.max
        case .lift:       return targets.lift.min...targets.lift.max
        case .rest:       return targets.rest.min...targets.rest.max
        }
    }

    /// Ounces the day's recorded workouts add to its target (0 without any).
    func trainingAdjustmentOz(for date: Date) -> Double {
        HydrationTrainingAdjustment.adjustmentOz(for: date, modelContext: modelContext, calendar: calendar)
    }

    /// Adds `oz` of plain water to today's intake. Wraps the more general `logBeverage`.
    @discardableResult
    func logBottle(oz: Double, at date: Date = Date()) throws -> DailyLog {
        try logBeverage(amountOz: oz, beverageType: .water, at: date, note: nil)
    }

    /// Logs an arbitrary beverage. Persists a HydrationEntry and updates DailyLog.waterOz
    /// using the beverage's hydration coefficient, then reconciles the day's total
    /// with its entries (`reconcileWaterTotal`). An electrolyte drink also counts
    /// one electrolyte serving, so a bottle with electrolytes is one log, not two.
    /// - Throws: SwiftData save errors.
    @discardableResult
    func logBeverage(amountOz: Double,
                     beverageType: BeverageType,
                     at date: Date = Date(),
                     note: String? = nil) throws -> DailyLog {
        guard amountOz > 0 else { return upsertDailyLog(for: date) }
        let entry = HydrationEntry(date: date, amountOz: amountOz, beverageType: beverageType, note: note)
        modelContext.insert(entry)
        let log = upsertDailyLog(for: date)
        log.waterOz += entry.effectiveOz
        if beverageType == .electrolyte { log.electrolyteSessions += 1 }
        try modelContext.save()
        reconcileAfterWrite(day: date)
        CompletionHistoryWriter.record(domain: .hydration, at: date, modelContext: modelContext)
        logger.info("Logged \(amountOz, privacy: .public) oz \(beverageType.rawValue, privacy: .public) effective=\(entry.effectiveOz, privacy: .public) day total=\(log.waterOz, privacy: .public)")
        return log
    }

    /// Convenience: log millilitres. Converted to ounces internally (1 oz = 29.5735 mL).
    @discardableResult
    func logBeverage(amountML: Double,
                     beverageType: BeverageType,
                     at date: Date = Date(),
                     note: String? = nil) throws -> DailyLog {
        let oz = amountML / 29.5735
        return try logBeverage(amountOz: oz, beverageType: beverageType, at: date, note: note)
    }

    /// Logs one bottle with electrolytes: a single `.electrolyte` entry of
    /// `servingOz`, counted once in the day's water, plus one electrolyte
    /// serving. Same as `logBeverage(amountOz:beverageType: .electrolyte)`.
    /// - Throws: SwiftData save errors.
    @discardableResult
    func logElectrolyte(at date: Date = Date(), servingOz: Double = 16) throws -> DailyLog {
        try logBeverage(amountOz: servingOz, beverageType: .electrolyte, at: date, note: nil)
    }

    /// Total water oz logged for the day containing `date`.
    func intakeForDay(of date: Date) -> Double {
        return existingLog(for: date)?.waterOz ?? 0
    }

    /// Number of electrolyte sessions logged for the day containing `date`.
    func electrolyteCount(for date: Date) -> Int {
        return existingLog(for: date)?.electrolyteSessions ?? 0
    }

    /// Updates an existing entry's amount and beverage type. Recomputes the
    /// day's `DailyLog.waterOz` by deducting the previous effectiveOz and
    /// adding the new one. Recomputes the hydration streak so a corrected
    /// entry that drops the day below target rolls the streak back honestly.
    func updateEntry(_ entry: HydrationEntry,
                     newAmountOz: Double,
                     newBeverageType: BeverageType) throws {
        guard newAmountOz > 0 else { return }
        let log = upsertDailyLog(for: entry.date)
        let before = HydrationEntryDTO(entry)
        let previousEffective = entry.effectiveOz
        let wasElectrolyte = entry.beverageType == .electrolyte
        entry.amountOz = newAmountOz
        entry.beverageTypeRaw = newBeverageType.rawValue
        let newEffective = entry.effectiveOz
        log.waterOz = max(0, log.waterOz - previousEffective + newEffective)
        if wasElectrolyte != (newBeverageType == .electrolyte) {
            log.electrolyteSessions = max(0, log.electrolyteSessions + (wasElectrolyte ? -1 : 1))
        }
        try modelContext.save()
        // The iPhone matches drinks by time, amount and kind, so a changed
        // drink goes over as the old one removed and the new one added.
        SyncHooks.record(.hydrationDeleted(before))
        SyncHooks.record(.hydrationAdded(HydrationEntryDTO(entry)))
        reconcileAfterWrite(day: entry.date)
        recomputeHydrationStreak(asOf: entry.date)
    }

    /// Deletes an entry and rolls back its contribution to today's
    /// `DailyLog.waterOz`. Electrolyte session count adjusts when the deleted
    /// entry was an electrolyte log. Recomputes the hydration streak so a
    /// removed entry that drops the day below target rolls the streak back
    /// honestly (no silent inflation).
    func deleteEntry(_ entry: HydrationEntry) throws {
        let day = entry.date
        let removed = HydrationEntryDTO(entry)
        let log = upsertDailyLog(for: day)
        log.waterOz = max(0, log.waterOz - entry.effectiveOz)
        if entry.beverageType == .electrolyte {
            log.electrolyteSessions = max(0, log.electrolyteSessions - 1)
        }
        modelContext.delete(entry)
        try modelContext.save()
        SyncHooks.record(.hydrationDeleted(removed))
        reconcileAfterWrite(day: day)
        recomputeHydrationStreak(asOf: day)
    }

    // MARK: - History

    /// One day of hydration: what was drunk, the day's minimum target (with
    /// that day's recorded training), electrolyte drinks, and whether any of
    /// it was logged around a workout.
    struct DaySummary: Identifiable, Sendable, Equatable {
        let day: Date
        let intakeOz: Double
        let targetMinOz: Double
        let electrolyteDrinks: Int
        let trained: Bool
        var id: Date { day }
        var met: Bool { intakeOz >= targetMinOz }
    }

    /// The last `count` days through the day containing `date`, newest first.
    /// Two fetches in all (the days' DailyLog rows and their training), not
    /// three per day.
    func recentDays(_ count: Int = 7, asOf date: Date) -> [DaySummary] {
        let cal = calendar
        let today = cal.startOfDay(for: date)
        let days = (0..<max(0, count)).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        guard let oldest = days.last else { return [] }
        let training = HydrationTrainingAdjustment.dailyAdjustments(from: oldest, modelContext: modelContext,
                                                                     calendar: cal)
        let logs = modelContext.fetchOrEmpty(FetchDescriptor<DailyLog>(
            predicate: #Predicate<DailyLog> { $0.date >= oldest && $0.supersededAt == nil }
        ))
        // Same row existingLog(for:) finds: the live log stamped with the day's start.
        let logByDay = Dictionary(logs.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
        return days.map { day in
            let key = cal.startOfDay(for: day)
            let log = logByDay[key]
            let trainingOz = training[key] ?? 0
            let target = HydrationRules.targetRange(table: dayTypeRange(for: day, log: log), restMin: targets.rest.min,
                                                    trainingAdjustmentOz: trainingOz)
            return DaySummary(day: day,
                              intakeOz: log?.waterOz ?? 0,
                              targetMinOz: target.lowerBound,
                              electrolyteDrinks: log?.electrolyteSessions ?? 0,
                              trained: trainingOz > 0)
        }
    }

    /// Lines for the coach and the workout planner: today so far against the
    /// target and the pace for the time of day, the last 7 finished days
    /// (days on target, average, training days against rest days) and
    /// electrolyte drinks. Empty when nothing was logged in the last 8 days.
    func coachSummary(asOf date: Date) -> String {
        let days = recentDays(8, asOf: date)
        guard days.contains(where: { $0.intakeOz > 0 }) else { return "" }
        let today = days[0]
        let week = Array(days.dropFirst())
        var lines: [String] = []
        let pace = HydrationRules.paceFraction(at: date, calendar: calendar)
        let expected = today.targetMinOz * pace
        let paceText = today.intakeOz >= expected
            ? "on pace"
            : "\(Int((expected - today.intakeOz).rounded())) oz behind pace for this hour"
        lines.append("Hydration today: \(Int(today.intakeOz)) of \(Int(today.targetMinOz)) oz minimum, \(paceText)"
                     + (today.electrolyteDrinks > 0 ? ", \(today.electrolyteDrinks) electrolyte drink(s)." : "."))
        let logged = week.filter { $0.intakeOz > 0 }
        if !logged.isEmpty {
            let met = week.filter(\.met).count
            let average = logged.map(\.intakeOz).reduce(0, +) / Double(logged.count)
            var line = "Hydration last 7 days: target met \(met)/7, average \(Int(average)) oz on \(logged.count) logged day(s)"
            let trainedDays = logged.filter(\.trained)
            let restDays = logged.filter { !$0.trained }
            if !trainedDays.isEmpty, !restDays.isEmpty {
                let t = trainedDays.map(\.intakeOz).reduce(0, +) / Double(trainedDays.count)
                let r = restDays.map(\.intakeOz).reduce(0, +) / Double(restDays.count)
                line += ", training days \(Int(t)) oz vs rest days \(Int(r)) oz"
            }
            let electrolytes = week.map(\.electrolyteDrinks).reduce(0, +)
            line += ", \(electrolytes) electrolyte drink(s)."
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Reconciling the day total

    /// Brings the stored total (`DailyLog.waterOz`) of the day containing
    /// `date` in line with that day's HydrationEntry rows, by
    /// HydrationRules.reconciledWaterOz: today matches the sum of its entries;
    /// an older day is only raised to it; a day without entries is never
    /// touched. This is what keeps ounces from vanishing when the phone and the
    /// watch both add to the same counter before CloudKit catches up: each
    /// drink is its own row, and the rows always sync. Does not save.
    /// Returns true when the total changed.
    @discardableResult
    func reconcileWaterTotal(for date: Date) -> Bool {
        let entries = entriesForDay(of: date).filter { !$0.isDeleted }
        guard !entries.isEmpty else { return false }
        let log = upsertDailyLog(for: date)
        guard let total = HydrationRules.reconciledWaterOz(stored: log.waterOz,
                                                           entryEffectiveOz: entries.map(\.effectiveOz),
                                                           isToday: calendar.isDate(date, inSameDayAs: now())) else {
            return false
        }
        logger.notice("Reconciled water total \(log.waterOz, privacy: .public) -> \(total, privacy: .public) from \(entries.count, privacy: .public) entries")
        log.waterOz = total
        return true
    }

    /// Reconciles each day in `days` and saves when a total changed.
    /// Returns true when anything changed.
    /// - Throws: SwiftData save errors.
    @discardableResult
    func reconcileAndSave(days: [Date]) throws -> Bool {
        var changed = false
        for day in days where reconcileWaterTotal(for: day) { changed = true }
        if changed { try modelContext.save() }
        return changed
    }

    /// Reconciles the day after a write that already saved. A failed save
    /// here is logged, not thrown: the drink itself is stored, and throwing
    /// would invite the user to log it again.
    private func reconcileAfterWrite(day: Date) {
        do {
            try reconcileAndSave(days: [day])
        } catch {
            logger.error("Water total reconcile failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Reconciles today and yesterday (a drink logged on the watch just
    /// before midnight can arrive by CloudKit after it) and saves. For the
    /// watch's water hint and after CloudKit imports.
    /// - Throws: SwiftData save errors.
    @discardableResult
    func reconcileRecentDays() throws -> Bool {
        let today = now()
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        return try reconcileAndSave(days: [yesterday, today])
    }

    /// Best-effort streak recompute after a destructive hydration edit.
    /// Failures here just leave the streak slightly stale until the next
    /// natural recompute; we never want a delete to throw on the user.
    /// StreakService lives in the iOS-only Engagement module, so the Watch
    /// build skips this entirely.
    private func recomputeHydrationStreak(asOf date: Date) {
        #if !os(watchOS)
        let streakService = StreakService(
            modelContext: modelContext,
            timezone: timezone,
            hydrationTargets: targets
        )
        _ = try? streakService.recompute(domain: .hydration, asOf: date)  // MARK: try? justified - best-effort; failure logged inside the called function.
        #endif
    }

    /// All HydrationEntry rows logged within the day containing `date`, newest first.
    func entriesForDay(of date: Date) -> [HydrationEntry] {
        let cal = calendar
        let day = cal.startOfDay(for: date)
        let next = cal.date(byAdding: .day, value: 1, to: day) ?? day
        let descriptor = FetchDescriptor<HydrationEntry>(
            predicate: #Predicate<HydrationEntry> { $0.date >= day && $0.date < next },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        return modelContext.fetchOrEmpty(descriptor)
    }

    private func existingLog(for date: Date) -> DailyLog? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let day = cal.startOfDay(for: date)

        let descriptor = FetchDescriptor<DailyLog>(
            predicate: #Predicate<DailyLog> { $0.date == day && $0.supersededAt == nil }
        )
        return modelContext.fetchFirstOrNil(descriptor)
    }

    // MARK: - Helpers

    /// Gregorian on the service's time zone: the day boundary for entries,
    /// DailyLog rows and recorded training.
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        return cal
    }

    private func upsertDailyLog(for date: Date) -> DailyLog {
        DailyLogStore(modelContext: modelContext, calendar: calendar).upsert(for: date)
    }

    private func isoWeekday(for date: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let raw = cal.component(.weekday, from: date)
        return raw == 1 ? 7 : raw - 1
    }
}

extension HydrationService {
    /// Parses a CSV string of integer ounces into a sorted, de-duplicated list.
    /// Falls back to the M3.6 default presets if parsing yields no usable values.
    static func parseQuickPicksCSV(_ csv: String) -> [Double] {
        let parts = csv.split(separator: ",")
        let parsed: [Double] = parts.compactMap {
            let trimmed = $0.trimmingCharacters(in: .whitespaces)
            return Double(trimmed)
        }
        let cleaned = Array(Set(parsed.filter { $0 > 0 })).sorted()
        return cleaned.isEmpty ? [4, 8, 12, 16, 20, 24, 32] : cleaned
    }
}
