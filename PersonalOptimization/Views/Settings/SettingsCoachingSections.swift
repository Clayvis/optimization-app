import SwiftUI
import SwiftData

/// Links, mascot, coaching, training and streak grace.
extension SettingsView {

    @ViewBuilder
    func linksSection(profile: UserProfile) -> some View {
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
    }

    @ViewBuilder
    func mascotSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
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
    }

    /// Sounds and vibration for the app's own feedback. Reminders are
    /// notifications, so their sound follows iOS Settings instead.
    var feedbackSection: some View {
        Section {
            Toggle("Sounds", isOn: $soundsEnabled)
                .accessibilityIdentifier("settings.sounds")
                // Turning sounds on plays one, so the switch is heard to work.
                .onChange(of: soundsEnabled) { _, isOn in
                    if isOn { SoundPlayer.shared.play(.log) }
                }
            Toggle("Vibration", isOn: $hapticsEnabled)
                .accessibilityIdentifier("settings.haptics")
        } header: {
            Text("Sounds and vibration")
        } footer: {
            Text("A short sound and a tap when you log something, finish a session or reach a milestone. Sounds follow the ring switch and play alongside your music. Reminder sounds are set in iOS Settings, under Notifications.")
        }
    }

    @ViewBuilder
    func coachingSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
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
                .focused($focusedField, equals: .customStyle)
            }
            Toggle("AI-generated quotes", isOn: $profile.aiQuotesEnabled)
        }
    }

    /// Workout goals and the activities on offer. The weekly goal and the
    /// session time are the values Today's workout card edits, written to
    /// the same stores.
    @ViewBuilder
    func trainingSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        Section {
            let weeklyGoal = WeeklyWorkoutGoal.current(profile: profile)
            let weeklyGoalTitle: String = weeklyGoal == 1
                ? "Weekly goal: 1 workout day"
                : "Weekly goal: \(weeklyGoal) workout days"
            Stepper(weeklyGoalTitle,
                    value: Binding(
                        get: { WeeklyWorkoutGoal.current(profile: profile) },
                        set: {
                            WeeklyWorkoutGoal.set($0, on: profile)
                            modelContext.saveOrLog()
                        }
                    ),
                    in: WeeklyWorkoutGoal.range)
                .accessibilityIdentifier("settings.weeklyGoal")
            Picker("Time for a session", selection: Binding(
                get: { sessionMinutes(profile: profile) },
                set: {
                    profile.setMetadata(WorkoutPlanningContext.timeBudgetKey, value: $0)
                    modelContext.saveOrLog()
                    localSessionMinutes = $0
                }
            )) {
                ForEach(sessionMinuteOptions(profile: profile), id: \.self) { minutes in
                    Text("\(minutes) min").tag(minutes)
                }
            }
            .accessibilityIdentifier("settings.sessionMinutes")
            NavigationLink {
                CustomActivitiesSettingsView()
            } label: {
                Label("Activities (running, HIIT, yoga…)", systemImage: "figure.run")
            }
            Toggle("Achilles check-in after basketball", isOn: $profile.achillesCheckInEnabled)
        } header: {
            Text("Training")
        } footer: {
            Text("Today's workout is built to fit the session time. Today's workout card changes the same two values.")
        }
    }

    /// The session time on the profile, or this iPhone's older stored value.
    private func sessionMinutes(profile: UserProfile) -> Int {
        max(1, profile.metadata(WorkoutPlanningContext.timeBudgetKey, as: Int.self) ?? localSessionMinutes)
    }

    /// The standard choices, plus an older choice until the person picks again.
    private func sessionMinuteOptions(profile: UserProfile) -> [Int] {
        let options = WorkoutPlanningContext.timeBudgetOptions
        let current = sessionMinutes(profile: profile)
        return options.contains(current) ? options : (options + [current]).sorted()
    }

    @ViewBuilder
    func graceModeSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        let now = Date()
        let sickActive = (profile.sickDayActiveUntil ?? .distantPast) >= now
        let travelActive = (profile.travelModeActiveUntil ?? .distantPast) >= now

        Section {
            Toggle("Sick today", isOn: Binding(
                get: { sickActive },
                set: { newValue in
                    if newValue {
                        do {
                            try StreakService(modelContext: modelContext).activateSickDay()
                            graceFeedback = IdentityCopy.sickBanner
                        } catch {
                            graceFeedback = "Couldn't mark today as a sick day: \(error.localizedDescription)"
                        }
                    } else {
                        profile.sickDayActiveUntil = nil
                        modelContext.saveOrLog()
                        // The banner said today is covered; it no longer is.
                        if graceFeedback == IdentityCopy.sickBanner { graceFeedback = nil }
                    }
                }
            ))
            .appHaptic(.selection, trigger: sickActive)

            HStack {
                Text("Travel mode")
                Spacer()
                if travelActive {
                    Button("End travel mode", role: .destructive) {
                        try? StreakService(modelContext: modelContext).deactivateTravelMode()  // MARK: try? justified - best-effort; failure logged inside the called function.
                        if graceFeedback == IdentityCopy.travelBanner { graceFeedback = nil }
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
                .appHaptic(.success, trigger: travelActive)
            }

            if let feedback = graceFeedback {
                Text(feedback).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Streak grace")
        } footer: {
            if travelActive, let until = profile.travelModeActiveUntil {
                Text("Sick day covers today. Travel mode is on through \(until.formatted(date: .abbreviated, time: .omitted)). Streaks are preserved through ledger entries; nothing fakes a workout.")
            } else {
                let span = travelDays == 1 ? "today" : "\(travelDays) days, starting today"
                Text("Sick day covers today. Travel mode covers \(span). Streaks are preserved through ledger entries; nothing fakes a workout.")
            }
        }
    }

    /// Pre-populated mailto: URL for the 30-day TestFlight feedback loop.
    /// Subject + body templated so both Clay and his wife send structured
    /// notes. No infrastructure, no SDKs, no analytics, just email.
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
        components.path = AppLinks.supportEmail
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body)
        ]
        return components.url
    }
}
