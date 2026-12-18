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
    }

    @ViewBuilder
    func timeZoneSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        Section("Time zone") {
            LabeledContent("IANA identifier", value: profile.timezone)
            Toggle("Travel mode: follow device", isOn: $profile.travelModeFollowsDevice)
            Text("When on, day boundaries follow the device's time zone instead of your pinned profile time zone.")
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
