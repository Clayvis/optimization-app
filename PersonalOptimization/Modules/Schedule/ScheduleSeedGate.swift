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
}
