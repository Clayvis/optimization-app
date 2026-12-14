import Foundation
import SwiftData

/// Turns recorded workouts (WorkoutEffortRecord rows, SchemaV14) into the
/// hydration target's training adjustment (HydrationRules). Shared by the
/// phone, the watch and the watch complications, so every surface raises the
/// same day by the same ounces.
///
/// Only live records count, duplicates of one workout count once, and a
/// record counts for its day only when it was stored before that day ended
/// (HydrationRules.TrainingSession.recordedAt). Days without records keep
/// their weekday target, so streak and trend history do not move.
enum HydrationTrainingAdjustment {

    /// Hydration sessions for live `records`, duplicates collapsed.
    static func sessions(from records: [WorkoutEffortRecord]) -> [HydrationRules.TrainingSession] {
        WorkoutEffortRecord.collapsingDuplicates(records.filter(\.isLive)).map { record in
            HydrationRules.TrainingSession(start: record.startDate,
                                           minutes: record.minutes,
                                           effort: record.effortScore,
                                           recordedAt: record.createdAt)
        }
    }

    /// Live records starting in [start, end), oldest first.
    static func liveRecords(from start: Date, to end: Date, modelContext: ModelContext) -> [WorkoutEffortRecord] {
        modelContext.fetchOrEmpty(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate { $0.supersededAt == nil && $0.startDate >= start && $0.startDate < end },
            sortBy: [SortDescriptor(\.startDate)]
        ))
    }

    /// Ounces training adds to the day containing `date` (0 without records).
    static func adjustmentOz(for date: Date, modelContext: ModelContext, calendar: Calendar) -> Double {
        let day = calendar.startOfDay(for: date)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { return 0 }
        let records = liveRecords(from: day, to: nextDay, modelContext: modelContext)
        return adjustmentOz(for: date, records: records, calendar: calendar)
    }

    /// Same, from records a view already holds (for example a `@Query`).
    static func adjustmentOz(for date: Date, records: [WorkoutEffortRecord], calendar: Calendar) -> Double {
        let day = calendar.startOfDay(for: date)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { return 0 }
        let todays = records.filter { $0.startDate >= day && $0.startDate < nextDay }
        return HydrationRules.trainingAdjustmentOz(for: date, sessions: sessions(from: todays), calendar: calendar)
    }

    /// Adjustment per day from `start` (start of day on `calendar`) through
    /// the end of time, for history callers that walk many days. One fetch.
    static func dailyAdjustments(from start: Date, modelContext: ModelContext, calendar: Calendar) -> [Date: Double] {
        let records = liveRecords(from: calendar.startOfDay(for: start), to: .distantFuture, modelContext: modelContext)
        return HydrationRules.dailyTrainingAdjustments(sessions(from: records), calendar: calendar)
    }
}

extension ProtocolRules {
    /// The day's minimum hydration target with the day's recorded training
    /// (HydrationTrainingAdjustment). Identical to the weekday target when the
    /// day has no records.
    static func hydrationTargetMin(for date: Date, targets: HydrationTargetsOz?, calendar: Calendar,
                                   modelContext: ModelContext) -> Double {
        hydrationTargetMin(for: date, targets: targets, calendar: calendar,
                           trainingAdjustmentOz: HydrationTrainingAdjustment.adjustmentOz(
                               for: date, modelContext: modelContext, calendar: calendar))
    }
}
