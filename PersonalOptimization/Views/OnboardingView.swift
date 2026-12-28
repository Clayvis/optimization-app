import SwiftUI
import SwiftData
import HealthKit
import UserNotifications

/// Six short steps: about you, your fasting plan, your daily plan, your
/// day (wake time, bedtime and optional reminders), an optional Coach and AI
/// step, and an optional Apple Health connection. Only explicit profile
/// choices are saved;
/// nutrition targets and detailed schedules stay available in their surfaces.
/// Each step checks only its own fields, and the body fields explain a
/// problem inline under the fields instead of in a generic error banner.
///
/// `rerun` is the second run from Settings > Run setup again: the same steps
/// filled with the profile's current answers, with Cancel, saved through
/// `ProfileService.updateFromSetup`, which writes only what changed.
@MainActor
struct OnboardingView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]
    /// True when opened from Settings over a profile that is already set up.
    var rerun = false
    @State private var draft = QuickProfileDraft()
    /// A second run's answers as they were loaded, to save only the changes.
    @State private var loadedDraft = QuickProfileDraft()
    @State private var loadedFastingPlan: FastingPlan?
    @State private var loadedAnchors: ScheduleAnchorDraft?
    @State private var step = 0
    // Off by default: fasting is a choice, not an assumption.
    @State private var fastingPlan = FastingPlan(enabled: false, startMinute: 20 * 60, lengthMinutes: 16 * 60,
                                                 trainsFasted: nil)
    private static let stepCount = 6
    private static let dayStep = 3
    private static let coachStep = 4
    private static let bodyHintID = "onboarding.bodyHint"
    private static let titles = ["Make it yours", "Your fasting", "Your daily plan", "Your day", "Coach and AI",
                                 "Apple Health"]
    // Coach and AI step. The style, model and daily use are saved when setup
    // finishes; sharing and the key apply at once, through their own sheets.
    @State private var coachStyle = "balanced"
    @State private var coachModel = ClaudeModel.standard.rawValue
    @State private var coachDailyTokens = AIBudgetChoice.standard.tokens
    @State private var showingKeyEntry = false
    @State private var hasAPIKey = false
    /// Wake time and bedtime. The other anchors keep the profile's values
    /// and are edited later in Settings > Daily plan > Time anchors.
    @State private var anchors = ScheduleAnchorDraft()
    // The same switches as Settings > Reminders and Lock Screen. All start off.
    @AppStorage(HabitReminderSettings.fastStartKey) private var fastStartReminder = false
    @AppStorage(HabitReminderSettings.fastEndKey) private var fastEndReminder = false
    @AppStorage(HabitReminderSettings.workoutReviewKey) private var workoutReviewReminder = false
    @AppStorage(HabitReminderSettings.waterCheckKey) private var waterCheckReminder = false
    @AppStorage(HabitReminderSettings.practiceKey) private var practiceReminder = false
    /// Shown when iOS did not allow notifications after a switch went on.
    @State private var reminderNote: String?
    /// Save failures (the store), shown in the banner.
    @State private var errorMessage: String?
    /// The body fields' problem, shown under the fields after Continue.
    @State private var bodyHint: String?
    @State private var isSaving = false
    @State private var prepared = false
    @State private var healthStatus: String?
    @State private var connectingHealth = false
    @FocusState private var editingField: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ProgressView(value: Double(step + 1), total: Double(Self.stepCount))
                    .tint(Theme.matcha)
                    .padding(.horizontal, 20)
                    .accessibilityLabel("Setup step \(step + 1) of \(Self.stepCount)")
                ScrollViewReader { proxy in
                    Form {
                        switch step {
                        case 0: profileFields
                        case 1: FastingPlanEditor(plan: $fastingPlan)
                        case 2: goalFields
                        case Self.dayStep: dayFields
                        case Self.coachStep: coachFields
                        default: healthFields
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .scrollDismissesKeyboard(.interactively)
                    // On a short screen the hint row sits below the fold;
                    // bring it into view so Continue never looks dead.
                    .onChange(of: bodyHint) { _, hint in
                        guard hint != nil else { return }
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            proxy.scrollTo(Self.bodyHintID, anchor: .center)
                        }
                    }
                }
                if let errorMessage {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .padding(.horizontal)
                }
                HStack {
                    if step > 0 {
                        Button("Back") { step -= 1; errorMessage = nil }
                            .buttonStyle(.bordered)
                    }
                    Button { advance() } label: {
                        Text(continueTitle)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.matcha)
                        // The fasting step waits for an answer on fasted
                        // training, and the day step for a bedtime after the
                        // wake time (the reason shows under the pickers).
                        .disabled(isSaving || !prepared || connectingHealth
                                  || (step == 1 && fastingPlan.enabled && fastingPlan.trainsFasted == nil)
                                  || (step == Self.dayStep && !anchors.isValid))
                        .accessibilityIdentifier("onboarding.continue")
                }
                .padding(16)
            }
            .background(DojoBackground())
            .navigationTitle(Self.titles[min(step, Self.titles.count - 1)])
            .navigationBarTitleDisplayMode(.large)
            .modifier(KeyboardDoneToolbar { editingField = nil })
            .toolbar {
                if rerun {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { cancelRerun() }
                            .accessibilityIdentifier("onboarding.cancel")
                    }
                }
            }
            .sheet(isPresented: $showingKeyEntry) {
                APIKeyEntrySheet { _ in refreshKeyStatus() }
            }
            .task { prepare() }
        }
    }

    private var continueTitle: String {
        if step < Self.stepCount - 1 { return "Continue" }
        return rerun ? "Save" : "Start my day"
    }

    private var profileFields: some View {
        Group {
            Section {
                Text(rerun
                     ? "These are your current answers. Change what you like; anything you leave alone stays as it is, and nothing is erased."
                     : "Height and weight personalize workout estimates and your water goal. You can change everything later in Settings.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField("Name (optional)", text: $draft.name)
                    .textContentType(.givenName)
                    .focused($editingField, equals: "name")
                    .accessibilityIdentifier("onboarding.name")
                Picker("Units", selection: Binding(
                    get: { draft.usesMetric },
                    set: { draft.changeUnits(toMetric: $0); bodyHint = nil }
                )) {
                    Text("ft / lb").tag(false)
                    Text("cm / kg").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("onboarding.units")
                if draft.usesMetric {
                    numberField("Height (cm)", placeholder: "e.g. 165", text: $draft.heightMajor, id: "height")
                } else {
                    numberField("Height (feet)", placeholder: "e.g. 5", text: $draft.heightMajor, id: "height")
                    numberField("Height (inches)", placeholder: "0", text: $draft.heightMinor, id: "inches")
                }
                numberField(draft.usesMetric ? "Weight (kg)" : "Weight (lb)",
                            placeholder: draft.usesMetric ? "e.g. 65" : "e.g. 145", text: $draft.weight, id: "weight")
                if let bodyHint {
                    Label(bodyHint, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("onboarding.bodyHint")
                        .id(Self.bodyHintID)
                }
            } header: {
                Text("About you")
            }
            Section {
                Picker("Sex", selection: $draft.sex) {
                    Text("Female").tag("female")
                    Text("Male").tag("male")
                    Text("Prefer not to say").tag(QuickProfileDraft.unspecifiedSex)
                }
                .accessibilityIdentifier("onboarding.sex")
                Toggle("Add date of birth", isOn: Binding(
                    get: { draft.dateOfBirth != nil },
                    set: { draft.dateOfBirth = $0 ? (draft.dateOfBirth ?? BodyInfoForm.defaultBirthDate) : nil }
                ))
                .accessibilityIdentifier("onboarding.addBirthDate")
                if let dob = draft.dateOfBirth {
                    DatePicker("Date of birth", selection: Binding(
                        get: { dob },
                        set: { draft.dateOfBirth = $0 }
                    ), in: BodyInfoForm.birthDateRange, displayedComponents: .date)
                }
            } header: {
                Text("Optional")
            } footer: {
                Text("Age and sex tune calorie estimates and lab reference ranges. Skip them if you like.")
            }
        }
        .onChange(of: draft.heightMajor) { _, _ in bodyHint = nil }
        .onChange(of: draft.heightMinor) { _, _ in bodyHint = nil }
        .onChange(of: draft.weight) { _, _ in bodyHint = nil }
    }

    private var goalFields: some View {
        Group {
            Section("What matters to you?") {
                Picker("Focus", selection: $draft.goal) {
                    ForEach(QuickProfileDraft.goalOptions, id: \.id) { goal in
                        Text(goal.title).tag(goal.id)
                    }
                    // A goal typed in Settings stays on offer in a second run.
                    if rerun, !QuickProfileDraft.goalOptions.contains(where: { $0.id == loadedDraft.goal }) {
                        Text(loadedDraft.goal).tag(loadedDraft.goal)
                    }
                }
                .accessibilityIdentifier("onboarding.goal")
                Picker("Workout days per week", selection: $draft.weeklyWorkouts) {
                    ForEach(1...7, id: \.self) { Text("\($0) days").tag($0) }
                }
                .accessibilityIdentifier("onboarding.weeklyGoal")
                Picker("Time for a small session", selection: $draft.dailyMinutes) {
                    ForEach(rerun ? QuickProfileDraft.minuteChoices(keeping: loadedDraft.dailyMinutes)
                                  : QuickProfileDraft.minuteOptions, id: \.self) { Text("\($0) min").tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("onboarding.minutes")
                Text("These become your workout targets on Today. Rest days keep your earned progress.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Where you train") {
                Picker("Equipment", selection: $draft.equipment) {
                    Text("Bodyweight").tag("bodyweight")
                    Text("Full gym").tag("gym")
                    Text("Home equipment").tag("home_full")
                    Text("A few basics").tag("home_minimal")
                    Text("Outdoors").tag("outdoor")
                }
            }
            Section("Your companion") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 82))], spacing: 14) {
                    ForEach(MascotVariant.allCases) { variant in
                        Button { draft.mascotVariant = variant.rawValue } label: {
                            VStack(spacing: 6) {
                                MascotView(state: .neutral, variant: variant.rawValue)
                                    .frame(width: 72, height: 72)
                                Text(variant.displayName).font(.caption)
                                Image(systemName: draft.mascotVariant == variant.rawValue
                                      ? "checkmark.circle.fill" : "circle")
                            }
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(draft.mascotVariant == variant.rawValue ? Theme.matcha : Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(variant.displayName)
                        .accessibilityIdentifier("onboarding.\(variant.rawValue)")
                        .accessibilityAddTraits(draft.mascotVariant == variant.rawValue ? .isSelected : [])
                    }
                }
                Text("A training partner for small wins, rest days, and fresh starts.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// Wake time and bedtime place the day's water pace, the reminders and
    /// any schedule template. The reminders are optional and all start off;
    /// iOS asks for notification access the first time one is turned on.
    private var dayFields: some View {
        Group {
            Section {
                DatePicker("Wake time", selection: $anchors.wakeDate, displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("onboarding.wake")
                DatePicker("Bedtime", selection: $anchors.bedtimeDate, displayedComponents: .hourAndMinute)
                    .accessibilityIdentifier("onboarding.bedtime")
                if let message = anchors.validationMessage {
                    Label(message, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("onboarding.dayHint")
                }
            } header: {
                Text("Your usual day")
            } footer: {
                Text(rerun
                     ? "Your water pace and reminders count from these times. Schedule blocks keep their times; Settings > Daily plan > Time anchors can rebuild them."
                     : "Your water pace and reminders count from these times.")
            }
            Section {
                if fastingPlan.enabled {
                    Toggle("Start of fast", isOn: $fastStartReminder)
                        .accessibilityIdentifier("onboarding.reminder.fastStart")
                    Toggle("End of fast, water check", isOn: $fastEndReminder)
                        .accessibilityIdentifier("onboarding.reminder.fastEnd")
                } else {
                    Toggle("Water check", isOn: $waterCheckReminder)
                        .accessibilityIdentifier("onboarding.reminder.water")
                }
                Toggle("Workout of the day", isOn: $workoutReviewReminder)
                    .accessibilityIdentifier("onboarding.reminder.workout")
                Toggle("Practice", isOn: $practiceReminder)
                    .accessibilityIdentifier("onboarding.reminder.practice")
                if let reminderNote {
                    Text(reminderNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("onboarding.reminderNote")
                }
            } header: {
                Text("Reminders")
            } footer: {
                Text("All optional, and each comes once a day at most. You can change them later in Settings > Reminders and Lock Screen.")
            }
            .onChange(of: fastStartReminder) { _, on in reminderChanged(turnedOn: on) }
            .onChange(of: fastEndReminder) { _, on in reminderChanged(turnedOn: on) }
            .onChange(of: waterCheckReminder) { _, on in reminderChanged(turnedOn: on) }
            .onChange(of: workoutReviewReminder) { _, on in reminderChanged(turnedOn: on) }
            .onChange(of: practiceReminder) { _, on in reminderChanged(turnedOn: on) }
        }
    }

    /// Optional: the Coach's voice and, for someone with an Anthropic API
    /// key, the AI behind it. Continue with nothing touched keeps AI off.
    private var coachFields: some View {
        Group {
            Section {
                Text("Optional. Workouts, plans and quotes are built in. With your own Anthropic API key, the Coach writes them from your data.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Picker("Motivation style", selection: $coachStyle) {
                    ForEach(CoachStyleOption.all, id: \.id) { style in
                        Text(style.title).tag(style.id)
                    }
                }
                .accessibilityIdentifier("onboarding.coachStyle")
            } header: {
                Text("Coach")
            } footer: {
                Text("The tone of insights and quotes.")
            }
            Section {
                // Asks first: nothing goes to Anthropic until it is allowed.
                AIConsentSettingsRow()
                HStack {
                    Text("API key")
                    Spacer()
                    Text(hasAPIKey ? "Set" : "Not set")
                        .font(.caption)
                        .foregroundStyle(hasAPIKey ? .green : .secondary)
                }
                Button {
                    showingKeyEntry = true
                } label: {
                    Label(hasAPIKey ? "Update API key" : "Set API key", systemImage: "key.fill")
                }
                .accessibilityIdentifier("onboarding.apiKey")
                AIModelPicker(modelID: $coachModel)
                AIBudgetPicker(tokens: $coachDailyTokens, modelID: coachModel)
            } header: {
                Text("AI")
            } footer: {
                Text("AI needs both sharing turned on and a key. Everything here is also in Settings > Coach and AI.")
            }
        }
    }

    /// Optional: the system permission sheet on tap, nothing on skip.
    private var healthFields: some View {
        Section {
            Label("Bring in sleep, steps and workouts from Apple Health, and save the workouts you log here to it.",
                  systemImage: "heart.text.square")
                .font(.subheadline)
            Text("Optional. The app works fully without it, and you can connect later from Today.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if HKHealthStore.isHealthDataAvailable() {
                Button {
                    Task { await connectHealth() }
                } label: {
                    HStack {
                        Label("Connect Apple Health", systemImage: "heart.fill")
                        Spacer()
                        if connectingHealth { ProgressView() }
                    }
                    .frame(minHeight: 44)
                }
                .disabled(connectingHealth)
                .accessibilityIdentifier("onboarding.connectHealth")
            } else {
                Text("Apple Health is not available on this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let healthStatus {
                Text(healthStatus)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("onboarding.healthStatus")
            }
        }
    }

    private func numberField(_ title: String, placeholder: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .keyboardType(.decimalPad)
                .frame(minHeight: 44)
                .focused($editingField, equals: id)
                .accessibilityLabel(title)
                .accessibilityIdentifier("onboarding.\(id)")
        }
        .contentShape(Rectangle())
        .onTapGesture { editingField = id }
        .accessibilityElement(children: .contain)
    }

    private func prepare() {
        guard !prepared else { return }
        let profile = ProfileService.currentOrCreate(modelContext: modelContext)
        anchors = ScheduleAnchorDraft.from(profile: profile)
        coachStyle = profile.motivationStyle
        coachDailyTokens = profile.dailyTokenBudget
        if rerun {
            draft = QuickProfileDraft(profile: profile)
            loadedDraft = draft
            fastingPlan = FastingPlan.read(from: profile)
            loadedFastingPlan = fastingPlan
            loadedAnchors = anchors
            coachModel = profile.anthropicModel
        }
        refreshKeyStatus()
        prepared = true
    }

    private func refreshKeyStatus() {
        // try? justified - a key that cannot be read shows as not set, and
        // the row's button sets one.
        hasAPIKey = ((try? KeychainService.shared.getApiKey()) ?? "").isEmpty == false
    }

    /// Leaves a second run without saving its answers. The reminder
    /// switches, sharing and the key apply as they are changed, like their
    /// rows in Settings, so the reminders are scheduled to match.
    private func cancelRerun() {
        Task { await HabitReminderInstaller.refresh(context: modelContext) }
        dismiss()
    }

    /// The first switch turned on asks iOS for notification access. The
    /// reminders themselves are scheduled when setup finishes.
    private func reminderChanged(turnedOn: Bool) {
        guard turnedOn else { return }
        Task {
            do {
                _ = try await NotificationService.shared.register()
                let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                reminderNote = status == .authorized || status == .provisional
                    ? nil
                    : String(localized: "Notifications are off for this app. Allow them in iOS Settings and the reminders you chose will start.")
            } catch {
                reminderNote = String(localized: "Notifications could not be turned on: \(error.localizedDescription)")
            }
        }
    }

    /// Asks for Health access. Any answer, or an error, leaves setup free to
    /// finish: Health is optional and Today offers it again.
    private func connectHealth() async {
        connectingHealth = true
        defer { connectingHealth = false }
        do {
            _ = try await LiveHealthKitService.shared.requestAuthorization()
            healthStatus = "Thanks. You can change Health access any time in the Health app."
        } catch {
            healthStatus = "Apple Health did not connect. You can try again later from Today."
        }
    }

    /// Checks only the step being left; the last step saves everything.
    private func advance() {
        editingField = nil
        errorMessage = nil
        if step == 0, let issue = draft.bodyIssue {
            bodyHint = issue.localizedDescription
            return
        }
        bodyHint = nil
        if step < Self.stepCount - 1 {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { step += 1 }
            return
        }
        guard let profile = profiles.first else { return }
        // The body fields can only be wrong here if they were edited and
        // left through Back; send the person to them with the hint.
        if let issue = draft.bodyIssue {
            bodyHint = issue.localizedDescription
            step = 0
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            if rerun {
                try saveRerun(to: profile)
            } else {
                fastingPlan.write(to: profile)
                // Saved by completeQuickSetup, in the same save as the rest.
                if anchors.isValid { anchors.writeTo(profile: profile) }
                writeCoachChoices(to: profile)
                try ProfileService.completeQuickSetup(draft, profile: profile, modelContext: modelContext)
            }
            // Schedules the reminders chosen above; does nothing when none is on.
            Task { await HabitReminderInstaller.refresh(context: modelContext) }
            if rerun {
                // Today and the mascot rederive from the saved answers.
                NotificationCenter.default.post(name: .userStateChanged, object: nil)
                dismiss()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// A second run writes only what was changed on its steps, then saves
    /// once through `updateFromSetup`.
    private func saveRerun(to profile: UserProfile) throws {
        if fastingPlan != loadedFastingPlan { fastingPlan.write(to: profile) }
        if anchors.isValid, let loadedAnchors,
           anchors.wakeDate != loadedAnchors.wakeDate || anchors.bedtimeDate != loadedAnchors.bedtimeDate {
            anchors.writeTo(profile: profile)
        }
        writeCoachChoices(to: profile)
        try ProfileService.updateFromSetup(draft, baseline: loadedDraft, profile: profile, modelContext: modelContext)
    }

    /// The Coach and AI step's choices, saved with the rest. A value that
    /// was not changed is not rewritten.
    private func writeCoachChoices(to profile: UserProfile) {
        if profile.motivationStyle != coachStyle { profile.motivationStyle = coachStyle }
        if profile.anthropicModel != coachModel { profile.anthropicModel = coachModel }
        if profile.dailyTokenBudget != coachDailyTokens { profile.dailyTokenBudget = coachDailyTokens }
    }
}

#Preview {
    OnboardingView().modelContainer(PersistenceBootstrap.inMemory())
}

/// Local-only draft model for the onboarding anchors screen. Holds the
/// DatePicker bindings as `Date` values (DatePicker requires Date, not
/// HH:MM strings) and converts to/from the profile's HH:MM string fields
/// on flush. Living inside OnboardingView so other surfaces (Settings
/// anchor editor) build their own draft from the live profile rather than
/// inheriting a half-filled in-memory shape.
struct ScheduleAnchorDraft {
    var wakeDate: Date
    var bedtimeDate: Date
    /// Off means no school run: the drop-off and pickup pickers are hidden
    /// and both anchors save as empty strings.
    var hasSchoolRun: Bool
    var kidDropDate: Date
    var kidPickupDate: Date
    var learningStartDate: Date
    var preferredTrainingTimeOfDay: TimeOfDayPreference
    /// Wall-clock training start, used when the preference is `.custom`.
    var trainingStartDate: Date

    init(wakeHHMM: String = "06:00",
         bedtimeHHMM: String = "22:00",
         kidDropHHMM: String = "",
         kidPickupHHMM: String = "",
         learningStartHHMM: String = "19:00",
         preferredTrainingTimeOfDay: TimeOfDayPreference = .evening,
         trainingWindowStartHHMM: String = "18:00") {
        self.wakeDate = Self.todayAt(hhmm: wakeHHMM) ?? Self.todayAt(hour: 6, minute: 0)
        self.bedtimeDate = Self.todayAt(hhmm: bedtimeHHMM) ?? Self.todayAt(hour: 22, minute: 0)
        let drop = Self.todayAt(hhmm: kidDropHHMM)
        let pickup = Self.todayAt(hhmm: kidPickupHHMM)
        self.hasSchoolRun = drop != nil && pickup != nil
        self.kidDropDate = drop ?? Self.todayAt(hour: 9, minute: 0)
        self.kidPickupDate = pickup ?? Self.todayAt(hour: 15, minute: 0)
        self.learningStartDate = Self.todayAt(hhmm: learningStartHHMM) ?? Self.todayAt(hour: 19, minute: 0)
        self.preferredTrainingTimeOfDay = preferredTrainingTimeOfDay
        self.trainingStartDate = Self.todayAt(hhmm: trainingWindowStartHHMM) ?? Self.todayAt(hour: 18, minute: 0)
    }

    /// Validity gate for the Save button: wake strictly before bedtime and,
    /// with a school run, drop-off strictly before pickup. Equal times count
    /// as invalid (same anchor for both events is a configuration error).
    var isValid: Bool { validationMessage == nil }

    /// Why Save is off, in plain words, or nil when the anchors are fine.
    /// Times compare as minutes after midnight, whatever day the picker's
    /// date holds. A bedtime after midnight is refused on purpose: the
    /// schedule planner and validator place the evening between wake and
    /// bedtime on one day, so a 00:30 bedtime would put evening blocks in
    /// the early morning.
    var validationMessage: String? {
        let wake = Self.minutesAfterMidnight(wakeDate)
        let bed = Self.minutesAfterMidnight(bedtimeDate)
        if bed == wake {
            return String(localized: "Wake time and bedtime can't be the same.")
        }
        if bed < wake {
            return String(localized: "Bedtime has to be later than wake time on the same day, by 11:59 PM. Bedtimes after midnight aren't supported yet.")
        }
        if hasSchoolRun, Self.minutesAfterMidnight(kidDropDate) >= Self.minutesAfterMidnight(kidPickupDate) {
            return String(localized: "Drop-off has to be before pickup.")
        }
        return nil
    }

    private static func minutesAfterMidnight(_ date: Date) -> Int {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    /// Flushes draft values into the profile's HH:MM string fields and
    /// preferred-training-window picker. Idempotent: writing twice with
    /// the same draft produces the same profile state.
    func writeTo(profile: UserProfile) {
        profile.wakeHHMM = Self.hhmm(wakeDate)
        profile.bedtimeHHMM = Self.hhmm(bedtimeDate)
        profile.kidDropoffHHMM = hasSchoolRun ? Self.hhmm(kidDropDate) : ""
        profile.kidPickupHHMM = hasSchoolRun ? Self.hhmm(kidPickupDate) : ""
        profile.learningWindowStartHHMM = Self.hhmm(learningStartDate)
        profile.preferredTrainingTimeOfDay = preferredTrainingTimeOfDay
        profile.trainingWindowStartHHMM = Self.hhmm(trainingStartDate)
    }

    /// Inverse of `writeTo`: builds a draft seeded from the profile's
    /// current anchor fields. Used by the Settings anchor editor.
    static func from(profile: UserProfile) -> ScheduleAnchorDraft {
        ScheduleAnchorDraft(
            wakeHHMM: profile.wakeHHMM,
            bedtimeHHMM: profile.bedtimeHHMM,
            kidDropHHMM: profile.kidDropoffHHMM,
            kidPickupHHMM: profile.kidPickupHHMM,
            learningStartHHMM: profile.learningWindowStartHHMM,
            preferredTrainingTimeOfDay: profile.preferredTrainingTimeOfDay,
            trainingWindowStartHHMM: profile.trainingWindowStartHHMM
        )
    }

    private static func todayAt(hour: Int, minute: Int) -> Date {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components) ?? Date()
    }

    private static func todayAt(hhmm: String) -> Date? {
        let parts = hhmm.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]),
              let m = Int(parts[1]),
              (0..<24).contains(h),
              (0..<60).contains(m) else { return nil }
        return todayAt(hour: h, minute: m)
    }

    private static func hhmm(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }
}

/// The keyboard's Done button, used by setup and Settings. Attach it once per
/// screen: every keyboard toolbar item in a screen shows together. On iOS 27 a flexible space in the keyboard
/// toolbar (a `Spacer` in a group, or a flexible `ToolbarSpacer`) is laid out
/// with a non-finite width ("Invalid frame dimension (negative or
/// non-finite)"), so from iOS 26 the button stands alone and the system
/// places it.
struct KeyboardDoneToolbar: ViewModifier {
    let done: () -> Void

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.toolbar {
                ToolbarItem(placement: .keyboard) {
                    Button("Done", action: done)
                }
            }
        } else {
            content.toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done", action: done)
                }
            }
        }
    }
}
