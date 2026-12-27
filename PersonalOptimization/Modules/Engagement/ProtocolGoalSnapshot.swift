import Foundation
import SwiftData

/// Single source of truth for today's protocol goal on the glanceable surfaces
/// (watch complication + iOS widget). Mirrors DailySummaryService.todayProtocol's
/// scheduled-domain and travel/sick grace rules so every surface agrees with the
/// in-app master metric and the streak it displays. Both extension targets call
/// this instead of duplicating the logic, so they cannot drift.
struct ProtocolGoalSnapshot: Sendable, Equatable {
    let streak: Int
    let completedDomains: Int
    let totalDomains: Int
    /// Short names of today's tracks still open, in display order, so the
    /// Dynamic Island can say what is left instead of only how many.
    var openTracks: [String] = []
    /// Short names of today's scheduled tracks (done or not), in display order.
    var scheduledTracks: [String] = []

    var progress: Double {
        totalDomains > 0 ? Double(completedDomains) / Double(totalDomains) : 0
    }

    @MainActor
    static func make(modelContext: ModelContext, asOf: Date = Date()) -> ProtocolGoalSnapshot {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let day = cal.startOfDay(for: asOf)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: day) ?? day
        let weekday = ProtocolRules.isoWeekday(for: asOf, calendar: cal)

        let key = StreakDomain.protocolAdherence.rawValue
        let streak = modelContext.fetchOrEmpty(
            FetchDescriptor<StreakCounter>(predicate: #Predicate { $0.domain == key })
        ).first?.currentStreak ?? 0

        let log = modelContext.fetchOrEmpty(
            FetchDescriptor<DailyLog>(predicate: #Predicate { $0.date == day && $0.supersededAt == nil })
        ).first

        let profile = modelContext.fetchOrEmpty(FetchDescriptor<UserProfile>()).first
        let graceCovered = (profile?.travelModeActiveUntil ?? .distantPast) >= asOf
            || (profile?.sickDayActiveUntil ?? .distantPast) >= asOf

        let blocks = modelContext.fetchOrEmpty(
            FetchDescriptor<ScheduleBlock>(predicate: #Predicate { $0.dayOfWeek == weekday && $0.isOverride == false })
        )
        let workoutScheduled = blocks.contains { $0.type == .training && $0.module != nil }
        let workoutDone = (modelContext.fetchOrEmpty(
            FetchDescriptor<WorkoutEvent>(predicate: #Predicate { $0.date >= day && $0.date < tomorrow && $0.completed })
        ).isEmpty == false) || graceCovered

        let fastingDone = (log?.fastEnd != nil) || graceCovered
        let hydrationDone = ((log?.waterOz ?? 0) >= hydrationTarget(for: asOf, calendar: cal,
                                                                    modelContext: modelContext)) || graceCovered
        let learningDone = ProtocolRules.learningDone(log: log) || graceCovered

        var completed = 0
        var total = 0
        var open: [String] = []
        var scheduledNames: [String] = []
        let fastingScheduled = FastingPlan.read(from: profile).enabled
        let tracks = [("Train", workoutScheduled, workoutDone), ("Fast", fastingScheduled, fastingDone),
                      ("Water", true, hydrationDone), ("Learn", true, learningDone)]
        for (name, scheduled, done) in tracks where scheduled {
            total += 1
            scheduledNames.append(name)
            if done { completed += 1 } else { open.append(name) }
        }
        return ProtocolGoalSnapshot(streak: streak, completedDomains: completed, totalDomains: total,
                                    openTracks: open, scheduledTracks: scheduledNames)
    }

    // @MainActor because loadCached() caches in a main-actor static; the only
    // caller (make) is already @MainActor.
    @MainActor
    private static func hydrationTarget(for date: Date, calendar: Calendar, modelContext: ModelContext) -> Double {
        // try? justified - bundled resource; on failure ProtocolRules falls
        // back to the 64oz floor so the surface renders rather than breaking.
        let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz
            .followingSchedule(modelContext: modelContext)
        // Raised by the day's recorded training, like every other surface.
        return ProtocolRules.hydrationTargetMin(for: date, targets: targets, calendar: calendar,
                                                modelContext: modelContext)
    }
}
