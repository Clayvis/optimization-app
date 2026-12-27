import Foundation

/// The user's permission to send data to Anthropic for the optional AI
/// features (App Review Guideline 5.1.2(i): disclose sharing with third-party
/// AI and get explicit permission first; 5.1.3(i): health data only with
/// permission).
///
/// `ClaudeAPIClient` checks this before every request, so no AI call leaves
/// the device without it, whichever screen starts the call. Until the user
/// allows sharing on `AIConsentSheet`, every request fails with
/// `ClaudeAPIError.consentRequired` before a URLRequest is built.
///
/// Stored per device in UserDefaults, like `HabitReminderSettings`: the
/// client reads it from any thread without a ModelContext, the API key it
/// guards also lives outside SwiftData (Keychain), and keeping it out of the
/// synced store needs no schema change. Settings > Data and about > Reset clears it with
/// the app's other UserDefaults keys, so a reset asks again.
enum AIConsent {
    /// Version of the disclosure the user agreed to. Bump it when the consent
    /// text adds a new kind of data or a new recipient, so the user is asked
    /// again before the new data goes out.
    static let currentVersion = 1
    static let grantedVersionKey = "ai.consent.grantedVersion"
    static let grantedAtKey = "ai.consent.grantedAt"

    /// True when the user allowed the current version of the disclosure.
    static func isGranted(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.integer(forKey: grantedVersionKey) >= currentVersion
    }

    /// When the user last allowed sharing, if they have.
    static func grantedAt(_ defaults: UserDefaults = .standard) -> Date? {
        guard isGranted(defaults) else { return nil }
        return defaults.object(forKey: grantedAtKey) as? Date
    }

    /// Records the user's explicit permission. Call only from the Allow button
    /// on `AIConsentSheet`.
    static func grant(_ defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(currentVersion, forKey: grantedVersionKey)
        defaults.set(now, forKey: grantedAtKey)
    }

    /// Withdraws permission. The next AI request fails with
    /// `ClaudeAPIError.consentRequired`. Nothing already stored is deleted.
    static func withdraw(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: grantedVersionKey)
        defaults.removeObject(forKey: grantedAtKey)
    }
}
