import SwiftUI
import SwiftData

/// Settings screen: a short list of groups, each opening a screen of its
/// own. The sections live in extensions under Views/Settings/, one file per
/// kind of section; this file keeps the stored state, the screen chrome and
/// which sections each group shows.
struct SettingsView: View {
    @Environment(\.modelContext) var modelContext
    @Query private var profiles: [UserProfile]
    @State var travelDays: Int = 7
    @State var graceFeedback: String?
    @State var showingKeyEntry = false
    @State var apiKeyStatus: APIKeyStatus = .unknown
    // M4.2: Data section state
    @State var lastSyncDate: Date?
    @State var hkSyncBusy: Bool = false
    @State var hkSyncFeedback: String?
    @State var exportData: Data?
    @State var exportFeedback: String?
    @State var showingResetSheet = false
    /// Setup's steps, reopened over the current profile.
    @State var showingSetupAgain = false
    @State var showingRestoreSheet = false
    @State var showingFastingPlan = false
    @State var bodySyncFeedback: String?
    /// A save of the weight to Apple Health is running; a second tap waits.
    @State var savingWeight = false
    /// The last Health refresh failed, so its note is not shown as success.
    @State var hkSyncFailed = false
    @State var exportBusy = false
    /// Text fields in the form, so the keyboard's Done button can close any
    /// of them. The weight field and the water goal sit in their own views
    /// and take a Bool each.
    @FocusState var focusedField: SettingsField?
    @FocusState var weightFocused: Bool
    @FocusState var waterGoalFocused: Bool
    @State var notificationFeedback: String?
    @State var requestingNotifications = false
    @State var reminderFeedback: String?
    @AppStorage(HabitReminderSettings.fastStartKey) var fastStartReminder = false
    @AppStorage(HabitReminderSettings.fastEndKey) var fastEndReminder = false
    @AppStorage(HabitReminderSettings.workoutReviewKey) var workoutReviewReminder = false
    @AppStorage(HabitReminderSettings.workoutDetectionKey) var workoutDetection = false
    @AppStorage(HabitReminderSettings.waterCheckKey) var waterCheckReminder = false
    @AppStorage(HabitReminderSettings.practiceKey) var practiceReminder = false
    @AppStorage(HabitReminderSettings.workoutReviewMinutesKey)
    var workoutReviewMinutes = HabitReminderSettings.defaultWorkoutReviewMinutes
    /// Minutes for a session as this iPhone last stored them, for a profile
    /// from before the choice was kept on the profile. Today's workout card
    /// reads the same key.
    @AppStorage(WorkoutPlanningContext.timeBudgetKey) var localSessionMinutes = 10
    @AppStorage(AppFeedbackSettings.soundsKey) var soundsEnabled = true
    @AppStorage(AppFeedbackSettings.hapticsKey) var hapticsEnabled = true
    var embedded: Bool = false

    enum APIKeyStatus {
        case unknown, set, missing
    }

    enum SettingsField: Hashable {
        case name, quickPicks, primaryGoal, secondaryGoals, restrictions, customStyle
    }

    /// The groups Settings opens on, in the order shown.
    enum SettingsGroup: String, CaseIterable, Identifiable {
        case you, plan, reminders, coach, look, data

        var id: String { rawValue }

        /// The row's identifier for UI tests: "settings.group.you" and so on.
        var identifier: String { "settings.group.\(rawValue)" }

        var title: String {
            switch self {
            case .you: return String(localized: "You")
            case .plan: return String(localized: "Daily plan")
            case .reminders: return String(localized: "Reminders and Lock Screen")
            case .coach: return String(localized: "Coach and AI")
            case .look: return String(localized: "Look")
            case .data: return String(localized: "Data and about")
            }
        }

        var subtitle: String {
            switch self {
            case .you: return String(localized: "Name, units, body, goals, equipment")
            case .plan: return String(localized: "Fasting, water, training, schedule, sick and travel days")
            case .reminders: return String(localized: "The alerts you choose and the live status")
            case .coach: return String(localized: "Coaching style, AI sharing, model and key")
            case .look: return String(localized: "Mascot, motion, sounds and vibration")
            case .data: return String(localized: "Apple Health, export, restore, about, reset")
            }
        }

        var symbol: String {
            switch self {
            case .you: return "person.crop.circle"
            case .plan: return "calendar"
            case .reminders: return "bell.badge"
            case .coach: return "sparkles"
            case .look: return "paintpalette"
            case .data: return "externaldrive"
            }
        }
    }

    @ViewBuilder
    var body: some View {
        if embedded {
            screen
        } else {
            NavigationStack { screen }
        }
    }

    /// The list of groups. The rows do not depend on the profile, so a
    /// group's screen stays open while a restore swaps the profile under it.
    private var screen: some View {
        Form {
            Section {
                ForEach(SettingsGroup.allCases) { group in
                    NavigationLink {
                        groupScreen(group)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(group.title)
                                Text(group.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: group.symbol)
                        }
                    }
                    .accessibilityIdentifier(group.identifier)
                }
            }
            Section {
                Button {
                    showingSetupAgain = true
                } label: {
                    Label("Run setup again", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityIdentifier("settings.runSetup")
            } footer: {
                Text("Goes through the setup steps with your current answers filled in. Nothing is erased.")
            }
        }
        .navigationTitle("Settings")
        .scrollContentBackground(.hidden)
        .background(DojoBackground())
        .fullScreenCover(isPresented: $showingSetupAgain, onDismiss: { refreshAPIKeyStatus() }) {
            OnboardingView(rerun: true)
        }
        .onAppear { refreshAPIKeyStatus() }
        .task {
            if profiles.isEmpty {
                _ = ProfileService.currentOrCreate(modelContext: modelContext)
            }
        }
    }

    /// One group's screen with the sheets that group can raise. A sheet is
    /// attached to the screen its button is on, the one in front when it
    /// opens, and outside the profile form, so the Restore sheet stays up
    /// while a restore replaces the profile the form is showing.
    @ViewBuilder
    private func groupScreen(_ group: SettingsGroup) -> some View {
        let page = groupPage(group)
        switch group {
        case .coach:
            page.sheet(isPresented: $showingKeyEntry) {
                APIKeyEntrySheet { _ in
                    refreshAPIKeyStatus()
                }
            }
        case .data:
            page
                // A prepared export is a snapshot; leaving the screen drops
                // it so a later share never sends stale data.
                .onDisappear { clearPreparedExport() }
                .sheet(isPresented: $showingResetSheet) {
                    ResetAppSheet()
                }
                // A prepared export holds the data from before the restore,
                // so it is dropped and has to be prepared again.
                .sheet(isPresented: $showingRestoreSheet, onDismiss: { clearPreparedExport() }) {
                    RestoreDataView()
                }
        case .you, .plan, .reminders, .look:
            page
        }
    }

    private func groupPage(_ group: SettingsGroup) -> some View {
        Group {
            if let profile = profiles.first {
                Form {
                    groupSections(group, profile: profile)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(group.title)
        .scrollContentBackground(.hidden)
        .background(DojoBackground())
        // Number pads have no return key; Done closes whichever field is open.
        .modifier(KeyboardDoneToolbar {
            focusedField = nil
            weightFocused = false
            waterGoalFocused = false
        })
    }

    /// Which sections each group shows, in order.
    @ViewBuilder
    private func groupSections(_ group: SettingsGroup, profile: UserProfile) -> some View {
        switch group {
        case .you:
            profileSection(profile: profile)
            bodySection(profile: profile)
            goalsSection(profile: profile)
        case .plan:
            fastingSection(profile: profile)
            hydrationSection(profile: profile)
            trainingSection(profile: profile)
            scheduleSection(profile: profile)
            graceModeSection(profile: profile)
        case .reminders:
            lockScreenSection(profile: profile)
            remindersSection(profile: profile)
        case .coach:
            coachingSection(profile: profile)
            aiSection(profile: profile)
        case .look:
            mascotSection(profile: profile)
            feedbackSection
            // Owner's install only: appears after the About unlock.
            GrandLineSettingsSection()
        case .data:
            dataSection
            linksSection(profile: profile)
            resetSection
        }
    }
}

#Preview("Settings") {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    return SettingsView().modelContainer(container)
}
