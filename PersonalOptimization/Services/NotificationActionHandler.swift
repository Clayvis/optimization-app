import Foundation
import UserNotifications
import SwiftData
import os

/// Handles user interactions with delivered notifications. Wired as the
/// UNUserNotificationCenterDelegate during app launch. Routes hydration
/// action buttons (8 / 16 / 24 / 32 oz, Skip) into HydrationService.
/// Fast / learning categories currently route through the default tap so
/// the app opens; quick actions can be added later without changing the
/// handler shape.
@MainActor
final class NotificationActionHandler: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = NotificationActionHandler()

    private let logger = Logger.app
    private var modelContainer: ModelContainer?
    /// A tap that arrives before RootView is listening (cold launch) waits
    /// here; RootView takes it on appear.
    private var pendingRoute: String?

    func takePendingRoute() -> String? {
        defer { pendingRoute = nil }
        return pendingRoute
    }

    func attach(to center: UNUserNotificationCenter = .current(), modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        center.delegate = self
    }

    // MARK: - UNUserNotificationCenterDelegate

    /// Show alerts while foregrounded so the user sees the same banner they
    /// would on the lock screen. Sound stays off in foreground to avoid
    /// double-trigger with any in-app feedback haptic.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .badge]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let actionId = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        let route = response.notification.request.content.userInfo[NotificationIdentifier.routeKey] as? String
        await MainActor.run {
            handle(actionId: actionId, category: category, route: route)
        }
    }

    /// Pure routing logic, exposed for tests so they don't need to construct
    /// the un-constructible UNNotificationResponse.
    func handle(actionId: String, category: String, route: String? = nil) {
        logger.info("Notification action category=\(category, privacy: .public) action=\(actionId, privacy: .public)")
        // A plain tap on a reminder opens its screen (fast, water, today).
        if actionId == UNNotificationDefaultActionIdentifier, let route {
            pendingRoute = route
            NotificationCenter.default.post(name: .openAppRoute, object: route)
        }
        guard let container = modelContainer else {
            logger.warning("Notification action received but no model container attached")
            return
        }
        let context = container.mainContext

        switch category {
        case NotificationIdentifier.hydrationCategory,
             NotificationIdentifier.reminderFastEndCategory,
             NotificationIdentifier.reminderWaterCategory:
            handleHydrationAction(actionId, context: context)
        case NotificationIdentifier.fastStartCategory,
             NotificationIdentifier.fastEndCategory,
             NotificationIdentifier.learningCategory:
            // Default tap opens the app. No quick actions defined for
            // these categories yet.
            break
        case ForgottenWorkoutReminder.category:
            handleForgottenWorkoutAction(actionId)
        default:
            break
        }
    }

    /// "Still working out?": Keep going asks again later; Finish it opens
    /// Train, where the In progress banner finishes the workout.
    private func handleForgottenWorkoutAction(_ actionId: String) {
        switch actionId {
        case ForgottenWorkoutReminder.keepAction:
            ForgottenWorkoutReminder.keepGoing()
        case ForgottenWorkoutReminder.finishAction:
            pendingRoute = ForgottenWorkoutReminder.route
            NotificationCenter.default.post(name: .openAppRoute, object: ForgottenWorkoutReminder.route)
        default:
            break
        }
    }

    private func handleHydrationAction(_ actionId: String, context: ModelContext) {
        let oz: Double
        switch actionId {
        case NotificationIdentifier.actionLog8oz: oz = 8
        case NotificationIdentifier.actionLog16oz: oz = 16
        case NotificationIdentifier.actionLog24oz: oz = 24
        case NotificationIdentifier.actionLog32oz: oz = 32
        case NotificationIdentifier.actionSkip:
            logger.info("Hydration reminder dismissed via Skip")
            return
        default:
            return
        }
        // MARK: - try? justified because ScheduleConfig is a bundled resource;
        // a parse failure leaves `targets` nil and HydrationService still
        // logs the entry against today's DailyLog using its built-in defaults.
        let targets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz.followingSchedule(modelContext: context)  // MARK: try? justified - best-effort decode/fetch; nil result is acceptable.
        let service = HydrationService(modelContext: context, targets: targets ?? .placeholder)
        do {
            _ = try service.logBottle(oz: oz)
            NotificationCenter.default.post(name: .userStateChanged, object: nil)
            logger.info("Logged \(Int(oz), privacy: .public) oz via notification action")
        } catch {
            logger.warning("Hydration quick-log failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
