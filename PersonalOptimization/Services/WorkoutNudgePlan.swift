import Foundation

/// Decides when to tell the user that a workout seems to be under way, or that
/// a workout from Health just landed. Pure: `WorkoutNudgeService` reads Health
/// and the app's own state, this decides. Apps can't hook into Apple's own
/// "It looks like you're working out" prompt, so this works from the exercise
/// minutes the Watch writes to Health, which can reach the phone a few minutes
/// late.
enum WorkoutNudgePlan {
    struct Nudge: Equatable, Sendable {
        let identifier: String
        let title: String
        let body: String
        let route: String
        /// The Health workout a "workout saved" alert is about.
        var workoutID: UUID?
    }

    static let identifierPrefix = "nudge.workout."
    static let category = "nudge.workout"
    /// The window checked for exercise minutes, and the minutes it must hold.
    static let recentWindowMinutes: Double = 20
    static let minimumRecentExerciseMinutes: Double = 10
    /// The last few minutes must still show exercise, so a walk that already
    /// ended doesn't count as a workout under way.
    static let latestWindowMinutes: Double = 8
    static let minimumLatestExerciseMinutes: Double = 3
    /// At most one "working out?" alert in this many hours.
    static let quietHours: Double = 3
    /// A Health workout that ended longer ago than this gets no alert when it lands.
    static let landedMaxAgeMinutes: Double = 120
    /// The most "workout saved" alerts at once.
    static let landedMaxCount = 3

    struct InProgressInputs: Sendable {
        var now: Date
        var enabled: Bool
        var recentExerciseMinutes: Double
        var latestExerciseMinutes: Double
        /// A workout is already open in this app (phone session or the app's watch workout).
        var workoutOpenInApp: Bool
        /// A Health workout ended inside the recent window, so the minutes belong to it.
        var healthWorkoutEndedInWindow: Bool
        var lastInProgressNudge: Date?
    }

    struct LandedWorkout: Sendable {
        let id: UUID
        let title: String
        let start: Date
        let end: Date
        /// Recorded by this app (phone or its watch app), so it's already here.
        let fromThisApp: Bool
    }

    static func inProgress(_ inputs: InProgressInputs) -> Nudge? {
        guard inputs.enabled, !inputs.workoutOpenInApp, !inputs.healthWorkoutEndedInWindow else { return nil }
        guard inputs.recentExerciseMinutes >= minimumRecentExerciseMinutes,
              inputs.latestExerciseMinutes >= minimumLatestExerciseMinutes else { return nil }
        if let last = inputs.lastInProgressNudge {
            let since = inputs.now.timeIntervalSince(last)
            if since >= 0 && since < quietHours * 3600 { return nil }
        }
        let minutes = Int(inputs.recentExerciseMinutes.rounded())
        let window = Int(recentWindowMinutes)
        return Nudge(
            identifier: "\(identifierPrefix)live.\(Int(inputs.now.timeIntervalSince1970))",
            title: String(localized: "Working out?"),
            body: String(localized: "Your Watch shows \(minutes) exercise minutes in the last \(window). Tap to track it here."),
            route: "train"
        )
    }

    /// Newest first. Skips workouts this app recorded, ones already announced
    /// and ones that ended too long ago.
    static func landed(_ workouts: [LandedWorkout], now: Date, enabled: Bool, announced: Set<UUID>) -> [Nudge] {
        guard enabled else { return [] }
        let fresh = workouts.filter { workout in
            let age = now.timeIntervalSince(workout.end)
            return !workout.fromThisApp
                && !announced.contains(workout.id)
                && workout.end > workout.start
                && age >= 0 && age <= landedMaxAgeMinutes * 60
        }
        return fresh.sorted { $0.end > $1.end }.prefix(landedMaxCount).map { workout in
            let minutes = max(1, Int((workout.end.timeIntervalSince(workout.start) / 60).rounded()))
            return Nudge(
                identifier: "\(identifierPrefix)done.\(workout.id.uuidString)",
                title: String(localized: "Workout saved: \(workout.title)"),
                body: String(localized: "\(minutes) min from Health. Tap to review it or add sets."),
                route: "train",
                workoutID: workout.id
            )
        }
    }
}
