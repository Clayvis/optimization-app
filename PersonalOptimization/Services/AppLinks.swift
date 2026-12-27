import Foundation

/// Public links and contact addresses, kept in one place so they change once
/// for the App Store listing, Settings > Data and about > About and the feedback email.
enum AppLinks {
    /// Hosted privacy policy, the same URL entered in App Store Connect.
    /// Empty until the policy is hosted: About then shows the copy bundled
    /// with the app (docs/PRIVACY_POLICY.md) instead of a web link.
    static let privacyPolicy = ""

    /// Where Settings > Data and about > Send feedback mails to. Still the owner's personal
    /// address; change it here before release if support moves elsewhere.
    static let supportEmail = "clayvis27@gmail.com"

    /// The hosted policy URL, or nil when none is set (or it is malformed).
    static var privacyPolicyURL: URL? {
        url(from: privacyPolicy)
    }

    /// Accepts only an absolute https URL, so a typo falls back to the
    /// bundled copy rather than opening something unexpected.
    static func url(from string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed),
              url.scheme?.lowercased() == "https", url.host?.isEmpty == false else { return nil }
        return url
    }
}
