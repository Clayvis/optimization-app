import Foundation

/// Display and matching rules for effort records and training load, shared by
/// the Train hub, the InBody Coach and the session services. Foundation only
/// (pure, deterministic), so every rule is testable on any platform.
enum TrainingLoadPresentation {

    /// Heart-rate zones per record (WorkoutEffortRecord.zoneCount; repeated
    /// here so this file needs no SwiftData).
    static let zoneCount = 5

    // MARK: - Week card

    /// "Load 1,240 in the last 7 days, higher than usual". Nil when no workout
    /// with an effort record falls in the last 28 days (the card hides the
    /// line). The comparison is left out until there is enough history for a
    /// ratio.
    ///
    /// The load is `summary`'s rolling 7 days (today included, so a workout
    /// just finished shows). The comparison comes from `readiness` when
    /// given: the summary ending yesterday that Today's recovery verdict
    /// uses, so Train never says "about usual" on a morning Today says the
    /// load is well above usual.
    static func weekLine(_ summary: TrainingLoad.Summary,
                         readiness: TrainingLoad.Summary? = nil,
                         locale: Locale = .current) -> String? {
        guard summary.hasHistory else { return nil }
        let load = "Load \(wholeNumber(summary.acuteLoad, locale: locale)) in the last 7 days"
        guard let comparison = comparisonWords(readiness ?? summary) else { return load }
        return "\(load), \(comparison)"
    }

    /// The acute:chronic flag in plain words: a spike reads "higher than
    /// usual", detraining "lower than usual", anything between "about usual".
    /// Nil without a ratio.
    static func comparisonWords(_ summary: TrainingLoad.Summary) -> String? {
        guard summary.ratio != nil else { return nil }
        if summary.isSpike { return "higher than usual" }
        if summary.isDetraining { return "lower than usual" }
        return "about usual"
    }

    /// A rounded whole number with the locale's grouping ("1,240").
    static func wholeNumber(_ value: Double, locale: Locale = .current) -> String {
        guard value.isFinite else { return "0" }
        return Int(value.rounded()).formatted(.number.locale(locale))
    }

    // MARK: - Session rows

    /// "Effort 7 of 10", naming the source when it is not the user's own
    /// rating. An activity default is a guess, so it reads "Effort not rated".
    static func effortText(effort: Double?, basis: WorkoutEffortLoadBasis) -> String {
        guard let effort, effort.isFinite, effort > 0 else { return "Effort not rated" }
        let value = "Effort \(Int(effort.rounded())) of 10"
        switch basis {
        case .userEffort: return value
        case .appleEffort: return "\(value) (Apple estimate)"
        case .heartRate: return "\(value) (from heart rate)"
        case .activityDefault: return "Effort not rated"
        }
    }

    /// "Avg 142, max 171 bpm"; nil when neither was measured.
    static func heartRateText(average: Double?, max: Double?) -> String? {
        switch (beatsPerMinute(average), beatsPerMinute(max)) {
        case let (average?, max?): return "Avg \(average), max \(max) bpm"
        case let (average?, nil): return "Avg \(average) bpm"
        case let (nil, max?): return "Max \(max) bpm"
        case (nil, nil): return nil
        }
    }

    /// One detail line for a session row: effort, then heart rate.
    static func sessionEffortLine(effort: Double?, basis: WorkoutEffortLoadBasis,
                                  averageHR: Double?, maxHR: Double?) -> String {
        let parts = [effortText(effort: effort, basis: basis), heartRateText(average: averageHR, max: maxHR)]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// Whole beats per minute for a plausible reading, else nil.
    static func beatsPerMinute(_ value: Double?) -> Int? {
        guard let value, value.isFinite, TrainingLoad.plausibleHeartRate.contains(value) else { return nil }
        return Int(value.rounded())
    }

    // MARK: - Zones

    /// Each zone's share of the total zone time (five values summing to 1),
    /// all zeros when there is no zone time. Bad values count as zero.
    static func zoneFractions(_ zoneSeconds: [Double]) -> [Double] {
        let clean = cleanZones(zoneSeconds)
        let total = clean.reduce(0, +)
        guard total > 0 else { return Array(repeating: 0, count: zoneCount) }
        return clean.map { $0 / total }
    }

    /// True when at least half a minute was spent in some zone.
    static func hasZoneTime(_ zoneSeconds: [Double]) -> Bool {
        cleanZones(zoneSeconds).reduce(0, +) >= 30
    }

    /// `BasketballSession.hrZoneMinutes` from zone seconds: "zone1" to "zone5"
    /// mapped to whole minutes; zones under half a minute are left out.
    static func zoneMinutes(_ zoneSeconds: [Double]) -> [String: Int] {
        var result: [String: Int] = [:]
        for (index, seconds) in cleanZones(zoneSeconds).enumerated() {
            let minutes = Int((seconds / 60).rounded())
            if minutes > 0 { result["zone\(index + 1)"] = minutes }
        }
        return result
    }

    private static func cleanZones(_ zoneSeconds: [Double]) -> [Double] {
        (0..<zoneCount).map { index in
            guard index < zoneSeconds.count, zoneSeconds[index].isFinite else { return 0 }
            return max(0, zoneSeconds[index])
        }
    }

    // MARK: - Weekly trend

    struct WeekLoad: Sendable, Equatable {
        let weekStart: Date
        let load: Double
    }

    /// From the start of the oldest of `weeks` calendar weeks to the end of the
    /// week containing `asOf`: the fetch window for `weeklyLoads`.
    static func weeklyWindow(weeks: Int, asOf: Date, calendar: Calendar) -> DateInterval {
        let current = calendar.dateInterval(of: .weekOfYear, for: asOf)
            ?? DateInterval(start: calendar.startOfDay(for: asOf), duration: 0)
        let start = calendar.date(byAdding: .weekOfYear, value: -(max(1, weeks) - 1), to: current.start) ?? current.start
        return DateInterval(start: start, end: max(start, current.end))
    }

    /// Load per calendar week for the `weeks` weeks ending with the week that
    /// contains `asOf`, oldest first. Weeks without training read 0; days
    /// outside the window are ignored.
    static func weeklyLoads(daily: [Date: Double], weeks: Int, asOf: Date, calendar: Calendar) -> [WeekLoad] {
        let count = max(1, weeks)
        let window = weeklyWindow(weeks: count, asOf: asOf, calendar: calendar)
        let starts = (0..<count).compactMap { calendar.date(byAdding: .weekOfYear, value: $0, to: window.start) }
        var totals = [Date: Double]()
        for (day, load) in daily where load.isFinite && load > 0 {
            guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: day)?.start else { continue }
            totals[weekStart, default: 0] += load
        }
        return starts.map { WeekLoad(weekStart: $0, load: totals[$0] ?? 0) }
    }

    // MARK: - Matching a session to its record

    /// What matching needs from one effort record.
    struct RecordKey: Sendable, Equatable {
        let activity: WorkoutEffortActivity
        let start: Date
        let sessionRef: String?

        init(activity: WorkoutEffortActivity, start: Date, sessionRef: String?) {
            self.activity = activity
            self.start = start
            self.sessionRef = sessionRef
        }
    }

    /// Index of the record that belongs to a session: the same session
    /// reference first, else a record of a matching activity starting within
    /// the duplicate window (2 minutes), the same activity before another,
    /// then nearest start. Activities match as in the dedupe
    /// (`TrainingLoad.activitiesMatch`), so a custom session finds the Health
    /// cardio or other record it merged into when that record carries the
    /// user's rating. Nil when nothing matches.
    static func matchRecord(sessionRef: String?, activity: WorkoutEffortActivity, start: Date,
                            in records: [RecordKey]) -> Int? {
        if let sessionRef, let exact = records.firstIndex(where: { $0.sessionRef == sessionRef }) {
            return exact
        }
        func distance(_ key: RecordKey) -> TimeInterval { abs(key.start.timeIntervalSince(start)) }
        return records.enumerated()
            .filter { TrainingLoad.activitiesMatch($0.element.activity, activity)
                && distance($0.element) <= TrainingLoad.duplicateStartWindow }
            .min { lhs, rhs in
                let lhsSame = lhs.element.activity == activity
                if lhsSame != (rhs.element.activity == activity) { return lhsSame }
                return distance(lhs.element) < distance(rhs.element)
            }?
            .offset
    }

    // MARK: - Strength workouts without logged sets

    /// A strength workout's effort record, as the growth check sees it.
    struct StrengthRecord: Sendable, Equatable {
        let start: Date
        let end: Date
        let origin: WorkoutEffortOrigin
        let sessionRef: String?

        init(start: Date, end: Date, origin: WorkoutEffortOrigin, sessionRef: String?) {
            self.start = start
            self.end = end
            self.origin = origin
            self.sessionRef = sessionRef
        }
    }

    /// A lift session logged in the app.
    struct LoggedLift: Sendable, Equatable {
        let sessionRef: String?
        let date: Date
        let setCount: Int

        init(sessionRef: String?, date: Date, setCount: Int) {
            self.sessionRef = sessionRef
            self.date = date
            self.setCount = setCount
        }
    }

    static let unloggedStrengthLookbackDays = 14
    /// A logged lift starting this close to a recorded workout's window is
    /// the same training session.
    static let loggedLiftMargin: TimeInterval = 30 * 60

    /// Strength workouts recorded on the watch or imported from Health in the
    /// last 14 days with no logged sets in the app: no lift session with sets
    /// that shares the record's session reference or starts within 30 minutes
    /// of its window. Phone-logged records are never counted.
    static func unloggedStrengthCount(records: [StrengthRecord], lifts: [LoggedLift],
                                      asOf: Date, calendar: Calendar) -> Int {
        let since = calendar.date(byAdding: .day, value: -unloggedStrengthLookbackDays,
                                  to: calendar.startOfDay(for: asOf)) ?? asOf
        let withSets = lifts.filter { $0.setCount > 0 }
        return records.filter { record in
            guard record.origin != .phone, record.start >= since, record.start <= asOf else { return false }
            let lower = record.start.addingTimeInterval(-loggedLiftMargin)
            let upper = record.end.addingTimeInterval(loggedLiftMargin)
            return !withSets.contains { lift in
                if let ref = record.sessionRef, lift.sessionRef == ref { return true }
                return lift.date >= lower && lift.date <= upper
            }
        }.count
    }

    /// The InBody Coach note for strength workouts without logged sets; nil
    /// when every one has sets.
    static func unloggedStrengthLine(count: Int) -> String? {
        switch count {
        case ..<1: return nil
        case 1: return "Strength workout recorded on your watch. Log sets to track growth."
        default: return "\(count) strength workouts recorded on your watch. Log sets to track growth."
        }
    }
}
