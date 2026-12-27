import SwiftUI
import SwiftData

/// Settings > Data and about > About. Surfaces enough context for either user (Clay, wife) to
/// self-diagnose during the 30-day TestFlight test: app version + build,
/// schema version, days since first launch, total session count across all
/// activity types, and the privacy policy (hosted link when
/// `AppLinks.privacyPolicy` is set, bundled copy otherwise). No third-party
/// SDKs.
@MainActor
struct AboutView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @State private var skin = GrandLineSkin.shared
    @State private var skinNotice: String?

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    private var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }

    private var schemaVersion: String {
        let v = AppSchema.current.versionIdentifier
        return "\(v.major).\(v.minor).\(v.patch)"
    }

    private var daysSinceFirstLaunch: Int {
        // FirstLaunchTracker writes the install timestamp to UserDefaults the
        // very first time the app launches. We read it here for an accurate
        // "days since" reading even before the user logs anything.
        let firstLaunch = FirstLaunchTracker.shared.firstLaunchAt
        let interval = Date().timeIntervalSince(firstLaunch)
        return max(0, Int(interval / 86_400))
    }

    private var totalSessions: Int {
        // MARK: try? justified - best-effort; nil/empty result is acceptable at this call site.
        let lifts = (try? modelContext.fetch(FetchDescriptor<LiftSession>()))?.count ?? 0
        // MARK: try? justified - best-effort; nil/empty result is acceptable at this call site.
        let bball = (try? modelContext.fetch(FetchDescriptor<BasketballSession>()))?.count ?? 0
        // MARK: try? justified - best-effort; nil/empty result is acceptable at this call site.
        let swim = (try? modelContext.fetch(FetchDescriptor<SwimSession>()))?.count ?? 0
        // MARK: try? justified - best-effort; nil/empty result is acceptable at this call site.
        let custom = (try? modelContext.fetch(FetchDescriptor<CustomActivitySession>()))?.count ?? 0
        return lifts + bball + swim + custom
    }

    var body: some View {
        Form {
            Section("App") {
                LabeledContent("Version", value: "\(appVersion) (\(appBuild))")
                    // The owner's unlock for the One Piece skin switch. Nothing
                    // on screen points to it, so other installs never see it.
                    .onLongPressGesture(minimumDuration: 2) { toggleSkinUnlock() }
                    .accessibilityIdentifier("about.version")
                LabeledContent("Schema", value: schemaVersion)
            }
            Section("Usage") {
                LabeledContent("Days since first launch", value: "\(daysSinceFirstLaunch)")
                LabeledContent("Total sessions logged", value: "\(totalSessions)")
            }
            Section {
                if let url = AppLinks.privacyPolicyURL {
                    Link(destination: url) {
                        Label("Privacy policy", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("about.privacyPolicy")
                } else {
                    NavigationLink {
                        PrivacyPolicyView()
                    } label: {
                        Label("Privacy policy", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("about.privacyPolicy")
                }
            } footer: {
                // The AI coach (after consent) and barcode lookups are the
                // only things that leave the iPhone and the watch.
                Text("Data stays on your iPhone and Apple Watch, which sync directly with each other. Nothing leaves them unless you allow the AI coach to send data to Anthropic, or scan a barcode (only the number is looked up).")
            }
        }
        .navigationTitle("About")
        .alert(skinNotice ?? "", isPresented: Binding(get: { skinNotice != nil },
                                                      set: { if !$0 { skinNotice = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func toggleSkinUnlock() {
        let unlock = !skin.isUnlocked
        skin.setUnlocked(unlock)
        skinNotice = unlock
            ? String(localized: "One Piece skin unlocked on this iPhone. The switch is in Settings > Look.")
            : String(localized: "One Piece skin hidden on this iPhone.")
        if !unlock { PhoneSyncCoordinator.shared?.pushNow() }
    }
}
