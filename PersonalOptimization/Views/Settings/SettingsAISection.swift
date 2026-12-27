import SwiftUI

extension SettingsView {

    @ViewBuilder
    func aiSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        Section("AI") {
            // Consent first: without it no AI request leaves the device,
            // whatever the key, model or daily use below say.
            AIConsentSettingsRow()
            AIModelPicker(modelID: $profile.anthropicModel)
            // The Coach, workout, schedule, quote and lab calls all count
            // against this (TokenBudgetService); Off stops them.
            AIBudgetPicker(tokens: $profile.dailyTokenBudget, modelID: profile.anthropicModel)
            Toggle("Sync API key across my Apple devices", isOn: $profile.apiKeyICloudSync)
                .onChange(of: profile.apiKeyICloudSync) { _, newValue in
                    // Re-write the key with the requested posture so the
                    // stored item matches the user's preference immediately.
                    // MARK: try? justified - best-effort; nil/empty result is acceptable at this call site.
                    if let existing = try? KeychainService.shared.getApiKey(), !existing.isEmpty {
                        try? KeychainService.shared.setApiKey(existing, iCloudSync: newValue)  // MARK: try? justified - best-effort; failure logged inside the called function.
                    }
                }
            Text(profile.apiKeyICloudSync
                ? "Convenient: survives reinstall and reaches every Apple device on your iCloud account."
                : "Stored on this device only. Stronger security posture.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Text("API key")
                Spacer()
                Text(apiKeyStatusText)
                    .font(.caption)
                    .foregroundStyle(apiKeyStatus == .set ? .green : .secondary)
            }
            Button {
                showingKeyEntry = true
            } label: {
                Label(apiKeyStatus == .set ? "Update API key" : "Set API key", systemImage: "key.fill")
            }
            if apiKeyStatus == .set {
                Button(role: .destructive) {
                    try? KeychainService.shared.deleteApiKey()  // MARK: try? justified - best-effort; failure logged inside the called function.
                    refreshAPIKeyStatus()
                } label: {
                    Label("Remove API key", systemImage: "trash")
                }
            }
            #if DEBUG
            // Developer screen: debug builds only, so TestFlight and App Store builds leave it out.
            NavigationLink {
                DiagnosticsView()
            } label: {
                Label("Diagnostics", systemImage: "stethoscope")
            }
            #endif
        }
    }

    private var apiKeyStatusText: String {
        switch apiKeyStatus {
        case .unknown: return "Checking…"
        case .set: return "Set"
        case .missing: return "Not set"
        }
    }

    func refreshAPIKeyStatus() {
        do {
            let key = try KeychainService.shared.getApiKey()
            apiKeyStatus = key.isEmpty ? .missing : .set
        } catch {
            apiKeyStatus = .missing
        }
    }
}
