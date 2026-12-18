import SwiftUI
import SwiftData

/// Profile, body, time zone, quiet hours, fasting, hydration and goals.
extension SettingsView {

    @ViewBuilder
    func profileSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        Section("Profile") {
            LabeledContent("Name") {
                TextField("Name", text: $profile.name)
                    .multilineTextAlignment(.trailing)
            }
            Picker("Units", selection: $profile.usesMetric) {
                Text("ft / lb / oz").tag(false)
                Text("cm / kg / mL").tag(true)
            }
            .accessibilityIdentifier("settings.units")
        }
    }

    @ViewBuilder
    func bodySection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        Section {
            BodyInfoForm(
                dob: $profile.dob,
                sex: $profile.sex,
                heightInches: $profile.heightInches,
                weightLbs: $profile.weightLbs,
                usesMetric: profile.usesMetric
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
    }

    @ViewBuilder
    func timeZoneSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        Section("Time zone") {
            LabeledContent("Time zone", value: TimeZone.current.identifier)
            Text("Days, streaks and reminders follow your iPhone's time zone, so they stay in step with the clock when you travel.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    func quietHoursSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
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
    }

    @ViewBuilder
    func fastingSection(profile: UserProfile) -> some View {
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
    }

    @ViewBuilder
    func hydrationSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        Section {
            HydrationGoalRow(profile: profile)
            LabeledContent(profile.usesMetric ? "Bottle size (mL)" : "Bottle size (oz)") {
                TextField(profile.usesMetric ? "750" : "32", value: Binding(
                    get: { Double(WaterUnits.value(profile.bottleSizeOz, metric: profile.usesMetric)) },
                    set: { profile.bottleSizeOz = WaterUnits.ounces(fromDisplay: $0, metric: profile.usesMetric) }
                ), format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
            }
            if !profile.usesMetric {
                LabeledContent("Quick-pick presets (oz)") {
                    TextField("4,8,12,16,20,24,32", text: $profile.hydrationQuickPicksOzCSV)
                        .multilineTextAlignment(.trailing)
                        .autocapitalization(.none)
                }
            }
        } header: {
            Text("Hydration")
        } footer: {
            Text(profile.usesMetric
                 ? "Quick log offers common glass and bottle sizes in millilitres."
                 : "Quick log offers these amounts.")
        }
    }

    @ViewBuilder
    func goalsSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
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
    }
}

/// The daily water goal: the suggested number (about 35 mL per kg of body
/// weight) or the person's own. Typed in the person's unit, stored in ounces
/// in profile metadata. Profiles from before quick setup show their bundled
/// weekday table until they type a number. Training still raises a day.
private struct HydrationGoalRow: View {
    @Environment(\.modelContext) private var modelContext
    let profile: UserProfile
    @State private var text = ""
    @State private var loaded = false
    @FocusState private var focused: Bool

    private var metric: Bool { profile.usesMetric }
    private var custom: Double? { profile.metadata(HydrationGoal.customDailyOzKey, as: Double.self) }
    private var suggestedOz: Double? { HydrationGoal.bodyWeightOz(weightLbs: profile.weightLbs) }

    var body: some View {
        LabeledContent(metric ? "Daily goal (mL)" : "Daily goal (oz)") {
            TextField(suggestedOz.map { "\(WaterUnits.value($0, metric: metric))" } ?? "", text: $text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
                .accessibilityIdentifier("settings.hydrationGoal")
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let custom { text = "\(WaterUnits.value(custom, metric: metric))" }
        }
        Text(caption)
            .font(.caption)
            .foregroundStyle(.secondary)
        if custom != nil {
            Button("Use the suggested goal") {
                profile.setMetadata(HydrationGoal.customDailyOzKey, value: Double?.none)
                text = ""
                modelContext.saveOrLog()
            }
        }
    }

    private var caption: String {
        let suggestion = suggestedOz.map { "Suggested from your weight: \(WaterUnits.text($0, metric: metric))." } ?? ""
        if custom != nil { return "Your own goal. \(suggestion) Workouts add to it on the day." }
        if HydrationGoal.dailyOz(for: profile) != nil {
            return "\(suggestion) Type your own number to change it. Workouts add to it on the day."
        }
        return "Following your weekday table. Type a number to set your own daily goal."
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let typed = QuickProfileDraft.number(trimmed) else {
            if let custom { text = "\(WaterUnits.value(custom, metric: metric))" }
            return
        }
        let ounces = WaterUnits.ounces(fromDisplay: typed, metric: metric)
        guard HydrationGoal.customRangeOz.contains(ounces) else {
            text = custom.map { "\(WaterUnits.value($0, metric: metric))" } ?? ""
            return
        }
        profile.setMetadata(HydrationGoal.customDailyOzKey, value: ounces)
        modelContext.saveOrLog()
    }
}
