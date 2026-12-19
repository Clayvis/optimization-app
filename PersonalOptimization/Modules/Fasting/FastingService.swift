import Foundation
import SwiftData
import os

enum FastingState: String, Sendable, Equatable {
    case fasting
    case eating
}

struct FastWindow: Sendable, Equatable {
    let start: Date
    let end: Date
    let label: String  // "daily" | "manual"
}

enum FastingError: LocalizedError {
    case noActiveFast
    case alreadyFasting
    /// The day's record already holds a finished fast. A day keeps one fast,
    /// so a second one is refused rather than written over the first.
    case alreadyLoggedToday

    var errorDescription: String? {
        switch self {
        case .noActiveFast: return "No active fast to end"
        case .alreadyFasting: return "A fast is already in progress"
        case .alreadyLoggedToday: return "You already logged a fast today. The app keeps one fast per day."
        }
    }
}

/// The user's fasting plan: whether they fast, when the fast starts, how
/// long it runs, and whether they ever train while fasted. Kept in profile
/// metadata (synced with the profile, no schema change). A profile from
/// before the plan existed reads its start and end hours from Settings'
/// old fasting window, with fasting on and fasted training not asked yet.
struct FastingPlan: Sendable, Equatable {
    var enabled: Bool
    /// Minutes after midnight the fast starts (half-hour steps).
    var startMinute: Int
    /// How long the fast runs, in minutes (1 to 23 hours).
    var lengthMinutes: Int
    /// Whether the user ever trains during the fast. Nil until asked.
    var trainsFasted: Bool?

    static let enabledKey = "fasting.enabled"
    static let startMinuteKey = "fasting.startMinute"
    static let lengthMinutesKey = "fasting.lengthMinutes"
    static let trainsFastedKey = "fasting.trainsFasted"

    /// The lengths offered as one tap, in hours (14:10, 16:8, 18:6, 20:4).
    static let presetHours = [14, 16, 18, 20]
    static let minLengthMinutes = 60
    static let maxLengthMinutes = 23 * 60
    static let defaultPlan = FastingPlan(enabled: true, startMinute: 20 * 60, lengthMinutes: 16 * 60, trainsFasted: false)

    init(enabled: Bool, startMinute: Int, lengthMinutes: Int, trainsFasted: Bool?) {
        self.enabled = enabled
        self.startMinute = ((startMinute % 1440) + 1440) % 1440
        self.lengthMinutes = min(max(lengthMinutes, Self.minLengthMinutes), Self.maxLengthMinutes)
        self.trainsFasted = trainsFasted
    }

    /// Minutes after midnight the fast ends (the eating window opens).
    var endMinute: Int { (startMinute + lengthMinutes) % 1440 }
    var eatingMinutes: Int { 1440 - lengthMinutes }

    /// "16:8" for a whole-hour plan, else "16.5 h".
    var ratioText: String {
        if lengthMinutes % 60 == 0 { return "\(lengthMinutes / 60):\(eatingMinutes / 60)" }
        return String(format: "%.1f h", Double(lengthMinutes) / 60)
    }

    /// "16 hours" or "16.5 hours".
    var lengthText: String {
        lengthMinutes % 60 == 0 ? "\(lengthMinutes / 60) hours" : String(format: "%.1f hours", Double(lengthMinutes) / 60)
    }

    /// "10 PM to 2 PM, 16 hours", or that fasting is off.
    var summary: String {
        guard enabled else { return "Fasting is off" }
        return "\(Self.clockText(startMinute)) to \(Self.clockText(endMinute)), \(lengthText)"
    }

    /// "Eating 2 PM to 10 PM".
    var eatingWindowText: String {
        "Eating \(Self.clockText(endMinute)) to \(Self.clockText(startMinute))"
    }

    /// True when the clock time `minute` (after midnight) falls in the fast.
    func isFasting(atMinute minute: Int) -> Bool {
        guard enabled else { return false }
        let m = ((minute % 1440) + 1440) % 1440
        let offset = (m - startMinute + 1440) % 1440
        return offset < lengthMinutes
    }

    /// One line for the coach and the workout planner.
    var coachLine: String {
        guard enabled else { return "Fasting: the user does not fast." }
        // The coach reads a fixed 12-hour clock whatever the device shows.
        let start = Self.clockText(startMinute, twentyFourHour: false)
        let end = Self.clockText(endMinute, twentyFourHour: false)
        var line = "Fasting plan: \(start) to \(end) (\(ratioText)); eating \(end.lowercased()) to \(start.lowercased())."
        switch trainsFasted {
        case false?: line += " The user does not train fasted: schedule and suggest training inside the eating window only."
        case true?: line += " The user is fine training fasted."
        case nil: line += " Fasted training not asked yet: prefer the eating window."
        }
        return line
    }

    /// True when the device is set to a 24-hour clock (Settings > General >
    /// Date & Time, or the region's default).
    static var usesTwentyFourHourClock: Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .autoupdatingCurrent) ?? "h a"
        return !format.contains("a")
    }

    /// "10 PM", "10:30 PM" on a 12-hour clock; "22:00", "22:30" on a
    /// 24-hour clock. Follows the device setting unless told otherwise.
    static func clockText(_ minute: Int, twentyFourHour: Bool = FastingPlan.usesTwentyFourHourClock) -> String {
        let m = ((minute % 1440) + 1440) % 1440
        let hour24 = m / 60
        let minutes = m % 60
        if twentyFourHour { return String(format: "%02d:%02d", hour24, minutes) }
        let hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12
        let suffix = hour24 < 12 ? "AM" : "PM"
        return minutes == 0 ? "\(hour12) \(suffix)" : String(format: "%d:%02d %@", hour12, minutes, suffix)
    }

    /// The plan stored on `profile`, falling back to Settings' old hours.
    static func read(from profile: UserProfile?) -> FastingPlan {
        guard let profile else { return defaultPlan }
        let legacyStart = min(max(profile.fastWindowStartHour, 0), 23)
        let legacyEnd = min(max(profile.fastWindowEndHour, 0), 23)
        var legacyLength = ((legacyEnd - legacyStart) + 24) % 24
        if legacyLength == 0 { legacyLength = 16 }
        return FastingPlan(
            enabled: profile.metadata(enabledKey, as: Bool.self) ?? true,
            startMinute: profile.metadata(startMinuteKey, as: Int.self) ?? legacyStart * 60,
            lengthMinutes: profile.metadata(lengthMinutesKey, as: Int.self) ?? legacyLength * 60,
            trainsFasted: profile.metadata(trainsFastedKey, as: Bool.self)
        )
    }

    /// Stores the plan on `profile`, and keeps the old whole-hour fields in
    /// step for anything that still reads them.
    func write(to profile: UserProfile) {
        profile.setMetadata(Self.enabledKey, value: enabled)
        profile.setMetadata(Self.startMinuteKey, value: startMinute)
        profile.setMetadata(Self.lengthMinutesKey, value: lengthMinutes)
        profile.setMetadata(Self.trainsFastedKey, value: trainsFasted)
        profile.fastWindowStartHour = startMinute / 60
        profile.fastWindowEndHour = endMinute / 60
    }
}

/// One finished day of fasting for the Fasting tab and the coach.
struct FastRecord: Identifiable, Sendable, Equatable {
    let start: Date
    let end: Date
    let brokeEarly: Bool
    var id: Date { start }
    var hours: Double { max(0, end.timeIntervalSince(start)) / 3600 }
}

@MainActor
final class FastingService {
    private let modelContext: ModelContext
    private let timezone: TimeZone
    private let logger = Logger.app

    init(modelContext: ModelContext, timezone: TimeZone = TimeZone.current) {
        self.modelContext = modelContext
        self.timezone = timezone
    }

    /// Gregorian calendar pinned to the user's timezone. Use for day arithmetic
    /// so adding/subtracting a day crosses DST correctly (a calendar day can be
    /// 23 or 25 hours), unlike a raw 86400-second offset.
    private var userCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        return cal
    }

    /// The scheduled fast that begins on the day of `date`, from the user's
    /// fasting plan (FastingPlan): it starts at the plan's start time and runs
    /// its length, so a 10 PM, 16-hour plan ends at 2 PM the next day.
    /// Replaced the May rollout's Weeks 1-2 training-day windows, whose phase
    /// picker went in the Dec 2026 cleanup. With fasting off this still
    /// answers (callers that schedule things check `FastingPlan.enabled`).
    func windowStartingOnDay(of date: Date, profile: UserProfile) -> FastWindow {
        let plan = FastingPlan.read(from: profile)
        let cal = userCalendar
        let dayStart = cal.startOfDay(for: date)
        let start = cal.date(byAdding: .minute, value: plan.startMinute, to: dayStart) ?? dayStart
        let end = cal.date(byAdding: .minute, value: plan.lengthMinutes, to: start) ?? start
        return FastWindow(start: start, end: end, label: "daily")
    }

    /// Returns the fast window currently in effect (containing `date`), if
    /// any. Nil whenever fasting is off.
    func currentWindow(at date: Date, profile: UserProfile) -> FastWindow? {
        guard FastingPlan.read(from: profile).enabled else { return nil }
        let today = windowStartingOnDay(of: date, profile: profile)
        if (today.start...today.end).contains(date) {
            return today
        }
        let yesterday = userCalendar.date(byAdding: .day, value: -1, to: date) ?? date
        let prior = windowStartingOnDay(of: yesterday, profile: profile)
        if (prior.start...prior.end).contains(date) {
            return prior
        }
        return nil
    }

    /// Returns the next fast window starting strictly after `date`.
    func nextWindow(after date: Date, profile: UserProfile) -> FastWindow {
        let today = windowStartingOnDay(of: date, profile: profile)
        if today.start > date {
            return today
        }
        let tomorrow = userCalendar.date(byAdding: .day, value: 1, to: date) ?? date
        return windowStartingOnDay(of: tomorrow, profile: profile)
    }

    /// Honors both scheduled windows and manual fasts. The user's explicit
    /// start/stop takes precedence over the scheduled state.
    func state(at date: Date, profile: UserProfile) -> FastingState {
        activeFastWindow(at: date, profile: profile) == nil ? .eating : .fasting
    }

    /// Time elapsed since the active fast started. Zero when not fasting.
    func elapsedFasting(at date: Date, profile: UserProfile) -> TimeInterval {
        guard let window = activeFastWindow(at: date, profile: profile) else { return 0 }
        return max(0, date.timeIntervalSince(window.start))
    }

    /// Time remaining in the active fast. Nil when not fasting. Manual fasts
    /// return nil because they have no scheduled end.
    func remainingInFast(at date: Date, profile: UserProfile) -> TimeInterval? {
        if openFastLog(asOf: date) != nil { return nil } // manual fast: no fixed end
        guard let window = currentWindow(at: date, profile: profile) else { return nil }
        return max(0, window.end.timeIntervalSince(date))
    }

    /// Logs an early break of the current fast. Updates today's DailyLog.
    func logEarlyBreak(at date: Date, reason: String, profile: UserProfile) throws {
        guard let window = currentWindow(at: date, profile: profile) else {
            throw FastingError.noActiveFast
        }
        if let existing = currentDailyLog(for: window.start), let end = existing.fastEnd {
            // The day already holds a finished fast. Ended at or after this
            // window's start, it is this fast, already ended; ended before,
            // it is an earlier fast that must not be written over.
            throw end >= window.start ? FastingError.noActiveFast : FastingError.alreadyLoggedToday
        }
        let log = upsertDailyLog(for: window.start)
        // An open fast on the row (started by hand) keeps its own start.
        if log.fastStart == nil { log.fastStart = window.start }
        log.fastEnd = date
        log.fastBrokeEarly = true
        log.fastBreakReason = reason
        try modelContext.save()
        SyncHooks.fast(log)
        CompletionHistoryWriter.record(domain: .fasting, at: date, modelContext: modelContext)
        logger.info("Logged early fast break at \(date, privacy: .public), reason length=\(reason.count, privacy: .public)")
        #if os(iOS)
        FastingLiveActivityController.dismissAllSync()
        #endif
    }

    /// True when an in-progress fast (scheduled or manual) is recorded on a
    /// DailyLog (`fastStart` set, `fastEnd` nil), however many midnights ago
    /// it started.
    func hasManualFastInProgress(asOf date: Date = Date()) -> Bool {
        return openFastLog(asOf: date) != nil
    }

    /// How many days back an open fast still counts as in progress.
    static let openFastLookbackDays = 7

    /// Most-recent DailyLog with an open fast (fastStart set, fastEnd nil)
    /// on or before the day of `date`, within `openFastLookbackDays`: a manual fast that has
    /// crossed two or more midnights stays visible and endable. It looked at
    /// today and yesterday only, so a 36-hour fast vanished and could not be
    /// ended.
    private func openFastLog(asOf date: Date) -> DailyLog? {
        let day = userCalendar.startOfDay(for: date)
        // Look back a week: long enough for any extended fast, short enough
        // that an old fast left open by mistake (or in imported data) does
        // not reappear as a fast in progress.
        let earliest = userCalendar.date(byAdding: .day, value: -Self.openFastLookbackDays, to: day) ?? day
        var descriptor = FetchDescriptor<DailyLog>(
            predicate: #Predicate<DailyLog> {
                $0.date <= day && $0.date >= earliest
                    && $0.fastStart != nil && $0.fastEnd == nil && $0.supersededAt == nil
            },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return modelContext.fetchFirstOrNil(descriptor)
    }

    /// Returns the active fast considering both the scheduled window and any
    /// in-progress manual entry. Manual fasts override the scheduled state so
    /// the user's explicit action is authoritative. Spans midnight by checking
    /// the previous day's log too.
    ///
    /// Also honors explicit "I'm done" intent: if the relevant day's DailyLog
    /// has a `fastEnd` at or after the scheduled start, no fast is active even
    /// if the scheduled window boundary hasn't arrived yet. Without this,
    /// manually ending a fast during the scheduled window would silently
    /// re-mark you as fasting. A fast that ended before the scheduled start
    /// (an earlier fast that day) does not end the scheduled one.
    func activeFastWindow(at date: Date, profile: UserProfile) -> FastWindow? {
        if let log = openFastLog(asOf: date), let start = log.fastStart {
            // A manual fast has no fixed end; its nominal end is the plan's
            // length after the start (16 h on the default plan), which is
            // what a pinned Lock Screen countdown shows. It was "one hour
            // after now", an invented end that moved every call.
            let length = FastingPlan.read(from: profile).lengthMinutes
            let end = userCalendar.date(byAdding: .minute, value: length, to: start)
                ?? start.addingTimeInterval(TimeInterval(length * 60))
            return FastWindow(start: start, end: end, label: "manual")
        }
        if let scheduled = currentWindow(at: date, profile: profile) {
            // The day this scheduled window started; that's where the
            // corresponding DailyLog row lives.
            let day = currentDailyLog(for: scheduled.start)
            if let end = day?.fastEnd, end >= scheduled.start {
                return nil
            }
            return scheduled
        }
        return nil
    }

    /// Manually starts a fast right now. Idempotent: throws `alreadyFasting`
    /// when one is already open, and `alreadyLoggedToday` when today's record
    /// already holds a finished fast (a day keeps one fast; it used to be
    /// written over, which erased the earlier one).
    @discardableResult
    func startManualFast(at date: Date = Date(), profile: UserProfile) throws -> DailyLog {
        if hasManualFastInProgress(asOf: date) {
            throw FastingError.alreadyFasting
        }
        // Also block when the user is inside a scheduled window that has not
        // been closed; the existing scheduled path covers that case.
        if let scheduled = currentWindow(at: date, profile: profile),
           let log = upsertDailyLog(for: scheduled.start) as DailyLog?,
           log.fastStart != nil, log.fastEnd == nil {
            throw FastingError.alreadyFasting
        }
        if let today = currentDailyLog(for: date), today.fastStart != nil || today.fastEnd != nil {
            throw FastingError.alreadyLoggedToday
        }
        let log = upsertDailyLog(for: date)
        log.fastStart = date
        log.fastEnd = nil
        log.fastBrokeEarly = false
        log.fastBreakReason = nil
        try modelContext.save()
        SyncHooks.fast(log)
        logger.info("Manual fast started at \(date, privacy: .public)")
        return log
    }

    /// Manually ends the open fast right now. Records reason when supplied.
    /// Throws `noActiveFast` when nothing is open. Finds the open fast on
    /// whatever day it started, so an evening-start fast is endable in the
    /// morning and a multi-day fast is endable at all.
    @discardableResult
    func endManualFast(at date: Date = Date(), reason: String? = nil) throws -> DailyLog {
        guard let log = openFastLog(asOf: date) else {
            throw FastingError.noActiveFast
        }
        log.fastEnd = date
        if let reason, !reason.isEmpty {
            log.fastBrokeEarly = true
            log.fastBreakReason = reason
        }
        try modelContext.save()
        SyncHooks.fast(log)
        CompletionHistoryWriter.record(domain: .fasting, at: date, modelContext: modelContext)
        logger.info("Manual fast ended at \(date, privacy: .public) reason=\(reason ?? "nil", privacy: .private)")
        #if os(iOS)
        FastingLiveActivityController.dismissAllSync()
        #endif
        return log
    }

    // MARK: - Finished fasts

    /// Records the most recent scheduled fast that has ended as completed
    /// (fastStart and fastEnd at the window's own times) when it was not
    /// broken early or ended by hand. Before this, a fast that simply ran to
    /// its end was never written down, so it earned no streak or credit.
    /// Only the latest finished window counts: older days the app never saw
    /// stay as they are. Returns true when it wrote something.
    @discardableResult
    func recordFinishedScheduledFast(asOf date: Date, profile: UserProfile) throws -> Bool {
        guard FastingPlan.read(from: profile).enabled else { return false }
        let cal = userCalendar
        var window = windowStartingOnDay(of: date, profile: profile)
        if window.end > date {
            let yesterday = cal.date(byAdding: .day, value: -1, to: date) ?? date
            window = windowStartingOnDay(of: yesterday, profile: profile)
        }
        guard window.end <= date else { return false }
        if let log = currentDailyLog(for: window.start), log.fastStart != nil || log.fastEnd != nil {
            return false
        }
        let log = upsertDailyLog(for: window.start)
        log.fastStart = window.start
        log.fastEnd = window.end
        log.fastBrokeEarly = false
        try modelContext.save()
        SyncHooks.fast(log)
        CompletionHistoryWriter.record(domain: .fasting, at: window.end, modelContext: modelContext)
        logger.info("Recorded finished scheduled fast ending \(window.end, privacy: .public)")
        return true
    }

    /// Records the latest finished scheduled fast for the stored profile, on
    /// the user's calendar, and tells the app when it wrote one so streaks
    /// and the companion catch up. Best effort: a failed save is logged.
    static func recordFinishedFast(modelContext: ModelContext, asOf date: Date = Date()) {
        guard let profile = modelContext.fetchFirstOrNil(FetchDescriptor<UserProfile>()) else { return }
        let service = FastingService(modelContext: modelContext,
                                     timezone: UserCalendar.timezone(modelContext: modelContext))
        do {
            if try service.recordFinishedScheduledFast(asOf: date, profile: profile) {
                NotificationCenter.default.post(name: .userStateChanged, object: nil)
            }
        } catch {
            Logger.app.error("Finished fast not recorded: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Finished fasts that start in the last `days` days through `date`,
    /// newest first: every DailyLog with both a start and an end.
    func recentFasts(days: Int = 7, asOf date: Date) -> [FastRecord] {
        let cal = userCalendar
        let since = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: date)) ?? date
        let logs = modelContext.fetchOrEmpty(FetchDescriptor<DailyLog>(
            predicate: #Predicate { $0.date >= since && $0.supersededAt == nil },
            sortBy: [SortDescriptor(\.date, order: .reverse)]))
        return logs.compactMap { log in
            guard let start = log.fastStart, let end = log.fastEnd, end > start else { return nil }
            return FastRecord(start: start, end: end, brokeEarly: log.fastBrokeEarly)
        }
    }

    // MARK: - Helpers

    private func currentDailyLog(for date: Date) -> DailyLog? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let day = cal.startOfDay(for: date)
        let descriptor = FetchDescriptor<DailyLog>(
            predicate: #Predicate<DailyLog> { $0.date == day && $0.supersededAt == nil }
        )
        return modelContext.fetchFirstOrNil(descriptor)
    }

    private func upsertDailyLog(for date: Date) -> DailyLog {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        return DailyLogStore(modelContext: modelContext, calendar: cal).upsert(for: date)
    }
}
