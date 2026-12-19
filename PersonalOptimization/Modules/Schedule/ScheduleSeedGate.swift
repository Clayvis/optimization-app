import Foundation

/// When the iPhone may seed the bundled default schedule.
///
/// The phone seeds only after the user finished onboarding with a full
/// profile (onboarding picks a new user's schedule; the quick profile skips
/// the bundled one). The watch never seeds: the phone's sync snapshot
/// brings the schedule and replaces whatever the watch had.
///
/// Foundation only, so the rule is testable without SwiftData.
enum ScheduleSeedGate {
    static func shouldSeed(storeIsDurable: Bool,
                           onboardingCompleted: Bool,
                           quickProfileCompleted: Bool) -> Bool {
        storeIsDurable && onboardingCompleted && !quickProfileCompleted
    }

    /// Whether "Reset to default" may restore the bundled personal week
    /// (`default_schedule.json`). Only an install that could have been seeded
    /// with it (onboarding finished before quick setup existed) gets it back;
    /// everyone else resets to the generic Balanced template on their own
    /// anchors, so nobody inherits another person's week.
    static func resetsToBundledWeek(onboardingCompleted: Bool, quickProfileCompleted: Bool) -> Bool {
        onboardingCompleted && !quickProfileCompleted
    }
}
