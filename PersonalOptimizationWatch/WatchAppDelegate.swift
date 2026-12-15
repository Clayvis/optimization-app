import Foundation
import WatchKit

/// Brings back a workout watchOS kept running when the app was relaunched
/// mid-workout (after a crash or a system restart of the app).
@MainActor
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in
            await LiveWorkoutSessionService.shared.recoverActiveWorkout()
        }
    }
}
