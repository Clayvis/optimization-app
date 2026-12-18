import SwiftUI
import UserNotifications

extension SettingsView {

    @ViewBuilder
    /// Opt-in reminders. They follow the Fast tab's schedule, the water log
    /// and the wake time above, and come alongside the Lock Screen status.
    var remindersSection: some View {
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
}
