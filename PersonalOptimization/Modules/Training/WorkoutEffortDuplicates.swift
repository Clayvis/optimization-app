import Foundation

/// The duplicate rule for effort records, kept apart from WorkoutEffortService
/// so the watch complications (which compile TrainingLoad and this file, but
/// not the service) count each workout once too.
extension WorkoutEffortRecord {

    /// The records as TrainingLoad dedupe candidates; `key` is the index.
    static func dedupeCandidates(_ records: [WorkoutEffortRecord]) -> [TrainingLoad.DedupeCandidate] {
        records.enumerated().map { index, record in
            TrainingLoad.DedupeCandidate(key: index,
                                         activity: record.activity,
                                         start: record.startDate,
                                         hkWorkoutUUID: record.hkWorkoutUUID,
                                         origin: record.origin,
                                         hasUserEffort: TrainingLoad.validEffort(record.userEffort) != nil,
                                         hasHeartRate: record.avgHR != nil,
                                         createdAt: record.createdAt,
                                         tieBreaker: record.id.uuidString)
        }
    }

    /// `records` (live rows) minus not-yet-reconciled duplicates: each
    /// workout keeps the record `WorkoutEffortService.reconcile` would keep.
    /// Order is preserved.
    static func collapsingDuplicates(_ records: [WorkoutEffortRecord]) -> [WorkoutEffortRecord] {
        guard records.count > 1 else { return records }
        let winners = Set(TrainingLoad.duplicateGroups(dedupeCandidates(records)).map(\.winner))
        return records.enumerated().filter { winners.contains($0.offset) }.map(\.element)
    }
}
