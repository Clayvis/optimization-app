import SwiftUI

/// The one-time permission sheet shown before any data goes to Anthropic
/// (App Review Guideline 5.1.2(i)). Names the recipient, lists the kinds of
/// data each AI feature sends, and records consent only on the Allow button.
/// Shown from Settings > Coach and AI and from each AI feature the first time it runs.
struct AIConsentSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// Runs after the user taps Allow, once consent is recorded.
    var onAllow: () -> Void = {}

    static let sentItems: [String] = [
        "Health readings: sleep, resting heart rate, HRV, heart rate recovery, respiratory rate, steps, "
            + "exercise, mindful and daylight minutes, body fat percentage.",
        "Your training, fasting, hydration, calorie and caffeine logs, and your streaks.",
        "Your goals, injuries and restrictions, equipment, schedule preferences, and anything you type "
            + "into the coach or the schedule builder.",
        "Lab results, only when you tap Interpret: marker values, trends, units, ranges and flags, your PhenoAge "
            + "estimate, sex and age."
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("The AI features are optional: the coach insight, weekly program, workout plans, schedule builder, lab read and AI quotes. To work, they send data from this app to Anthropic, the company that makes Claude, using your own API key.")
                        .font(.subheadline)
                }
                Section("What is sent") {
                    ForEach(Self.sentItems, id: \.self) { item in
                        Text(item).font(.subheadline)
                    }
                }
                Section("What is not sent") {
                    Text("Your name, email, Apple ID, location, photos and lab PDFs.")
                        .font(.subheadline)
                }
                Section("How it is used") {
                    Text("Each request goes over an encrypted connection straight to Anthropic, which uses it to write the reply and handles it under its own API terms and privacy policy. This app has no server of its own.")
                        .font(.subheadline)
                    Text("AI replies are general wellness information, not medical advice. Check with your doctor before making medical decisions.")
                        .font(.subheadline)
                    Text("Nothing is sent until you tap Allow. You can turn this off any time in Settings > Coach and AI.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Button {
                        AIConsent.grant()
                        onAllow()
                        dismiss()
                    } label: {
                        Text("Allow sharing with Anthropic")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("aiConsent.allow")
                    Button("Not now", role: .cancel) {
                        dismiss()
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("aiConsent.notNow")
                }
            }
            .navigationTitle("Share data with Anthropic?")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Settings > Coach and AI switch for the consent above. Turning it on shows the
/// consent sheet (consent is never granted by the switch alone); turning it
/// off withdraws consent at once, so the next AI request is blocked.
struct AIConsentSettingsRow: View {
    @AppStorage(AIConsent.grantedVersionKey) private var grantedVersion = 0
    @State private var showingConsent = false

    private var granted: Bool { grantedVersion >= AIConsent.currentVersion }

    var body: some View {
        Toggle("Share data with Anthropic", isOn: Binding(
            get: { granted },
            set: { on in
                if on {
                    showingConsent = true
                } else {
                    AIConsent.withdraw()
                }
            }
        ))
        .accessibilityIdentifier("settings.aiConsent")
        .sheet(isPresented: $showingConsent) {
            AIConsentSheet()
        }
        Text(granted
            ? "On. The AI features send the data listed under What is sent to Anthropic. Turn off to stop every AI request."
            : "Off. Nothing is sent to Anthropic, and the AI features stay off until you allow sharing.")
            .font(.caption)
            .foregroundStyle(.secondary)
        Button {
            showingConsent = true
        } label: {
            Label("What is sent", systemImage: "list.bullet.rectangle")
        }
    }
}

#Preview("Consent sheet") {
    AIConsentSheet()
}

#Preview("Settings row") {
    Form {
        Section("AI") { AIConsentSettingsRow() }
    }
}
