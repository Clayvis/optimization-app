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

    @ViewBuilder
    func trainingSection(profile: UserProfile) -> some View {
        @Bindable var profile = profile
        Section("Training") {
            Toggle("Achilles check-in after basketball", isOn: $profile.achillesCheckInEnabled)
            NavigationLink {
                CustomActivitiesSettingsView()
            } label: {
                Label("Activities (running, HIIT, yoga…)", systemImage: "figure.run")
            }
        }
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
            .sensoryFeedback(.selection, trigger: sickActive)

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
                .sensoryFeedback(.success, trigger: travelActive)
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
