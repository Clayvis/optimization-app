import SwiftUI
import UserNotifications

extension SettingsView {

    /// Opt-in reminders. They follow the Fast tab's schedule, the water log
    /// and the times set in Time anchors, and come alongside the Lock
    /// Screen status. First-time setup shows the same switches.
    @ViewBuilder
    func remindersSection(profile: UserProfile) -> some View {
        Section {
            // The one wake time the reminders use, edited in Time anchors so
            // the schedule and the reminders never disagree.
            NavigationLink {
                ScheduleAnchorEditorView()
            } label: {
                LabeledContent("Wake time", value: Self.clockText(profile.wakeHHMM))
            }
            .accessibilityHint(Text("Opens Time anchors, where the wake time is set"))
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
            Group {
                Toggle("Water check", isOn: $waterCheckReminder)
                    .accessibilityIdentifier("settings.reminder.water")
                    .accessibilityHint(Text("Halfway through your day, reminds you to drink when you're behind on water"))
                // One water nudge a day: with End of fast on, that one is it.
                if waterCheckReminder && fastEndReminder && FastingPlan.read(from: profile).enabled {
                    Text("While End of fast is on, that reminder is the day's water check.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Practice", isOn: $practiceReminder)
                    .accessibilityIdentifier("settings.reminder.practice")
                    .accessibilityHint(Text("Reminds you when your evening learning time starts, unless you already practiced"))
                if practiceReminder {
                    LabeledContent("Practice time", value: Self.clockText(profile.learningWindowStartHHMM))
                }
            }
            Toggle("Workout detection", isOn: $workoutDetection)
                .accessibilityHint(Text("Alerts you when your Watch shows a workout and nothing is open in the app, and when a Watch workout is saved"))
            if let reminderFeedback { Text(reminderFeedback).font(.caption) }
        } header: {
            Text("Reminders")
        } footer: {
            Text("Each reminder comes once a day at most, and not at all once the thing is logged. Fast reminders follow the Fast tab's schedule. The workout reminder counts from your wake time, and the water pace starts at it. The water check comes halfway between your wake time and your water cutoff, only when you're behind. Practice follows the evening learning time in Time anchors. Workout detection reads your Watch's exercise minutes from Health, so it can come a few minutes late.")
        }
        .disabled(requestingNotifications)
        .onChange(of: fastStartReminder) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: fastEndReminder) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: workoutReviewReminder) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: workoutDetection) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: waterCheckReminder) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: practiceReminder) { _, on in remindersChanged(turnedOn: on) }
        .onChange(of: workoutReviewMinutes) { _, _ in remindersChanged(turnedOn: false) }
        // Times saved in Time anchors move the reminders at once.
        .onChange(of: profile.wakeHHMM) { _, _ in remindersChanged(turnedOn: false) }
        .onChange(of: profile.bedtimeHHMM) { _, _ in remindersChanged(turnedOn: false) }
        .onChange(of: profile.learningWindowStartHHMM) { _, _ in remindersChanged(turnedOn: false) }
    }

    /// A stored "HH:MM" as the person's clock shows it ("6:30 AM"), or "Not
    /// set" when it does not read as a time.
    static func clockText(_ hhmm: String) -> String {
        guard let minutes = HabitReminderPlan.minutesAfterMidnight(hhmm),
              let date = Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60,
                                               second: 0, of: Date()) else {
            return String(localized: "Not set")
        }
        return date.formatted(date: .omitted, time: .shortened)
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
}
