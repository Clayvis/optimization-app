import Foundation
import SwiftData

/// Builds what the phone sends the Watch. Read-only against the store.
@MainActor
enum SnapshotBuilder {
    /// Days of daily logs, workout events, effort records, completions and
    /// prescriptions in a snapshot: today and the 7 before it, for the
    /// Watch's week views.
    static let snapshotDays = 8
    /// Days of hydration entries: today and yesterday, for the Watch's
    /// undo and recent-drinks list.
    static let hydrationDays = 2
    /// Days of sessions and effort records in the history file.
    static let historyDays = 120

    static func snapshot(ledger: SyncLedger,
                         context: ModelContext,
                         calendar: Calendar,
                         now: Date = Date()) throws -> PhoneSnapshot {
        let today = calendar.startOfDay(for: now)
        let dayStart = calendar.date(byAdding: .day, value: -(snapshotDays - 1), to: today) ?? today
        let hydrationStart = calendar.date(byAdding: .day, value: -(hydrationDays - 1), to: today) ?? today

        let profile = try context.fetch(FetchDescriptor<UserProfile>()).first.map { UserProfileDTO($0) }
        let blocks = try context.fetch(FetchDescriptor<ScheduleBlock>()).map { ScheduleBlockDTO($0) }
        let templates = try context.fetch(FetchDescriptor<CustomActivityTemplate>()).map { CustomActivityTemplateDTO($0) }
        let streaks = try context.fetch(FetchDescriptor<StreakCounter>()).map { StreakCounterDTO($0) }
        let learning = try context.fetch(FetchDescriptor<LearningStreak>()).map { LearningStreakDTO($0) }
        let prescriptions = try context.fetch(FetchDescriptor<PrescribedWorkout>(
            predicate: #Predicate<PrescribedWorkout> { $0.forDate >= dayStart }
        )).map { PrescribedWorkoutDTO($0) }
        let logs = try context.fetch(FetchDescriptor<DailyLog>(
            predicate: #Predicate<DailyLog> { $0.date >= dayStart && $0.supersededAt == nil }
        )).map { DailyLogDTO($0) }
        let drinks = try context.fetch(FetchDescriptor<HydrationEntry>(
            predicate: #Predicate<HydrationEntry> { $0.date >= hydrationStart }
        )).map { HydrationEntryDTO($0) }
        let events = try context.fetch(FetchDescriptor<WorkoutEvent>(
            predicate: #Predicate<WorkoutEvent> { $0.date >= dayStart }
        )).map { WorkoutEventDTO($0) }
        let efforts = try context.fetch(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate<WorkoutEffortRecord> { $0.startDate >= dayStart }
        )).map { WorkoutEffortRecordDTO($0) }
        let completions = try context.fetch(FetchDescriptor<CompletionHistory>(
            predicate: #Predicate<CompletionHistory> { $0.timestamp >= dayStart }
        )).map { CompletionHistoryDTO($0) }

        return PhoneSnapshot(
            epoch: ledger.epoch,
            generation: ledger.generation + 1,
            generatedAt: now,
            ackedWatchSeq: ledger.appliedSeq,
            dayWindowStart: dayStart,
            hydrationWindowStart: hydrationStart,
            profile: profile,
            scheduleBlocks: blocks,
            customTemplates: templates,
            streakCounters: streaks,
            learningStreaks: learning,
            prescribedWorkouts: prescriptions,
            dailyLogs: logs,
            hydrationEntries: drinks,
            workoutEvents: events,
            effortRecords: efforts,
            completions: completions,
            grandLineSkin: GrandLineSkin.isActive
        )
    }

    static func history(ledger: SyncLedger,
                        context: ModelContext,
                        calendar: Calendar,
                        now: Date = Date()) throws -> PhoneHistory {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -(historyDays - 1), to: today) ?? today
        let effortEnd = calendar.date(byAdding: .day, value: -(snapshotDays - 1), to: today) ?? today

        let lifts = try context.fetch(FetchDescriptor<LiftSession>(
            predicate: #Predicate<LiftSession> { $0.date >= start }
        )).map { LiftSessionDTO($0) }
        let swims = try context.fetch(FetchDescriptor<SwimSession>(
            predicate: #Predicate<SwimSession> { $0.date >= start }
        )).map { SwimSessionDTO($0) }
        let games = try context.fetch(FetchDescriptor<BasketballSession>(
            predicate: #Predicate<BasketballSession> { $0.startTime >= start }
        )).map { BasketballSessionDTO($0) }
        let custom = try context.fetch(FetchDescriptor<CustomActivitySession>(
            predicate: #Predicate<CustomActivitySession> { $0.date >= start }
        )).map { CustomActivitySessionDTO($0) }
        let efforts = try context.fetch(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate<WorkoutEffortRecord> { $0.startDate >= start && $0.startDate < effortEnd }
        )).map { WorkoutEffortRecordDTO($0) }

        return PhoneHistory(
            epoch: ledger.epoch,
            generatedAt: now,
            windowStart: start,
            effortWindowEnd: effortEnd,
            liftSessions: lifts,
            swimSessions: swims,
            basketballSessions: games,
            customSessions: custom,
            effortRecords: efforts
        )
    }
}
