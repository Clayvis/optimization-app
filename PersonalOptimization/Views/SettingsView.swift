import SwiftUI
import SwiftData
import CloudKit
import CoreTransferable
import UniformTypeIdentifiers
import UserNotifications

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @State private var travelDays: Int = 7
    @State private var graceFeedback: String?
    @State private var showingKeyEntry = false
    @State private var apiKeyStatus: APIKeyStatus = .unknown
    // M4.2 — Data section state
    @State private var lastSyncDate: Date?
    @State private var hkSyncBusy: Bool = false
    @State private var hkSyncFeedback: String?
    @State private var iCloudAccountStatus: CKAccountStatus = .couldNotDetermine
    @State private var exportData: Data?
    @State private var exportFeedback: String?
    @State private var showingResetSheet = false
    @State private var showingFastingPlan = false
    @State private var bodySyncFeedback: String?
    @State private var notificationFeedback: String?
    @State private var requestingNotifications = false
    @State private var reminderFeedback: String?
    @AppStorage(HabitReminderSettings.fastStartKey) private var fastStartReminder = false
    @AppStorage(HabitReminderSettings.fastEndKey) private var fastEndReminder = false
    @AppStorage(HabitReminderSettings.workoutReviewKey) private var workoutReviewReminder = false
    @AppStorage(HabitReminderSettings.workoutDetectionKey) private var workoutDetection = false
    @AppStorage(HabitReminderSettings.workoutReviewMinutesKey)
    private var workoutReviewMinutes = HabitReminderSettings.defaultWorkoutReviewMinutes
    var embedded: Bool = false

    enum APIKeyStatus {
        case unknown, set, missing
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
        .sheet(isPresented: $showingKeyEntry) {
            APIKeyEntrySheet { _ in
                refreshAPIKeyStatus()
            }
        }
        .sheet(isPresented: $showingResetSheet) {
            ResetAppSheet()
        }
    }

    private var apiKeyStatusText: String {
        switch apiKeyStatus {
        case .unknown: return "Checking…"
        case .set: return "Set"
        case .missing: return "Not set"
        }
    }

    private func refreshAPIKeyStatus() {
        do {
            let key = try KeychainService.shared.getApiKey()
            apiKeyStatus = key.isEmpty ? .missing : .set
        } catch {
            apiKeyStatus = .missing
        }
    }

    /// Pre-populated mailto: URL for the 30-day TestFlight feedback loop.
    /// Subject + body templated so both Clay and his wife send structured
    /// notes. No infrastructure, no SDKs, no analytics — just email.
    // MARK: - M4.2 Data section

    @ViewBuilder
    /// Opt-in reminders. They follow the Fast tab's schedule, the water log
    /// and the wake time above, and come alongside the Lock Screen status.
    private var remindersSection: some View {
        Section {
            Toggle("Start of fast", isOn: $fastStartReminder)
                .accessibilityHint(Text("Reminds you when your fast window starts"))
            Toggle("End of fast, water check", isOn: $fastEndReminder)
                .accessibilityHint(Text("When your fast ends, says if you're behind on water and lets you log it"))
            Toggle("Workout of the day", isOn: $workoutReviewReminder)
                .accessibilityHint(Text("Reminds you each morning to look over today's workout"))
            if workoutReviewReminder {
                Stepper(value: $workoutReviewMinutes, in: 0...240, step: 15) {
                    Text("\(workoutReviewMinutes) min after you wake")
                }
            }
            Toggle("Workout detection", isOn: $workoutDetection)
                .accessibilityHint(Text("Alerts you when your Watch shows a workout and nothing is open in the app, and when a Watch workout is saved"))
            if let reminderFeedback { Text(reminderFeedback).font(.caption) }
        } header: {
            Text("Reminders")
        } footer: {
            Text("Times follow the Fast tab's schedule and your wake time. Workout detection reads your Watch's exercise minutes from Health, so it can come a few minutes late.")
        }
        .disabled(requestingNotifications)
        .onChange(of: fastStartReminder) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: fastEndReminder) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: workoutReviewReminder) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: workoutDetection) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: workoutReviewMinutes) { _, _ in remindersChanged(turnedOn: false) }
    }

    /// Turning a reminder on asks for notification access the first time,
    /// then reschedules. Turning one off just reschedules.
    private func remindersChanged(turnedOn: Bool) {
        Task {
            if turnedOn {
                requestingNotifications = true
                defer { requestingNotifications = false }
                do {
                    let granted = try await NotificationService.shared.register()
                    let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                    reminderFeedback = granted && (status == .authorized || status == .provisional)
                        ? nil
                        : String(localized: "Allow notifications for Optimization in iOS Settings, then come back here.")
                } catch {
                    reminderFeedback = String(localized: "Couldn't turn on notifications: \(error.localizedDescription)")
                }
            }
            await HabitReminderInstaller.refresh(context: modelContext)
        }
    }

    private var dataSection: some View {
        Section {
            Button {
                Task { await refreshFromHealthKit() }
            } label: {
                HStack {
                    Label("Refresh from HealthKit", systemImage: "heart.text.square")
                    Spacer()
                    if hkSyncBusy { ProgressView() }
                }
            }
            .disabled(hkSyncBusy)

            if exportData == nil {
                Button {
                    prepareExport()
                } label: {
                    Label("Prepare export", systemImage: "square.and.arrow.up")
                }
            } else if let data = exportData {
                ShareLink(item: ExportFile(data: data),
                          preview: SharePreview("PersonalOptimization-export.json")) {
                    Label("Share export (\(formattedSize(data.count)))", systemImage: "square.and.arrow.up.fill")
                }
            }

            HStack {
                Label("iCloud account", systemImage: iCloudIcon)
                Spacer()
                Text(iCloudStatusText)
                    .foregroundStyle(iCloudStatusColor)
                    .font(.caption)
            }

            if let lastSyncDate {
                HStack {
                    Label("Last HealthKit sync", systemImage: "clock")
                    Spacer()
                    Text(relativeText(lastSyncDate))
                        .foregroundStyle(.secondary)
                        .font(.caption)
                }
            }

            if let hkSyncFeedback {
                Text(hkSyncFeedback)
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            if let exportFeedback {
                Text(exportFeedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button(role: .destructive) {
                showingResetSheet = true
            } label: {
                Label("Reset app and start fresh", systemImage: "arrow.counterclockwise")
            }
            .accessibilityIdentifier("settings.reset")
        } header: {
            Text("Data")
        } footer: {
            Text("Your data lives in iCloud private database. Reinstalling the app restores your schedule, logs, streaks, and AI history when you sign back in with the same Apple ID. The Anthropic API key syncs via iCloud Keychain.")
        }
        .task {
            await loadDataSectionState()
        }
    }

    private var iCloudIcon: String {
        switch iCloudAccountStatus {
        case .available: return "icloud.fill"
        case .noAccount: return "icloud.slash"
        default: return "icloud"
        }
    }

    private var iCloudStatusText: String {
        switch iCloudAccountStatus {
        case .available:                return "Signed in"
        case .noAccount:                return "Not signed in"
        case .restricted:               return "Restricted"
        case .temporarilyUnavailable:   return "Unavailable"
        case .couldNotDetermine:        return "Checking…"
        @unknown default:               return "Unknown"
        }
    }

    private var iCloudStatusColor: Color {
        switch iCloudAccountStatus {
        case .available: return .green
        case .noAccount, .restricted: return .orange
        default: return .secondary
        }
    }

    private func loadDataSectionState() async {
        // Most recent DailyLog timestamp tells us when HK last wrote.
        let logs = modelContext.fetchOrEmpty(FetchDescriptor<DailyLog>())
        let mostRecentSync = logs.compactMap(\.healthKitSyncedAt).max()
        lastSyncDate = mostRecentSync

        // iCloud account status — cheap call to CKContainer. UI tests run an
        // unsigned build with an in-memory store and no iCloud entitlement, and
        // CKContainer traps when its container isn't entitled, so they skip it.
        guard !ProcessInfo.processInfo.arguments.contains("--ui-testing") else { return }
        let container = CKContainer(identifier: BuildConfig.cloudKitContainer)
        // MARK: try? justified - best-effort; nil/empty result is acceptable at this call site.
        if let status = try? await container.accountStatus() {
            iCloudAccountStatus = status
        }
    }

    private func refreshFromHealthKit() async {
        hkSyncBusy = true
        hkSyncFeedback = nil
        defer { hkSyncBusy = false }

        // Request auth (no-op if already granted) then sync today.
        _ = try? await LiveHealthKitService.shared.requestAuthorization()  // MARK: try? justified - best-effort; failure logged inside the called function.
        let service = HealthKitSyncService(modelContext: modelContext)
        _ = await service.syncToday()

        lastSyncDate = Date()
        hkSyncFeedback = "Refreshed."
    }

    private func prepareExport() {
        do {
            let data = try JSONExportService.export(modelContext: modelContext)
            exportData = data
            exportFeedback = "Ready to share — tap above."
        } catch {
            exportFeedback = "Export failed: \(error.localizedDescription)"
        }
    }

    private func relativeText(_ date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        let day: TimeInterval = 86_400
        switch elapsed {
        case ..<60: return "just now"
        case ..<3600: return "\(Int(elapsed / 60))m ago"
        case ..<day:  return "\(Int(elapsed / 3600))h ago"
        case ..<(7 * day): return "\(Int(elapsed / day))d ago"
        default:
            let f = DateFormatter()
            f.dateFormat = "MMM d"
            return f.string(from: date)
        }
    }

    private func formattedSize(_ byteCount: Int) -> String {
        ByteCountFormatter().string(fromByteCount: Int64(byteCount))
    }

    /// Friendly relative timestamp for "Last generated: ..." in the Schedule
     /// section. Drops to absolute date when older than a week.
    private func lastGeneratedText(_ date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        let day: TimeInterval = 86_400
        switch elapsed {
        case ..<3600:               return "just now"
        case ..<day:                return "today"
        case ..<(2 * day):          return "yesterday"
        case ..<(7 * day):          return "\(Int(elapsed / day))d ago"
        default:
            let formatter = DateFormatter()
            formatter.dateFormat = "MMM d"
            return formatter.string(from: date)
        }
    }

    private func feedbackMailtoURL(profile: UserProfile?) -> URL? {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let variant = profile?.mascotVariant ?? "ninja_male"
        let dateFmt = DateFormatter()
        dateFmt.dateFormat = "yyyy-MM-dd"
        let today = dateFmt.string(from: Date())

        let subject = "PersonalOptimization feedback \(today)"
        let body = """
            App version: \(appVersion) (\(appBuild))
            Mascot variant: \(variant)
            Date: \(today)

            What's working:


            What's broken:


            What's missing:

            """

        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "clayvis27@gmail.com"
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body)
        ]
        return components.url
    }

    @ViewBuilder
    private func profileForm(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        Form {
            dataSection
            Section("Profile") {
                LabeledContent("Name") {
                    TextField("Name", text: $profile.name)
                        .multilineTextAlignment(.trailing)
                }
            }

            Section {
                BodyInfoForm(
                    dob: $profile.dob,
                    sex: $profile.sex,
                    heightInches: $profile.heightInches,
                    weightLbs: $profile.weightLbs
                )
                Button {
                    let lbs = profile.weightLbs
                    Task {
                        do {
                            try await LiveHealthKitService.shared.saveBodyMass(lbs: lbs)
                            bodySyncFeedback = "Weight saved to Apple Health."
                        } catch {
                            bodySyncFeedback = "Could not save: \(error.localizedDescription)"
                        }
                    }
                } label: {
                    Label("Save weight to Apple Health", systemImage: "arrow.up.heart")
                }
                if let bodySyncFeedback {
                    Text(bodySyncFeedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Body")
            } footer: {
                Text("Used for workout calorie estimates, biological-age math, and Coach context.")
            }

            Section("Time zone") {
                LabeledContent("IANA identifier", value: profile.timezone)
                Toggle("Travel mode: follow device", isOn: $profile.travelModeFollowsDevice)
                Text("When on, day boundaries follow the device's time zone instead of your pinned profile time zone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Quiet hours") {
                Button("Show live status on Lock Screen") {
                    Task {
                        await NotificationService.shared.cancelHabitReminders()
                        await ActiveStatusService.refresh(context: modelContext, startIfNeeded: true)
                        notificationFeedback = DailyGoalLiveActivityController.shared.isRunning
                            ? "Live status is active. Practice and water check-ins stay silent; the reminders you turn on below still come."
                            : "Enable Live Activities for Optimization in iOS Settings, then try again."
                    }
                }
                Text("Status refreshes when you open the app or new data arrives. iOS controls background updates; a stale status asks you to reopen the app.")
                    .font(.caption).foregroundStyle(.secondary)
                if let notificationFeedback { Text(notificationFeedback).font(.caption) }
                LabeledContent("Sleep starts") {
                    TextField("22:00", text: $profile.sleepWindowStartHHMM)
                        .multilineTextAlignment(.trailing)
                        .autocapitalization(.none)
                }
                LabeledContent("Sleep ends") {
                    TextField("07:00", text: $profile.sleepWindowEndHHMM)
                        .multilineTextAlignment(.trailing)
                        .autocapitalization(.none)
                }
                Text("Hydration and other check-in notifications are suppressed during this window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            remindersSection

            Section("Fasting") {
                let plan = FastingPlan.read(from: profile)
                Button {
                    showingFastingPlan = true
                } label: {
                    LabeledContent("Plan", value: plan.summary)
                }
                .accessibilityIdentifier("settings.fastingPlan")
                .sheet(isPresented: $showingFastingPlan) {
                    FastingPlanSheet(profile: profile)
                        .presentationSizing(.form)
                }
                if plan.enabled {
                    LabeledContent("Train fasted",
                                   value: plan.trainsFasted.map { $0 ? "Yes" : "No" } ?? "Not answered")
                }
            }

            Section("Hydration") {
                LabeledContent("Bottle size (oz)") {
                    TextField("32", value: $profile.bottleSizeOz, format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Quick-pick presets (oz)") {
                    TextField("4,8,12,16,20,24,32", text: $profile.hydrationQuickPicksOzCSV)
                        .multilineTextAlignment(.trailing)
                        .autocapitalization(.none)
                }
            }

            Section {
                NavigationLink {
                    ScheduleGenerationView()
                } label: {
                    HStack {
                        Label("Generate with AI", systemImage: "sparkles")
                        if let last = profile.lastGeneratedAt {
                            Spacer()
                            Text(lastGeneratedText(last))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink {
                    ScheduleEditorView()
                } label: {
                    Label("Edit schedule", systemImage: "calendar")
                }
                NavigationLink {
                    ScheduleTemplateChooserView()
                } label: {
                    Label("Start fresh from template", systemImage: "doc.badge.gearshape")
                }
                NavigationLink {
                    ScheduleAnchorEditorView()
                } label: {
                    Label("Time anchors", systemImage: "clock.arrow.circlepath")
                }
                NavigationLink {
                    ImplementationIntentionsView()
                } label: {
                    Label("Implementation intentions", systemImage: "arrow.right.circle.fill")
                }
            } header: {
                Text("Schedule")
            } footer: {
                if profile.lastGeneratedAt == nil {
                    Text("Build your week from goals + constraints, or pick a template.")
                }
            }

            Section("Goals & equipment") {
                LabeledContent("Primary goal") {
                    TextField("e.g., build muscle, stay sharp", text: Binding(
                        get: { profile.primaryGoal ?? "" },
                        set: { profile.primaryGoal = $0.isEmpty ? nil : $0 }
                    ))
                    .multilineTextAlignment(.trailing)
                }
                LabeledContent("Secondary goals") {
                    TextField("comma-separated", text: $profile.secondaryGoalsCSV)
                        .multilineTextAlignment(.trailing)
                        .autocapitalization(.none)
                }
                Picker("Equipment access", selection: $profile.equipmentAccess) {
                    Text("Full gym").tag("gym")
                    Text("Home (full)").tag("home_full")
                    Text("Home (minimal)").tag("home_minimal")
                    Text("Bodyweight").tag("bodyweight")
                    Text("Outdoor").tag("outdoor")
                }
                Stepper("Weekly target: \(profile.weeklyTrainingTargetSessions) sessions", value: $profile.weeklyTrainingTargetSessions, in: 0...14)
                LabeledContent("Restrictions") {
                    TextField("injuries, dietary, time", text: $profile.restrictionsCSV)
                        .multilineTextAlignment(.trailing)
                        .autocapitalization(.none)
                }
            }

            Section("AI") {
                Picker("Anthropic model", selection: $profile.anthropicModel) {
                    Text("Sonnet 4.6").tag("claude-sonnet-4-6")
                    Text("Opus 4.7").tag("claude-opus-4-7")
                    Text("Haiku 4.5").tag("claude-haiku-4-5-20251001")
                }
                Stepper(value: $profile.dailyTokenBudget, in: 0...500_000, step: 5_000) {
                    Text("Daily token budget: \(profile.dailyTokenBudget == 0 ? "Off" : "\(profile.dailyTokenBudget)")")
                }
                Text("0 disables Claude calls. Coach falls back to curated content.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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

            Section {
                NavigationLink {
                    AchievementsView()
                } label: {
                    Label("Achievements", systemImage: "trophy.fill")
                }
                NavigationLink {
                    AboutView()
                } label: {
                    Label("About", systemImage: "info.circle")
                }
                if let url = feedbackMailtoURL(profile: profile) {
                    Link(destination: url) {
                        Label("Send feedback", systemImage: "envelope")
                    }
                }
            }

            Section("Mascot") {
                Toggle("Show mascot", isOn: $profile.mascotEnabled)
                Toggle("Reduced motion", isOn: $profile.reducedMotion)
                NavigationLink {
                    MascotVariantPickerView()
                } label: {
                    HStack {
                        Label("Variant", systemImage: "person.2.fill")
                        Spacer()
                        Text(MascotVariant(rawValue: profile.mascotVariant)?.displayName ?? "Ninja (male)")
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Coaching") {
                NavigationLink {
                    PersonaQuestionnaireView()
                } label: {
                    Label("Coach learns about you", systemImage: "person.text.rectangle")
                }
                Picker("Motivation style", selection: $profile.motivationStyle) {
                    Text("Balanced").tag("balanced")
                    Text("Stoic").tag("stoic")
                    Text("Holistic").tag("holistic")
                    Text("Warrior").tag("warrior")
                    Text("Spiritual").tag("spiritual")
                    Text("Scientific").tag("scientific")
                    Text("Custom").tag("custom")
                }
                if profile.motivationStyle == "custom" {
                    TextField("Custom style notes",
                              text: Binding(
                                get: { profile.customStylePrompt ?? "" },
                                set: { profile.customStylePrompt = $0.isEmpty ? nil : $0 }
                              ),
                              axis: .vertical)
                    .lineLimit(2...5)
                }
                Toggle("AI-generated quotes", isOn: $profile.aiQuotesEnabled)
            }

            Section("Training") {
                Toggle("Achilles check-in after basketball", isOn: $profile.achillesCheckInEnabled)
                NavigationLink {
                    CustomActivitiesSettingsView()
                } label: {
                    Label("Activities (running, HIIT, yoga…)", systemImage: "figure.run")
                }
            }

            graceModeSection(profile: profile)
        }
    }

    @ViewBuilder
    private func graceModeSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        let now = Date()
        let sickActive = (profile.sickDayActiveUntil ?? .distantPast) >= now
        let travelActive = (profile.travelModeActiveUntil ?? .distantPast) >= now

        Section {
            Toggle("Sick today", isOn: Binding(
                get: { sickActive },
                set: { newValue in
                    let service = StreakService(modelContext: modelContext)
                    if newValue {
                        try? service.activateSickDay()  // MARK: try? justified - best-effort; failure logged inside the called function.
                        graceFeedback = IdentityCopy.sickBanner
                    } else {
                        profile.sickDayActiveUntil = nil
                    }
                }
            ))
            .sensoryFeedback(.selection, trigger: sickActive)

            HStack {
                Text("Travel mode")
                Spacer()
                if travelActive {
                    Button("End travel mode", role: .destructive) {
                        try? StreakService(modelContext: modelContext).deactivateTravelMode()  // MARK: try? justified - best-effort; failure logged inside the called function.
                    }
                } else {
                    Stepper("\(travelDays) days", value: $travelDays, in: 1...14)
                        .fixedSize()
                }
            }

            if !travelActive {
                Button {
                    try? StreakService(modelContext: modelContext).activateTravelMode(days: travelDays)  // MARK: try? justified - best-effort; failure logged inside the called function.
                    graceFeedback = IdentityCopy.travelBanner
                } label: {
                    Label("Activate travel mode", systemImage: "airplane.departure")
                }
                .sensoryFeedback(.success, trigger: travelActive)
            }

            if let feedback = graceFeedback {
                Text(feedback).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Streak grace")
        } footer: {
            Text("Sick day covers today. Travel mode covers the next \(travelDays) days. Streaks are preserved through ledger entries; nothing fakes a workout.")
        }
    }
}

/// Confirmation for Settings > Data > Reset. Typing RESET is required because
/// the erase cannot be undone from inside the app.
struct ResetAppSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation = ""
    @State private var errorText: String?
    @State private var working = false

    private var confirmed: Bool {
        confirmation.trimmingCharacters(in: .whitespaces).uppercased() == "RESET"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("This erases your profile, schedule, logs, workouts, streaks and coach history on this iPhone, your watch and iCloud, then takes you to setup.")
                    Text("Your API key and your Apple Health data stay. A backup is saved first in Files > On My iPhone > PersonalOptimization > Backups.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    TextField("Type RESET to confirm", text: $confirmation)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { if confirmed && !working { reset() } }
                        .accessibilityIdentifier("reset.confirmation")
                } footer: {
                    if let errorText {
                        Text(errorText).foregroundStyle(.red)
                    }
                }
                Section {
                    Button("Erase everything and start over", role: .destructive) { reset() }
                        .disabled(!confirmed || working)
                        .accessibilityIdentifier("reset.confirm")
                }
            }
            .navigationTitle("Reset app")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func reset() {
        working = true
        defer { working = false }
        do {
            _ = try DataResetService.resetEverything(modelContext: modelContext)
            DataResetService.clearSystemState()
            dismiss()
        } catch {
            errorText = "Nothing was erased: \(error.localizedDescription)"
        }
    }
}

/// Transferable wrapper for ShareLink. ExportFile wraps the JSON Data with
/// the correct UTI + filename so the iOS share sheet treats it as a
/// downloadable .json file rather than raw text.
struct ExportFile: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            file.data
        }
        .suggestedFileName("PersonalOptimization-export.json")
    }
}

#Preview("Settings") {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    return SettingsView().modelContainer(container)
}
