import Foundation
import SwiftData

/// Reads `GrandLineInputs` from the store. Read only.
enum GrandLineSnapshot {
    @MainActor
    static func inputs(modelContext: ModelContext, calendar suppliedCalendar: Calendar? = nil) -> GrandLineInputs {
        let calendar = suppliedCalendar ?? UserCalendar.current(modelContext: modelContext)
        let logs = modelContext.fetchOrEmpty(
            FetchDescriptor<DailyLog>(predicate: #Predicate { $0.supersededAt == nil })
        )
        let workouts = modelContext.fetchOrEmpty(
            FetchDescriptor<WorkoutEvent>(predicate: #Predicate { $0.completed })
        )
        let protocolKey = StreakDomain.protocolAdherence.rawValue
        let streak = modelContext.fetchOrEmpty(
            FetchDescriptor<StreakCounter>(predicate: #Predicate { $0.domain == protocolKey })
        ).first
        let achievements = modelContext.fetchOrEmpty(FetchDescriptor<Achievement>())

        var activeDays = Set<Date>()
        var learning = 0
        var fasts = 0
        for log in logs {
            let minutes = ProtocolRules.learningMinutes(log: log)
            learning += minutes
            if log.fastEnd != nil { fasts += 1 }
            if log.waterOz > 0 || log.fastEnd != nil || minutes > 0 {
                activeDays.insert(calendar.startOfDay(for: log.date))
            }
        }
        for workout in workouts {
            activeDays.insert(calendar.startOfDay(for: workout.date))
        }

        return GrandLineInputs(
            daysAtSea: activeDays.count,
            currentStreak: streak?.currentStreak ?? 0,
            longestStreak: max(streak?.longestStreak ?? 0, streak?.currentStreak ?? 0),
            workoutsCompleted: workouts.count,
            learningMinutes: learning,
            fastsCompleted: fasts,
            achievementsEarned: AchievementRegistry.earnedCount(achievements)
        )
    }
}
