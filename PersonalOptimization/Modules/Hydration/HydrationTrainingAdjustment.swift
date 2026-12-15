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

/// The hydration day types from the user's own weekly schedule, not the
/// weekday table bundled with the app. A weekday whose schedule has a
/// basketball block is a basketball day, a swim block a swim day, any other
/// training block a lift day, and no training block a rest day. The ranges
/// (ounces) still come from the bundled table; only the weekdays change.
extension HydrationTargetsOz {

    /// The day type for one weekday's training modules (empty: rest).
    static func dayType(forTrainingModules modules: [String]) -> DayType {
        let names = modules.map { $0.lowercased() }
        if names.contains(where: { $0.contains("basketball") }) { return .basketball }
        if names.contains(where: { $0.contains("swim") }) { return .swim }
        return names.isEmpty ? .rest : .lift
    }

    /// These ranges with their weekdays set from `blocks` (weekly blocks only;
    /// one-day overrides do not move the weekly target).
    func followingSchedule(blocks: [ScheduleBlock]) -> HydrationTargetsOz {
        var weekdays: [DayType: [Int]] = [:]
        for weekday in 1...7 {
            let modules = blocks
                .filter { $0.dayOfWeek == weekday && !$0.isOverride && $0.type == .training }
                .map { $0.module ?? "training" }
            weekdays[Self.dayType(forTrainingModules: modules), default: []].append(weekday)
        }
        func target(_ range: HydrationTarget, _ type: DayType) -> HydrationTarget {
            HydrationTarget(min: range.min, max: range.max, appliesTo: weekdays[type] ?? [])
        }
        return HydrationTargetsOz(rest: target(rest, .rest), lift: target(lift, .lift),
                                  basketball: target(basketball, .basketball), swim: target(swim, .swim))
    }

    /// These ranges with their weekdays set from the user's stored schedule.
    func followingSchedule(modelContext: ModelContext) -> HydrationTargetsOz {
        followingSchedule(blocks: modelContext.fetchOrEmpty(FetchDescriptor<ScheduleBlock>(
            predicate: #Predicate { $0.isOverride == false })))
    }
}
