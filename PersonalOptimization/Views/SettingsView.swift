import SwiftUI
import SwiftData

/// Settings screen. The sections live in extensions under Views/Settings/,
/// one file per group of sections; this file keeps the stored state, the
/// screen chrome and the order of the sections in the form.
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
    @AppStorage(HabitReminderSettings.workoutReviewMinutesKey)
    var workoutReviewMinutes = HabitReminderSettings.defaultWorkoutReviewMinutes
    var embedded: Bool = false

    enum APIKeyStatus {
        case unknown, set, missing
    }

    enum SettingsField: Hashable {
        case name, bottleSize, quickPicks, primaryGoal, secondaryGoals, restrictions, customStyle
    }

    @ViewBuilder
    var body: some View {
        if embedded {
            screen
        } else {
            NavigationStack { screen }
        }
    }

    private var screen: some View {
        Group {
            if let profile = profiles.first {
                profileForm(profile: profile)
            } else {
                ProgressView()
                    .task {
                        _ = ProfileService.currentOrCreate(modelContext: modelContext)
                    }
            }
        }
        .navigationTitle("Settings")
        .scrollContentBackground(.hidden)
        .background(DojoBackground())
        .onAppear { refreshAPIKeyStatus() }
        // A prepared export is a snapshot; leaving Settings drops it so a
        // later share never sends stale data.
        .onDisappear { clearPreparedExport() }
        // Number pads have no return key; Done closes whichever field is open.
        .modifier(KeyboardDoneToolbar {
            focusedField = nil
            weightFocused = false
            waterGoalFocused = false
        })
        .sheet(isPresented: $showingKeyEntry) {
            APIKeyEntrySheet { _ in
                refreshAPIKeyStatus()
            }
        }
        .sheet(isPresented: $showingResetSheet) {
            ResetAppSheet()
        }
        // Attached here, outside the profile form, so the sheet stays up
        // while a restore replaces the profile the form is showing.
        // A prepared export holds the data from before the restore, so it is
        // dropped and has to be prepared again.
        .sheet(isPresented: $showingRestoreSheet, onDismiss: { clearPreparedExport() }) {
            RestoreDataView()
        }
    }

    @ViewBuilder
    private func profileForm(profile: UserProfile) -> some View {
        Form {
            dataSection
            profileSection(profile: profile)
            bodySection(profile: profile)
            timeZoneSection(profile: profile)
            quietHoursSection(profile: profile)
            remindersSection(profile: profile)
            fastingSection(profile: profile)
            hydrationSection(profile: profile)
            scheduleSection(profile: profile)
            goalsSection(profile: profile)
            aiSection(profile: profile)
            linksSection(profile: profile)
            mascotSection(profile: profile)
            // Owner's install only: appears after the About unlock.
            GrandLineSettingsSection()
            coachingSection(profile: profile)
            trainingSection(profile: profile)
            graceModeSection(profile: profile)
        }
    }
}

#Preview("Settings") {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    return SettingsView().modelContainer(container)
}
