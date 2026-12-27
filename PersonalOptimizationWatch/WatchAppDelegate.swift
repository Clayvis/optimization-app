import Foundation
import UserNotifications
import WatchKit

/// Brings back a workout watchOS kept running when the app was relaunched
/// mid-workout (after a crash or a system restart of the app), and answers
/// the "Still working out?" notification (`ForgottenWorkoutMonitor`).
@MainActor
final class WatchAppDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([ForgottenWorkoutMonitor.notificationCategory()])
    }

    func handleActiveWorkoutRecovery() {
        Task { @MainActor in
            await LiveWorkoutSessionService.shared.recoverActiveWorkout()
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// While the app is open the workout screen already shows the question,
    /// so that notification stays out of the way.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        if notification.request.content.categoryIdentifier == ForgottenWorkoutMonitor.category { return [] }
        return [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let category = response.notification.request.content.categoryIdentifier
        let action = response.actionIdentifier
        guard category == ForgottenWorkoutMonitor.category else { return }
        await MainActor.run {
            switch action {
            case ForgottenWorkoutMonitor.endAction:
                ForgottenWorkoutMonitor.shared.requestEnd()
            case ForgottenWorkoutMonitor.keepAction:
                ForgottenWorkoutMonitor.shared.keepGoing()
            default:
                // A plain tap opens the app, where the workout screen asks.
                break
            }
        }
    }
}
