import Foundation

/// When a device may seed the bundled default schedule.
///
/// The phone seeds only after the user finished onboarding with a full
/// profile (onboarding picks a new user's schedule; the quick profile skips
/// the bundled one). The watch must never seed on its own guess: it also
/// waits until CloudKit has imported at least once, so the schedule the phone
/// already has arrives before the watch decides the store is empty.
///
/// Foundation only, so the rule is testable without SwiftData.
enum ScheduleSeedGate {
    static func shouldSeed(storeIsDurable: Bool,
                           onboardingCompleted: Bool,
                           quickProfileCompleted: Bool,
                           requiresCloudImport: Bool,
                           cloudImportCompleted: Bool) -> Bool {
        guard storeIsDurable, onboardingCompleted, !quickProfileCompleted else { return false }
        return !requiresCloudImport || cloudImportCompleted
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
