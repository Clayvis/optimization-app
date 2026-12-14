import Foundation
import SwiftData
import os

enum WorkoutEffortError: LocalizedError {
    case invalidInterval

    var errorDescription: String? {
        switch self {
        case .invalidInterval: return "A workout needs an end time after its start."
        }
    }
}

/// Writes and reads WorkoutEffortRecord rows (SchemaV14) and turns them into
/// training load. Shared by the phone and the watch (Modules/Training is in
/// both targets), so it depends only on SwiftData, the shared models and the
/// pure TrainingLoad engine.
///
/// Retention: nothing here deletes. Duplicates of one workout are superseded
/// (`supersededAt`), never removed, and every query skips superseded rows.
@MainActor
final class WorkoutEffortService {

    /// One finished workout as a writer knows it. Nil fields mean "not
    /// measured" and never clear a value already stored.
    struct SessionInput: Sendable, Equatable {
        var activity: WorkoutEffortActivity
        var title: String
        var origin: WorkoutEffortOrigin
        var start: Date
        var end: Date
        var sessionRef: String?
        var hkWorkoutUUID: UUID?
        var activeKcal: Double?
        var averageHR: Double?
        var maxHR: Double?
        /// Readings for zone time; ignored when `zoneSeconds` is given.
        var heartRateSamples: [TrainingLoad.HeartRateSample]
        /// Zone durations already measured (the watch accumulates them live).
        var zoneSeconds: [Double]?
        var userEffort: Double?
        var estimatedEffort: Double?
        /// Health's active duration (HKWorkout.duration, pauses excluded).
        /// When shorter than `end - start` it is the duration load is scored
        /// on; the start and end stay wall clock for matching.
        var activeDurationSeconds: Double?

        init(activity: WorkoutEffortActivity,
             title: String = "",
             origin: WorkoutEffortOrigin,
             start: Date,
             end: Date,
             sessionRef: String? = nil,
             hkWorkoutUUID: UUID? = nil,
             activeKcal: Double? = nil,
             averageHR: Double? = nil,
             maxHR: Double? = nil,
             heartRateSamples: [TrainingLoad.HeartRateSample] = [],
             zoneSeconds: [Double]? = nil,
             userEffort: Double? = nil,
             estimatedEffort: Double? = nil,
             activeDurationSeconds: Double? = nil) {
            self.activity = activity
            self.title = title
            self.origin = origin
            self.start = start
            self.end = end
            self.sessionRef = sessionRef
            self.hkWorkoutUUID = hkWorkoutUUID
            self.activeKcal = activeKcal
            self.averageHR = averageHR
            self.maxHR = maxHR
            self.heartRateSamples = heartRateSamples
            self.zoneSeconds = zoneSeconds
            self.userEffort = userEffort
            self.estimatedEffort = estimatedEffort
            self.activeDurationSeconds = activeDurationSeconds
        }

        /// Seconds the load is scored on: Health's active duration when it is
        /// positive and shorter than the wall-clock window, else the window.
        var scoredDurationSeconds: Double {
            let wallClock = end.timeIntervalSince(start)
            guard let active = activeDurationSeconds, active.isFinite, active > 0 else { return wallClock }
            return min(active, wallClock)
        }
    }

    private let modelContext: ModelContext
    private let calendar: Calendar
    private let now: () -> Date
    private let logger = Logger.persistence

    init(modelContext: ModelContext, calendar: Calendar, now: @escaping () -> Date = Date.init) {
        self.modelContext = modelContext
        self.calendar = calendar
        self.now = now
    }

    /// The service on the user's calendar, so day keys match every other
    /// workout path.
    static func forUser(modelContext: ModelContext) -> WorkoutEffortService {
        WorkoutEffortService(modelContext: modelContext, calendar: UserCalendar.current(modelContext: modelContext))
    }

    // MARK: - Writes

    /// Creates or updates the record for a session logged on the phone or the
    /// watch. An existing live record is found by `sessionRef`, then by
    /// HealthKit UUID; provided values replace stored ones.
    /// - Throws: `WorkoutEffortError.invalidInterval` when `end` is not after
    ///   `start`; SwiftData save errors when `saving` is true.
    @discardableResult
    func record(_ input: SessionInput, dateOfBirth: Date? = nil, saving: Bool = true) throws -> WorkoutEffortRecord {
        guard input.end > input.start else { throw WorkoutEffortError.invalidInterval }
        let existing = input.sessionRef.flatMap { liveRecord(forSessionRef: $0) }
            ?? input.hkWorkoutUUID.flatMap { liveRecord(forHealthKitUUID: $0) }
        let target = existing ?? insertRecord(for: input)
        apply(input, to: target, mode: .replace, dateOfBirth: dateOfBirth)
        if saving && modelContext.hasChanges { try modelContext.save() }
        return target
    }

    /// Creates or refreshes the record for an HKWorkout imported from Health.
    /// A live record with the same UUID is refreshed in place: an imported
    /// record takes the newer Health values; a watch or phone record only
    /// fills gaps (plus Apple's estimate, which Health owns). Duplicates
    /// without a UUID are left to `reconcile`.
    /// - Throws: `WorkoutEffortError.invalidInterval`; SwiftData save errors
    ///   when `saving` is true.
    @discardableResult
    func recordHealthImport(_ input: SessionInput,
                            dateOfBirth: Date? = nil,
                            saving: Bool = true) throws -> WorkoutEffortRecord {
        guard input.end > input.start else { throw WorkoutEffortError.invalidInterval }
        var imported = input
        imported.origin = .healthImport
        let target: WorkoutEffortRecord
        let mode: ApplyMode
        if let existing = imported.hkWorkoutUUID.flatMap({ liveRecord(forHealthKitUUID: $0) }) {
            target = existing
            mode = existing.origin == .healthImport ? .replace : .fillGaps
        } else {
            target = insertRecord(for: imported)
            mode = .replace
        }
        apply(imported, to: target, mode: mode, dateOfBirth: dateOfBirth)
        if saving && modelContext.hasChanges { try modelContext.save() }
        return target
    }

    /// Sets or clears the user's 1-10 rating and recomputes the load. Values
    /// outside 1-10 clear the rating.
    /// - Throws: SwiftData save errors.
    func setUserEffort(_ effort: Double?, for record: WorkoutEffortRecord, dateOfBirth: Date? = nil) throws {
        assign(record, \.userEffort, TrainingLoad.validEffort(effort))
        recompute(record, profile: heartRateProfile(asOf: record.endDate, dateOfBirth: dateOfBirth,
                                                    sessionMax: record.maxHR))
        if modelContext.hasChanges { try modelContext.save() }
    }

    /// Resolves duplicate records of one workout (same HKWorkout UUID, or the
    /// same activity starting within 2 minutes). The kept record takes any
    /// value it lacks from the others; the others get `supersededAt`. Returns
    /// how many records were superseded. Never deletes.
    /// - Throws: SwiftData fetch or save errors.
    @discardableResult
    func reconcile(saving: Bool = true) throws -> Int {
        let live = try modelContext.fetch(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate { $0.supersededAt == nil },
            sortBy: [SortDescriptor(\.startDate)]
        ))
        guard live.count > 1 else { return 0 }
        let stamp = now()
        var superseded = 0
        for group in TrainingLoad.duplicateGroups(WorkoutEffortRecord.dedupeCandidates(live)) where !group.losers.isEmpty {
            let winner = live[group.winner]
            let losers = group.losers.map { live[$0] }
            merge(losers, into: winner)
            for loser in losers {
                loser.supersededAt = stamp
                superseded += 1
            }
            recompute(winner, profile: heartRateProfile(asOf: winner.endDate, sessionMax: winner.maxHR))
        }
        if superseded > 0 {
            logger.notice("WorkoutEffortService.reconcile superseded \(superseded, privacy: .public) duplicate effort records (non-destructive).")
        }
        if saving && modelContext.hasChanges { try modelContext.save() }
        return superseded
    }

    // MARK: - Reads

    /// Live records starting in [interval.start, interval.end), oldest first,
    /// with not-yet-reconciled duplicates collapsed to the record reconcile
    /// would keep, so a load is never counted twice.
    func liveRecords(in interval: DateInterval) -> [WorkoutEffortRecord] {
        let start = interval.start
        let end = interval.end
        let records = modelContext.fetchOrEmpty(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate { $0.supersededAt == nil && $0.startDate >= start && $0.startDate < end },
            sortBy: [SortDescriptor(\.startDate)]
        ))
        return Self.collapsingDuplicates(records)
    }

    /// `records` (live rows) minus not-yet-reconciled duplicates: each
    /// workout keeps the record `reconcile` would keep. Order is preserved.
    /// Lets views that already hold a `@Query` result count each load once.
    static func collapsingDuplicates(_ records: [WorkoutEffortRecord]) -> [WorkoutEffortRecord] {
        WorkoutEffortRecord.collapsingDuplicates(records)
    }

    func liveRecord(forSessionRef ref: String) -> WorkoutEffortRecord? {
        modelContext.fetchFirstOrNil(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate { $0.sessionRef == ref && $0.supersededAt == nil }
        ))
    }

    func liveRecord(forHealthKitUUID uuid: UUID) -> WorkoutEffortRecord? {
        let value = uuid.uuidString
        return modelContext.fetchFirstOrNil(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate { $0.hkWorkoutUUID == value && $0.supersededAt == nil }
        ))
    }

    /// What to read from Health for an imported workout.
    enum HealthRead: Equatable, Sendable {
        /// Statistics, heart-rate readings and effort scores.
        case everything
        /// Only the two effort-score queries (cheap, limit 1 each).
        case effortScores
        case nothing
    }

    /// What Health should be asked for this workout: everything without a
    /// live record or heart rate; the effort scores while the user's own
    /// rating is missing (a rating made on the watch after the workout, or
    /// an edit in Fitness, reaches Health later than Apple's estimate);
    /// nothing once both are stored. Imports cover the last 7 days, so the
    /// rating is looked for that long.
    func healthRead(forHealthKitUUID uuid: UUID) -> HealthRead {
        guard let record = liveRecord(forHealthKitUUID: uuid), record.avgHR != nil else { return .everything }
        return record.userEffort == nil ? .effortScores : .nothing
    }

    /// Load per day (start of day on the service calendar) for live records in
    /// `interval`.
    func dailyLoads(in interval: DateInterval) -> [Date: Double] {
        TrainingLoad.dailyLoads(liveRecords(in: interval).map { sessionLoad($0) }, calendar: calendar)
    }

    /// Acute/chronic summary as of `date`. Pass `includeToday: false` for a
    /// readiness check before today's training. The ratio waits until load
    /// tracking covers the chronic window (`historyStart`).
    func summary(asOf date: Date, includeToday: Bool = true) -> TrainingLoad.Summary {
        let today = calendar.startOfDay(for: date)
        let lookback = TrainingLoad.chronicDays + 1
        let start = calendar.date(byAdding: .day, value: -lookback, to: today) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? date
        let sessions = liveRecords(in: DateInterval(start: start, end: max(start, end))).map { sessionLoad($0) }
        return TrainingLoad.summary(sessions: sessions, asOf: date, calendar: calendar, includeToday: includeToday,
                                    historyStart: historyStart())
    }

    /// When load tracking began (`TrainingLoad.trackingStart` over the live
    /// records). Nil without records. Reads only the three records the rule
    /// can pick: the oldest workout logged in the app or on the watch, the
    /// oldest Health import, and the Health import written first.
    func historyStart() -> Date? {
        let imported = WorkoutEffortOrigin.healthImport.rawValue
        func first(_ predicate: Predicate<WorkoutEffortRecord>,
                   by sort: SortDescriptor<WorkoutEffortRecord>) -> WorkoutEffortRecord? {
            var descriptor = FetchDescriptor<WorkoutEffortRecord>(predicate: predicate, sortBy: [sort])
            descriptor.fetchLimit = 1
            return modelContext.fetchFirstOrNil(descriptor)
        }
        let inApp = #Predicate<WorkoutEffortRecord> { $0.supersededAt == nil && $0.originRaw != imported }
        let fromHealth = #Predicate<WorkoutEffortRecord> { $0.supersededAt == nil && $0.originRaw == imported }
        let candidates = [first(inApp, by: SortDescriptor(\.startDate)),
                          first(fromHealth, by: SortDescriptor(\.startDate)),
                          first(fromHealth, by: SortDescriptor(\.createdAt))].compactMap { $0 }
        return Self.historyStart(of: candidates)
    }

    /// When load tracking began for `records` (live rows), by the same rule
    /// as `historyStart()`. For views that already hold a `@Query` result.
    static func historyStart(of records: [WorkoutEffortRecord]) -> Date? {
        TrainingLoad.trackingStart(records.map {
            TrainingLoad.TrackedWorkout(start: $0.startDate, createdAt: $0.createdAt, imported: $0.origin == .healthImport)
        })
    }

    /// Max and resting heart rate as of `date`: observed max from the last
    /// 120 days of records (and `sessionMax`, the session being scored) when it
    /// beats the age-predicted value; age from `dateOfBirth`, else the
    /// profile's date of birth; resting HR as the median of the last 7
    /// DailyLog values.
    func heartRateProfile(asOf date: Date,
                          dateOfBirth: Date? = nil,
                          sessionMax: Double? = nil) -> TrainingLoad.HeartRateProfile {
        let since = calendar.date(byAdding: .day, value: -TrainingLoad.observedMaxLookbackDays, to: date) ?? date
        let recent = modelContext.fetchOrEmpty(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate { $0.supersededAt == nil && $0.startDate >= since && $0.startDate <= date }
        ))
        let observed = (recent.compactMap(\.maxHR) + [sessionMax].compactMap { $0 })
            .filter { $0.isFinite && TrainingLoad.plausibleHeartRate.contains($0) }
            .max()
        let age = TrainingLoad.ageYears(dateOfBirth: dateOfBirth ?? profileDateOfBirth(), asOf: date, calendar: calendar)
        return TrainingLoad.heartRateProfile(observedMax: observed, ageYears: age, recentRestingHR: recentRestingHR(asOf: date))
    }

    /// The profile's date of birth when set (`.distantPast` means unset), else
    /// Health's.
    func resolveDateOfBirth(healthKit: (any HealthKitServiceProtocol)?) async -> Date? {
        if let stored = profileDateOfBirth() { return stored }
        return await healthKit?.fetchDateOfBirth()
    }

    // MARK: - Internals

    private enum ApplyMode {
        /// Provided values replace stored ones.
        case replace
        /// Provided values only fill nil or empty fields; Apple's estimate
        /// still updates.
        case fillGaps
    }

    private func insertRecord(for input: SessionInput) -> WorkoutEffortRecord {
        let record = WorkoutEffortRecord(activity: input.activity, origin: input.origin,
                                         startDate: input.start, endDate: input.end,
                                         title: input.title, createdAt: now())
        modelContext.insert(record)
        return record
    }

    private func apply(_ input: SessionInput, to record: WorkoutEffortRecord, mode: ApplyMode, dateOfBirth: Date?) {
        let derived = TrainingLoad.averageAndMax(samples: input.heartRateSamples, start: input.start, end: input.end)
        let averageHR = input.averageHR ?? derived.average
        let maxHR = input.maxHR ?? derived.max
        let replace = mode == .replace

        if replace {
            let sameWindow = record.startDate == input.start && record.endDate == input.end
            assign(record, \.startDate, input.start)
            assign(record, \.endDate, input.end)
            // A refresh without Health's active duration (an effort-only
            // read) keeps one already stored for the same window.
            if input.activeDurationSeconds != nil || !sameWindow || record.durationSeconds <= 0 {
                assign(record, \.durationSeconds, input.scoredDurationSeconds)
            }
            assign(record, \.activityRaw, input.activity.rawValue)
            if !input.title.isEmpty { assign(record, \.title, input.title) }
        } else if record.title.isEmpty, !input.title.isEmpty {
            assign(record, \.title, input.title)
        }
        if TrainingLoad.originRank(input.origin) > TrainingLoad.originRank(record.origin) {
            assign(record, \.originRaw, input.origin.rawValue)
        }
        if record.sessionRef == nil, let ref = input.sessionRef { assign(record, \.sessionRef, ref) }
        if record.hkWorkoutUUID == nil, let uuid = input.hkWorkoutUUID { assign(record, \.hkWorkoutUUID, uuid.uuidString) }

        update(record, \.activeKcal, input.activeKcal, replace: replace)
        update(record, \.avgHR, averageHR, replace: replace)
        update(record, \.maxHR, maxHR, replace: replace)
        update(record, \.userEffort, TrainingLoad.validEffort(input.userEffort), replace: replace)
        // Apple owns its estimate, so a newer one always wins.
        update(record, \.estimatedEffort, TrainingLoad.validEffort(input.estimatedEffort), replace: true)

        let profile = heartRateProfile(asOf: record.endDate, dateOfBirth: dateOfBirth, sessionMax: record.maxHR)
        let hasZones = record.zoneSeconds.contains { $0 > 0 }
        if replace || !hasZones {
            if let zones = input.zoneSeconds, zones.contains(where: { $0 > 0 }) {
                assign(record, \.zoneSecondsCSV, WorkoutEffortRecord.zoneCSV(zones))
            } else if !input.heartRateSamples.isEmpty {
                let zones = TrainingLoad.zoneSeconds(samples: input.heartRateSamples,
                                                     start: record.startDate, end: record.endDate, profile: profile)
                if zones.contains(where: { $0 > 0 }) {
                    assign(record, \.zoneSecondsCSV, WorkoutEffortRecord.zoneCSV(zones))
                }
            }
        }
        recompute(record, profile: profile)
    }

    /// Fills the kept record's missing values from the superseded ones (in
    /// preference order).
    private func merge(_ losers: [WorkoutEffortRecord], into winner: WorkoutEffortRecord) {
        for loser in losers {
            if winner.sessionRef == nil, let value = loser.sessionRef { assign(winner, \.sessionRef, value) }
            if winner.hkWorkoutUUID == nil, let value = loser.hkWorkoutUUID { assign(winner, \.hkWorkoutUUID, value) }
            update(winner, \.activeKcal, loser.activeKcal, replace: false)
            update(winner, \.avgHR, loser.avgHR, replace: false)
            update(winner, \.maxHR, loser.maxHR, replace: false)
            update(winner, \.userEffort, loser.userEffort, replace: false)
            update(winner, \.estimatedEffort, loser.estimatedEffort, replace: false)
            if !winner.zoneSeconds.contains(where: { $0 > 0 }), loser.zoneSeconds.contains(where: { $0 > 0 }) {
                assign(winner, \.zoneSecondsCSV, loser.zoneSecondsCSV)
            }
            if winner.title.isEmpty, !loser.title.isEmpty { assign(winner, \.title, loser.title) }
        }
    }

    private func recompute(_ record: WorkoutEffortRecord, profile: TrainingLoad.HeartRateProfile) {
        let resolution = TrainingLoad.resolveEffort(userEffort: record.userEffort,
                                                    estimatedEffort: record.estimatedEffort,
                                                    averageHR: record.avgHR,
                                                    activity: record.activity,
                                                    profile: profile)
        assign(record, \.loadBasisRaw, resolution.basis.rawValue)
        assign(record, \.load, TrainingLoad.load(effort: resolution.effort, durationSeconds: record.durationSeconds))
    }

    /// Writes only real changes, so a refresh that finds nothing new leaves
    /// the context clean (no save, no CloudKit traffic).
    private func assign<Value: Equatable>(_ record: WorkoutEffortRecord,
                                          _ keyPath: ReferenceWritableKeyPath<WorkoutEffortRecord, Value>,
                                          _ value: Value) {
        if record[keyPath: keyPath] != value { record[keyPath: keyPath] = value }
    }

    /// Optional field update: nil never clears; `replace` false only fills nil.
    private func update(_ record: WorkoutEffortRecord,
                        _ keyPath: ReferenceWritableKeyPath<WorkoutEffortRecord, Double?>,
                        _ value: Double?,
                        replace: Bool) {
        guard let value, value.isFinite else { return }
        if replace || record[keyPath: keyPath] == nil { assign(record, keyPath, value) }
    }

    private func sessionLoad(_ record: WorkoutEffortRecord) -> TrainingLoad.SessionLoad {
        TrainingLoad.SessionLoad(start: record.startDate, load: record.load)
    }

    private func profileDateOfBirth() -> Date? {
        guard let dob = modelContext.fetchFirstOrNil(FetchDescriptor<UserProfile>())?.dob,
              dob != .distantPast else { return nil }
        return dob
    }

    /// Up to 7 most recent resting HR values on or before `date`, newest first.
    private func recentRestingHR(asOf date: Date) -> [Double] {
        let day = calendar.startOfDay(for: date)
        var descriptor = FetchDescriptor<DailyLog>(
            predicate: #Predicate { $0.supersededAt == nil && $0.date <= day && $0.restingHR != nil },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = TrainingLoad.restingHRSampleCount
        return modelContext.fetchOrEmpty(descriptor).compactMap(\.restingHR).map(Double.init)
    }
}
