import Foundation
import SwiftData

/// Reads `GrandLineInputs` from the store. Read only.
enum GrandLineSnapshot {
    @MainActor
    static func inputs(modelContext: ModelContext, calendar suppliedCalendar: Calendar? = nil, asOf date: Date = Date()) -> GrandLineInputs {
        let calendar = suppliedCalendar ?? UserCalendar.current(modelContext: modelContext)
        let logs = modelContext.fetchOrEmpty(
            FetchDescriptor<DailyLog>(predicate: #Predicate { $0.supersededAt == nil })
        )
        let workouts = modelContext.fetchOrEmpty(
            FetchDescriptor<WorkoutEvent>(predicate: #Predicate { $0.completed })
        )
        let counters = modelContext.fetchOrEmpty(FetchDescriptor<StreakCounter>())
        let achievements = modelContext.fetchOrEmpty(FetchDescriptor<Achievement>())
        var inputs = activity(logs: logs, workouts: workouts, counters: counters, calendar: calendar, asOf: date)
        inputs.achievementsEarned = AchievementRegistry.earnedCount(achievements)
        return inputs
    }

    /// Shared with the achievement board so each arrival agrees with the map.
    static func activity(logs: [DailyLog], workouts: [WorkoutEvent], counters: [StreakCounter],
                         calendar: Calendar, asOf date: Date) -> GrandLineInputs {
        let streak = counters.first { $0.domain == StreakDomain.protocolAdherence.rawValue }
        var activeDays = Set<Date>()
        var learning = 0
        var fasts = 0
        for log in logs where log.supersededAt == nil && log.date <= date {
            let minutes = ProtocolRules.learningMinutes(log: log)
            learning += minutes
            let closed = log.fastEnd.map { $0 <= date } == true
            if closed { fasts += 1 }
            if log.waterOz > 0 || closed || minutes > 0 {
                activeDays.insert(calendar.startOfDay(for: log.date))
            }
        }
        var completed = 0
        for workout in workouts where workout.completed && workout.date <= date
            && DailyWorkoutProgress.earnsWorkoutCredit(source: workout.source) {
            completed += 1
            activeDays.insert(calendar.startOfDay(for: workout.date))
        }

        return GrandLineInputs(
            daysAtSea: activeDays.count,
            currentStreak: streak?.currentStreak ?? 0,
            longestStreak: max(streak?.longestStreak ?? 0, streak?.currentStreak ?? 0),
            workoutsCompleted: completed,
            learningMinutes: learning,
            fastsCompleted: fasts
        )
    }
}
