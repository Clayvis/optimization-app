import Foundation

/// The reminder switches in Settings. Stored per device in UserDefaults, not
/// in SwiftData: notifications are delivered per device, and keeping them out
/// of the synced store needs no schema change. All three start off.
enum HabitReminderSettings {
    static let fastStartKey = "reminders.fastStart.enabled"
    static let fastEndKey = "reminders.fastEnd.enabled"
    static let workoutReviewKey = "reminders.workoutReview.enabled"
    static let workoutReviewMinutesKey = "reminders.workoutReview.minutesAfterWake"
    static let defaultWorkoutReviewMinutes = 30

    static func current(_ defaults: UserDefaults = .standard) -> HabitReminderPlan.Settings {
        let minutes = defaults.object(forKey: workoutReviewMinutesKey) as? Int ?? defaultWorkoutReviewMinutes
        return HabitReminderPlan.Settings(
            fastStart: defaults.bool(forKey: fastStartKey),
            fastEnd: defaults.bool(forKey: fastEndKey),
            workoutReview: defaults.bool(forKey: workoutReviewKey),
            workoutReviewMinutesAfterWake: minutes
        )
    }
}
