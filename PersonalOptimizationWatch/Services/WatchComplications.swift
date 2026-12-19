import Foundation
import WidgetKit

/// Reloads the watch-face complications whose numbers a log on the watch
/// changes, so the face does not wait for its next scheduled refresh.
/// Kinds match the complications extension's `kind` strings.
@MainActor
enum WatchComplications {
    static let hydrationKind = "HydrationComplication"
    static let protocolGoalKind = "ProtocolGoalComplication"
    static let mascotKind = "MascotComplication"
    static let fastCountdownKind = "FastCountdownComplication"

    /// After water is logged: intake, today's goal count and the mascot.
    static func reloadAfterWaterLog() {
        reload([hydrationKind, protocolGoalKind, mascotKind])
    }

    /// After a workout is saved: today's goal count and the mascot (a
    /// basketball session can also log water).
    static func reloadAfterWorkout() {
        reload([hydrationKind, protocolGoalKind, mascotKind])
    }

    /// After a fast is ended on the watch: the countdown, today's goal count
    /// and the mascot.
    static func reloadAfterFastChange() {
        reload([fastCountdownKind, protocolGoalKind, mascotKind])
    }

    /// After practice minutes are logged: today's goal count and the mascot.
    static func reloadAfterLearningLog() {
        reload([protocolGoalKind, mascotKind])
    }

    /// After a snapshot from the phone is applied.
    static func reloadAfterSync() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func reload(_ kinds: [String]) {
        for kind in kinds {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
    }
}
