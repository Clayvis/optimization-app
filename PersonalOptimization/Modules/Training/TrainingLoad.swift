import Foundation

/// Pure effort and training-load engine. Foundation only: no SwiftData, no
/// HealthKit, no UI, so every rule here is deterministic and testable on any
/// platform. Persistence lives in WorkoutEffortService; HealthKit reads live in
/// HealthKitService.
///
/// Units: heart rate in beats per minute, durations in seconds, effort on
/// Apple's 1-10 workout effort scale, load in session-RPE units
/// (effort x minutes).
enum TrainingLoad {

    // MARK: - Value inputs

    /// One heart-rate reading.
    struct HeartRateSample: Sendable, Equatable {
        let date: Date
        let bpm: Double

        init(date: Date, bpm: Double) {
            self.date = date
            self.bpm = bpm
        }
    }

    /// One session's start and load, the only inputs the daily math needs.
    struct SessionLoad: Sendable, Equatable {
        let start: Date
        let load: Double

        init(start: Date, load: Double) {
            self.start = start
            self.load = load
        }
    }

    // MARK: - Constants

    static let defaultMaxHR: Double = 185
    static let defaultRestingHR: Double = 60
    /// Records older than this do not count toward the observed max HR.
    static let observedMaxLookbackDays = 120
    /// Resting HR is the median of this many most recent daily values.
    static let restingHRSampleCount = 7
    /// Readings outside this range are treated as sensor noise.
    static let plausibleHeartRate: ClosedRange<Double> = 30...230
    /// Resting HR values outside this range are ignored.
    static let plausibleRestingHR: ClosedRange<Double> = 30...120
    /// A single reading never stands for more than this many seconds, so a
    /// stale sample cannot claim a long gap in zone time.
    static let maxSampleGap: TimeInterval = 120
    /// Heart-rate reserve below this many beats cannot place zones.
    static let minimumReserve: Double = 10
    /// Start-time window inside which two records of one activity are the
    /// same workout.
    static let duplicateStartWindow: TimeInterval = 120

    static let acuteDays = 7
    static let chronicDays = 28
    static let spikeRatio = 1.5
    static let detrainingRatio = 0.8
    static let heavyDayMultiplier = 1.5
    /// Training days needed (besides yesterday) before "heavy yesterday" is judged.
    static let minimumBaselineTrainingDays = 3

    // MARK: - Heart-rate profile

    enum MaxHRSource: String, Sendable, Equatable {
        case observed
        case agePredicted
        case defaultValue
    }

    enum RestingHRSource: String, Sendable, Equatable {
        case dailyLogs
        case defaultValue
    }

    /// The max and resting heart rate every zone and HR-effort calculation uses.
    struct HeartRateProfile: Sendable, Equatable {
        let maxHR: Double
        let restingHR: Double
        let maxSource: MaxHRSource
        let restingSource: RestingHRSource

        init(maxHR: Double, restingHR: Double, maxSource: MaxHRSource, restingSource: RestingHRSource) {
            self.maxHR = maxHR
            self.restingHR = restingHR
            self.maxSource = maxSource
            self.restingSource = restingSource
        }

        static let fallback = HeartRateProfile(maxHR: TrainingLoad.defaultMaxHR,
                                               restingHR: TrainingLoad.defaultRestingHR,
                                               maxSource: .defaultValue,
                                               restingSource: .defaultValue)
    }

    /// Whole years between `dateOfBirth` and `asOf`, or nil when unknown or
    /// implausible (under 5 or over 110).
    static func ageYears(dateOfBirth: Date?, asOf: Date, calendar: Calendar) -> Int? {
        guard let dateOfBirth, dateOfBirth < asOf,
              let years = calendar.dateComponents([.year], from: dateOfBirth, to: asOf).year,
              (5...110).contains(years) else { return nil }
        return years
    }

    /// Tanaka et al. (2001): 208 - 0.7 x age.
    static func agePredictedMaxHR(ageYears: Int) -> Double {
        208 - 0.7 * Double(ageYears)
    }

    /// Observed max wins only when it exceeds the age-predicted value (or the
    /// 185 default when age is unknown). Implausible observations are ignored.
    static func resolveMaxHR(observedMax: Double?, ageYears: Int?) -> (value: Double, source: MaxHRSource) {
        let baseline: (value: Double, source: MaxHRSource) = ageYears.map {
            (agePredictedMaxHR(ageYears: $0), .agePredicted)
        } ?? (defaultMaxHR, .defaultValue)
        if let observedMax, observedMax.isFinite, plausibleHeartRate.contains(observedMax),
           observedMax > baseline.value {
            return (observedMax, .observed)
        }
        return baseline
    }

    /// Median of the first `restingHRSampleCount` plausible values (pass them
    /// newest first), or the 60 bpm default when there are none.
    static func resolveRestingHR(recentValues: [Double]) -> (value: Double, source: RestingHRSource) {
        let usable = recentValues.filter { $0.isFinite && plausibleRestingHR.contains($0) }
            .prefix(restingHRSampleCount)
        guard let value = median(Array(usable)) else { return (defaultRestingHR, .defaultValue) }
        return (value, .dailyLogs)
    }

    static func heartRateProfile(observedMax: Double?, ageYears: Int?, recentRestingHR: [Double]) -> HeartRateProfile {
        let maxHR = resolveMaxHR(observedMax: observedMax, ageYears: ageYears)
        let resting = resolveRestingHR(recentValues: recentRestingHR)
        return HeartRateProfile(maxHR: maxHR.value, restingHR: resting.value,
                                maxSource: maxHR.source, restingSource: resting.source)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    // MARK: - Zones (% heart-rate reserve)

    /// (bpm - resting) / (max - resting), or nil when the reserve is too small
    /// to mean anything or the reading is not a number.
    static func heartRateReserveFraction(bpm: Double, profile: HeartRateProfile) -> Double? {
        let reserve = profile.maxHR - profile.restingHR
        guard bpm.isFinite, reserve.isFinite, reserve >= minimumReserve else { return nil }
        return (bpm - profile.restingHR) / reserve
    }

    /// Zone 1-5: Z1 < 60%, Z2 60-70%, Z3 70-80%, Z4 80-90%, Z5 >= 90% of reserve.
    static func zone(forBPM bpm: Double, profile: HeartRateProfile) -> Int {
        guard let fraction = heartRateReserveFraction(bpm: bpm, profile: profile) else { return 1 }
        switch fraction {
        case ..<0.60: return 1
        case ..<0.70: return 2
        case ..<0.80: return 3
        case ..<0.90: return 4
        default: return 5
        }
    }

    /// Seconds in each zone (index 0 = Z1) from readings inside [start, end).
    /// Readings are sorted first; each counts until the next reading or `end`,
    /// never longer than `maxGap`. Implausible readings are dropped.
    static func zoneSeconds(samples: [HeartRateSample],
                            start: Date,
                            end: Date,
                            profile: HeartRateProfile,
                            maxGap: TimeInterval = maxSampleGap) -> [Double] {
        var result = [Double](repeating: 0, count: 5)
        guard end > start, maxGap > 0 else { return result }
        let readings = samples
            .filter { $0.date >= start && $0.date < end && $0.bpm.isFinite && plausibleHeartRate.contains($0.bpm) }
            .sorted { $0.date < $1.date }
        for (index, reading) in readings.enumerated() {
            let next = index + 1 < readings.count ? readings[index + 1].date : end
            let span = min(next.timeIntervalSince(reading.date), maxGap)
            guard span > 0 else { continue }
            result[zone(forBPM: reading.bpm, profile: profile) - 1] += span
        }
        return result
    }

    /// Mean and max of plausible readings inside [start, end), nil when none.
    static func averageAndMax(samples: [HeartRateSample], start: Date, end: Date) -> (average: Double?, max: Double?) {
        let values = samples
            .filter { $0.date >= start && $0.date < end && $0.bpm.isFinite && plausibleHeartRate.contains($0.bpm) }
            .map(\.bpm)
        guard let maxValue = values.max() else { return (nil, nil) }
        return (values.reduce(0, +) / Double(values.count), maxValue)
    }

    // MARK: - Session effort and load

    struct EffortResolution: Sendable, Equatable {
        let effort: Double
        let basis: WorkoutEffortLoadBasis
    }

    /// Effort when nothing was measured: lift 6, basketball 7, swim 6,
    /// custom 5, cardio 5, other 5.
    static func defaultEffort(for activity: WorkoutEffortActivity) -> Double {
        switch activity {
        case .lift: return 6
        case .basketball: return 7
        case .swim: return 6
        case .custom, .cardio, .other: return 5
        }
    }

    /// 1 + 9 x clamp((%HRR - 0.40) / 0.50): 40% of reserve or less reads as
    /// 1, 90% or more as 10. Nil when the average or the reserve is unusable.
    static func effortFromHeartRate(averageHR: Double, profile: HeartRateProfile) -> Double? {
        guard plausibleHeartRate.contains(averageHR),
              let fraction = heartRateReserveFraction(bpm: averageHR, profile: profile) else { return nil }
        let scaled = min(max((fraction - 0.40) / 0.50, 0), 1)
        return 1 + 9 * scaled
    }

    /// A 1-10 effort, or nil for missing, non-finite or out-of-range values.
    static func validEffort(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (1...10).contains(value) else { return nil }
        return value
    }

    /// The user's rating, else Apple's estimate, else heart rate, else the
    /// activity default.
    static func resolveEffort(userEffort: Double?,
                              estimatedEffort: Double?,
                              averageHR: Double?,
                              activity: WorkoutEffortActivity,
                              profile: HeartRateProfile) -> EffortResolution {
        if let user = validEffort(userEffort) {
            return EffortResolution(effort: user, basis: .userEffort)
        }
        if let estimate = validEffort(estimatedEffort) {
            return EffortResolution(effort: estimate, basis: .appleEffort)
        }
        if let averageHR, let fromHR = effortFromHeartRate(averageHR: averageHR, profile: profile) {
            return EffortResolution(effort: fromHR, basis: .heartRate)
        }
        return EffortResolution(effort: defaultEffort(for: activity), basis: .activityDefault)
    }

    /// Session-RPE load: effort x minutes. Negative or non-finite inputs give 0.
    static func load(effort: Double, durationSeconds: Double) -> Double {
        guard effort.isFinite, durationSeconds.isFinite else { return 0 }
        return max(0, effort) * max(0, durationSeconds) / 60
    }

    // MARK: - Daily load and acute/chronic summary

    enum Flag: String, CaseIterable, Sendable {
        /// Acute:chronic ratio above 1.5.
        case spike
        /// Acute:chronic ratio below 0.8.
        case detraining
        /// Yesterday's load above 1.5 x the 28-day average training day.
        case heavyYesterday
    }

    /// Training load as of one day. Acute is the 7-day sum, chronic the 28-day
    /// sum / 4 (a weekly average), both ending on `windowEnd`.
    struct Summary: Sendable, Equatable {
        /// Start of the as-of day.
        let day: Date
        /// Last day inside the acute and chronic windows (the as-of day, or
        /// the day before when today is excluded).
        let windowEnd: Date
        let todayLoad: Double
        let yesterdayLoad: Double
        let acuteLoad: Double
        let chronicWeeklyLoad: Double
        /// acute / chronic; nil when chronic is below one average session
        /// (fewer than 4 sessions in 28 days), when tracked history does not
        /// yet cover the whole chronic window, or there is no history.
        let ratio: Double?
        /// Mean load of training days in the chronic window, yesterday excluded;
        /// nil with fewer than `minimumBaselineTrainingDays` such days.
        let averageTrainingDayLoad: Double?
        let sessionsLast7Days: Int
        let sessionsLast28Days: Int
        let flags: Set<Flag>

        var isSpike: Bool { flags.contains(.spike) }
        var isDetraining: Bool { flags.contains(.detraining) }
        var heavyYesterday: Bool { flags.contains(.heavyYesterday) }
        var hasHistory: Bool { sessionsLast28Days > 0 }
    }

    /// Loads summed per calendar day (start of day in `calendar`).
    static func dailyLoads(_ sessions: [SessionLoad], calendar: Calendar) -> [Date: Double] {
        var result: [Date: Double] = [:]
        for session in sessions where session.load.isFinite && session.load > 0 {
            result[calendar.startOfDay(for: session.start), default: 0] += session.load
        }
        return result
    }

    /// Builds the summary for `asOf`. With `includeToday` false the windows end
    /// yesterday, which is what a readiness check before today's training wants.
    ///
    /// `historyStart` is when load tracking began (`trackingStart`, over
    /// every record, not just this window's). The ratio, and so spike and
    /// detraining, needs tracked history across the whole chronic window:
    /// right after an install or the upgrade that added effort records, the
    /// chronic window is mostly empty, so a steady week read as up to 4x the
    /// "usual". Nil skips the check (the caller's sessions are complete
    /// history, as in the engine's own tests).
    static func summary(sessions: [SessionLoad],
                        asOf: Date,
                        calendar: Calendar,
                        includeToday: Bool = true,
                        historyStart: Date? = nil) -> Summary {
        let today = calendar.startOfDay(for: asOf)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let windowEnd = includeToday ? today : yesterday
        let daily = dailyLoads(sessions, calendar: calendar)

        func days(_ count: Int) -> [Date] {
            (0..<count).compactMap { calendar.date(byAdding: .day, value: -$0, to: windowEnd) }
        }
        let acuteWindow = days(acuteDays)
        let chronicWindow = days(chronicDays)
        let acuteSet = Set(acuteWindow)
        let chronicSet = Set(chronicWindow)

        let acute = acuteWindow.reduce(0) { $0 + (daily[$1] ?? 0) }
        let chronicTotal = chronicWindow.reduce(0) { $0 + (daily[$1] ?? 0) }
        let chronic = chronicTotal / Double(chronicDays / acuteDays)

        let sessionDays = sessions.filter { $0.load.isFinite }.map { calendar.startOfDay(for: $0.start) }
        let sessions7 = sessionDays.filter { acuteSet.contains($0) }.count
        let sessions28 = sessionDays.filter { chronicSet.contains($0) }.count

        let averageSession = sessions28 > 0 ? chronicTotal / Double(sessions28) : 0
        let coversChronicWindow = historyCovers(chronicWindow, historyStart: historyStart, calendar: calendar)
        let ratio: Double? = (coversChronicWindow && sessions28 > 0 && chronic > 0 && chronic >= averageSession)
            ? acute / chronic : nil

        let baselineDays = chronicWindow.filter { $0 != yesterday }.compactMap { daily[$0] }.filter { $0 > 0 }
        let averageTrainingDay: Double? = baselineDays.count >= minimumBaselineTrainingDays
            ? baselineDays.reduce(0, +) / Double(baselineDays.count)
            : nil
        let yesterdayLoad = daily[yesterday] ?? 0

        var flags = Set<Flag>()
        if let ratio {
            if ratio > spikeRatio { flags.insert(.spike) }
            if ratio < detrainingRatio { flags.insert(.detraining) }
        }
        if let averageTrainingDay, yesterdayLoad > 0, yesterdayLoad > heavyDayMultiplier * averageTrainingDay {
            flags.insert(.heavyYesterday)
        }

        return Summary(day: today,
                       windowEnd: windowEnd,
                       todayLoad: daily[today] ?? 0,
                       yesterdayLoad: yesterdayLoad,
                       acuteLoad: acute,
                       chronicWeeklyLoad: chronic,
                       ratio: ratio,
                       averageTrainingDayLoad: averageTrainingDay,
                       sessionsLast7Days: sessions7,
                       sessionsLast28Days: sessions28,
                       flags: flags)
    }

    /// True when tracking began on or before the first day of `window`
    /// (days newest first), or when no start is given.
    static func historyCovers(_ window: [Date], historyStart: Date?, calendar: Calendar) -> Bool {
        guard let historyStart else { return true }
        guard let firstDay = window.last else { return false }
        return calendar.startOfDay(for: historyStart) <= firstDay
    }

    /// One effort record as `trackingStart` sees it.
    struct TrackedWorkout: Sendable, Equatable {
        let start: Date
        let createdAt: Date
        /// True for a record imported from Health (origin healthImport).
        let imported: Bool

        init(start: Date, createdAt: Date, imported: Bool) {
            self.start = start
            self.createdAt = createdAt
            self.imported = imported
        }
    }

    /// When load tracking began: the `historyStart` every summary of stored
    /// records uses. A session logged in the app or on the watch gets its
    /// record as it ends, so its start counts. A Health import can describe a
    /// workout from before tracking began (the first launch imports a week
    /// back, while that week's sessions in the app were never recorded), so
    /// it counts from when it was written (`createdAt`). Never earlier than
    /// the oldest workout, so a missing creation time (`.distantPast`) falls
    /// back to it. Nil without records.
    static func trackingStart(_ records: [TrackedWorkout]) -> Date? {
        guard let oldestWorkout = records.map(\.start).min() else { return nil }
        let firstWritten = records.map { $0.imported ? $0.createdAt : $0.start }.min() ?? oldestWorkout
        return max(oldestWorkout, firstWritten)
    }

    // MARK: - Duplicate resolution

    /// What the dedupe rule needs to know about one record. `key` is the
    /// caller's handle (an index), returned in the groups.
    struct DedupeCandidate: Sendable, Equatable {
        let key: Int
        let activity: WorkoutEffortActivity
        let start: Date
        let hkWorkoutUUID: String?
        let origin: WorkoutEffortOrigin
        let hasUserEffort: Bool
        let hasHeartRate: Bool
        let createdAt: Date
        /// Final tie-breaker (a record ID string) so the winner is the same on
        /// every device.
        let tieBreaker: String

        init(key: Int, activity: WorkoutEffortActivity, start: Date, hkWorkoutUUID: String?,
             origin: WorkoutEffortOrigin, hasUserEffort: Bool, hasHeartRate: Bool,
             createdAt: Date, tieBreaker: String) {
            self.key = key
            self.activity = activity
            self.start = start
            self.hkWorkoutUUID = hkWorkoutUUID
            self.origin = origin
            self.hasUserEffort = hasUserEffort
            self.hasHeartRate = hasHeartRate
            self.createdAt = createdAt
            self.tieBreaker = tieBreaker
        }
    }

    /// One workout: the record to keep and the records it supersedes.
    struct DuplicateGroup: Sendable, Equatable {
        let winner: Int
        let losers: [Int]
    }

    /// True when two records' activities can describe the same workout: the
    /// same activity, or an in-app custom activity (Running, Cycling, Yoga)
    /// against a Health workout that imported as cardio or other.
    static func activitiesMatch(_ lhs: WorkoutEffortActivity, _ rhs: WorkoutEffortActivity) -> Bool {
        if lhs == rhs { return true }
        let healthKinds: Set<WorkoutEffortActivity> = [.cardio, .other]
        return (lhs == .custom && healthKinds.contains(rhs)) || (rhs == .custom && healthKinds.contains(lhs))
    }

    /// Groups records that describe the same workout. Records sharing an
    /// HKWorkout UUID are one workout. A record without a UUID joins a record
    /// of a matching activity (`activitiesMatch`) starting within 2 minutes;
    /// two different UUIDs never merge. Every candidate lands in exactly one
    /// group.
    static func duplicateGroups(_ candidates: [DedupeCandidate]) -> [DuplicateGroup] {
        // 1. Same HKWorkout UUID.
        var units: [[DedupeCandidate]] = []
        var unitByUUID: [String: Int] = [:]
        for candidate in candidates {
            if let uuid = normalizedUUID(candidate.hkWorkoutUUID) {
                if let index = unitByUUID[uuid] {
                    units[index].append(candidate)
                } else {
                    unitByUUID[uuid] = units.count
                    units.append([candidate])
                }
            } else {
                units.append([candidate])
            }
        }

        // 2. Same activity, start within the window, at most one UUID per cluster.
        struct Cluster {
            var members: [DedupeCandidate]
            var uuid: String?
            var activity: WorkoutEffortActivity
        }
        let orderedUnits = units.sorted { lhs, rhs in
            let left = lhs.map(\.start).min() ?? .distantPast
            let right = rhs.map(\.start).min() ?? .distantPast
            if left != right { return left < right }
            return (lhs.first?.key ?? 0) < (rhs.first?.key ?? 0)
        }
        var clusters: [Cluster] = []
        for unit in orderedUnits {
            guard let lead = unit.max(by: { prefers($1, over: $0) }) else { continue }
            let uuid = unit.compactMap { normalizedUUID($0.hkWorkoutUUID) }.first
            let match = clusters.firstIndex { cluster in
                guard activitiesMatch(cluster.activity, lead.activity) else { return false }
                if cluster.uuid != nil && uuid != nil { return false }
                return cluster.members.contains { member in
                    unit.contains { abs(member.start.timeIntervalSince($0.start)) <= duplicateStartWindow }
                }
            }
            if let match {
                clusters[match].members.append(contentsOf: unit)
                clusters[match].uuid = clusters[match].uuid ?? uuid
            } else {
                clusters.append(Cluster(members: unit, uuid: uuid, activity: lead.activity))
            }
        }

        // 3. Pick the winner of each cluster.
        return clusters.compactMap { cluster in
            let ranked = cluster.members.sorted { prefers($0, over: $1) }
            guard let winner = ranked.first else { return nil }
            return DuplicateGroup(winner: winner.key, losers: ranked.dropFirst().map(\.key))
        }
    }

    /// True when `lhs` should be kept over `rhs`: user effort first, then the
    /// watch, then an in-app phone log, then heart-rate data, then the oldest
    /// record, then the ID.
    static func prefers(_ lhs: DedupeCandidate, over rhs: DedupeCandidate) -> Bool {
        if lhs.hasUserEffort != rhs.hasUserEffort { return lhs.hasUserEffort }
        let lhsOrigin = originRank(lhs.origin)
        let rhsOrigin = originRank(rhs.origin)
        if lhsOrigin != rhsOrigin { return lhsOrigin > rhsOrigin }
        if lhs.hasHeartRate != rhs.hasHeartRate { return lhs.hasHeartRate }
        if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
        return lhs.tieBreaker < rhs.tieBreaker
    }

    /// Higher is preferred: watch, then phone, then a Health import.
    static func originRank(_ origin: WorkoutEffortOrigin) -> Int {
        switch origin {
        case .watch: return 2
        case .phone: return 1
        case .healthImport: return 0
        }
    }

    private static func normalizedUUID(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespaces).uppercased()
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - Summary text (coach context and UI)

    /// Apple's effort words: 1-3 Easy, 4-6 Moderate, 7-8 Hard, 9-10 All out.
    static func effortLabel(_ effort: Double) -> String {
        let rounded = effort.isFinite ? effort.rounded() : 0
        switch rounded {
        case ..<4: return "Easy"
        case ..<7: return "Moderate"
        case ..<9: return "Hard"
        default: return "All out"
        }
    }

    /// "6" for whole numbers, "6.5" otherwise.
    static func effortText(_ effort: Double) -> String {
        guard effort.isFinite else { return "0" }
        let tenths = (effort * 10).rounded() / 10
        return tenths == tenths.rounded() ? String(Int(tenths)) : String(format: "%.1f", tenths)
    }

    static func loadText(_ load: Double) -> String {
        guard load.isFinite else { return "0" }
        return String(Int(load.rounded()))
    }

    static func basisDescription(_ basis: WorkoutEffortLoadBasis) -> String {
        switch basis {
        case .userEffort: return "Your rating"
        case .appleEffort: return "Apple estimate"
        case .heartRate: return "From heart rate"
        case .activityDefault: return "Typical for this activity"
        }
    }

    /// Short state of the acute:chronic ratio.
    static func ratioDescription(_ summary: Summary) -> String {
        guard let ratio = summary.ratio else { return "Not enough history yet" }
        if ratio > spikeRatio { return "Load spike" }
        if ratio < detrainingRatio { return "Below your usual load" }
        return "Steady"
    }

    /// "Z2 12 min, Z3 20 min"; zones under half a minute are left out.
    static func zoneSummary(_ zoneSeconds: [Double]) -> String {
        let parts = zoneSeconds.prefix(5).enumerated().compactMap { index, seconds -> String? in
            guard seconds.isFinite, seconds >= 30 else { return nil }
            return "Z\(index + 1) \(Int((seconds / 60).rounded())) min"
        }
        return parts.isEmpty ? "No heart-rate zones" : parts.joined(separator: ", ")
    }

    /// One line for the coach context.
    static func coachSummary(_ summary: Summary) -> String {
        var line = "Training load (effort x minutes): last 7 days \(loadText(summary.acuteLoad))"
        line += " over \(summary.sessionsLast7Days) session\(summary.sessionsLast7Days == 1 ? "" : "s")"
        line += ", 4-week weekly average \(loadText(summary.chronicWeeklyLoad))"
        if let ratio = summary.ratio {
            line += ", ratio \(String(format: "%.2f", ratio)) (\(ratioDescription(summary).lowercased()))"
        } else {
            line += ", ratio not available yet"
        }
        line += ". Yesterday \(loadText(summary.yesterdayLoad))"
        if summary.heavyYesterday { line += ", heavier than usual" }
        line += "."
        return line
    }
}
