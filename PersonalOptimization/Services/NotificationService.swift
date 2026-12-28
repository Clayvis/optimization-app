import Foundation
import UserNotifications
import os

// MARK: - Identifiers

enum NotificationIdentifier {
    static let fastStartCategory = "fast.start"
    static let fastEndCategory = "fast.end"
    static let hydrationCategory = "hydration"
    static let learningCategory = "learning"
    // Reminders the user turns on in Settings (HabitReminderPlan). Separate
    // categories so the live-status cleanup of the old habit reminders never
    // removes them.
    static let reminderFastStartCategory = "reminder.fast.start"
    static let reminderFastEndCategory = "reminder.fast.end"
    static let reminderWorkoutCategory = "reminder.workout"
    static let reminderWaterCategory = "reminder.water"
    static let reminderPracticeCategory = "reminder.practice"
    static let routeKey = "route"

    static let actionLog8oz = "log_8oz"
    static let actionLog16oz = "log_16oz"
    static let actionLog24oz = "log_24oz"
    static let actionLog32oz = "log_32oz"
    static let actionSkip = "skip"
}

// MARK: - Center protocol (for test doubles)

protocol NotificationCenterProtocol: AnyObject, Sendable {
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    // `sending`: the @MainActor NotificationService methods build a
    // UNNotificationRequest locally and transfer it into the nonisolated center.
    // Without `sending`, Swift 6 region isolation reports "Sending 'request'
    // risks causing data races" (surfaced on the Xcode 26.5 Release archive,
    // exit code 65). The request is not used after the call, so the transfer is safe.
    func add(_ request: sending UNNotificationRequest) async throws
    func setNotificationCategories(_ categories: Set<UNNotificationCategory>)
    func removePendingNotificationRequests(withIdentifiers: [String])
    func pendingNotificationRequests() async -> [UNNotificationRequest]
}

final class LiveNotificationCenter: NotificationCenterProtocol, @unchecked Sendable {
    private let center = UNUserNotificationCenter.current()

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        try await center.requestAuthorization(options: options)
    }

    func add(_ request: sending UNNotificationRequest) async throws {
        try await center.add(request)
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        center.setNotificationCategories(categories)
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        await center.pendingNotificationRequests()
    }
}

// MARK: - Service

@MainActor
final class NotificationService {

    static let shared = NotificationService()

    private let center: NotificationCenterProtocol
    private let logger = Logger.app
    private var authorizationRequested = false

    init(center: NotificationCenterProtocol = LiveNotificationCenter()) {
        self.center = center
    }

    /// Idempotently requests authorization and registers notification categories.
    @discardableResult
    func register() async throws -> Bool {
        if authorizationRequested {
            return true
        }
        let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        authorizationRequested = true
        registerCategories()
        logger.info("Notification authorization granted=\(granted, privacy: .public)")
        return granted
    }

    private func registerCategories() {
        let log8 = UNNotificationAction(
            identifier: NotificationIdentifier.actionLog8oz,
            title: "8 oz",
            options: [.authenticationRequired]
        )
        let log16 = UNNotificationAction(
            identifier: NotificationIdentifier.actionLog16oz,
            title: "16 oz",
            options: [.authenticationRequired]
        )
        let log24 = UNNotificationAction(
            identifier: NotificationIdentifier.actionLog24oz,
            title: "24 oz",
            options: [.authenticationRequired]
        )
        let log32 = UNNotificationAction(
            identifier: NotificationIdentifier.actionLog32oz,
            title: "32 oz",
            options: [.authenticationRequired]
        )
        let skip = UNNotificationAction(
            identifier: NotificationIdentifier.actionSkip,
            title: "Skip",
            options: []
        )

        let hydration = UNNotificationCategory(
            identifier: NotificationIdentifier.hydrationCategory,
            actions: [log8, log16, log24, log32, skip],
            intentIdentifiers: [],
            options: []
        )

        let fastStart = UNNotificationCategory(
            identifier: NotificationIdentifier.fastStartCategory,
            actions: [],
            intentIdentifiers: [],
            options: []
        )

        let fastEnd = UNNotificationCategory(
            identifier: NotificationIdentifier.fastEndCategory,
            actions: [],
            intentIdentifiers: [],
            options: []
        )

        let learning = UNNotificationCategory(
            identifier: NotificationIdentifier.learningCategory,
            actions: [],
            intentIdentifiers: [],
            options: []
        )

        // Fast end asks for a water log, so it carries the same buttons.
        let reminderFastEnd = UNNotificationCategory(
            identifier: NotificationIdentifier.reminderFastEndCategory,
            actions: [log8, log16, log24, log32, skip],
            intentIdentifiers: [],
            options: []
        )
        let reminderFastStart = UNNotificationCategory(
            identifier: NotificationIdentifier.reminderFastStartCategory,
            actions: [],
            intentIdentifiers: [],
            options: []
        )
        let reminderWorkout = UNNotificationCategory(
            identifier: NotificationIdentifier.reminderWorkoutCategory,
            actions: [],
            intentIdentifiers: [],
            options: []
        )

        // The water check asks for a log too.
        let reminderWater = UNNotificationCategory(
            identifier: NotificationIdentifier.reminderWaterCategory,
            actions: [log8, log16, log24, log32, skip],
            intentIdentifiers: [],
            options: []
        )
        let reminderPractice = UNNotificationCategory(
            identifier: NotificationIdentifier.reminderPracticeCategory,
            actions: [],
            intentIdentifiers: [],
            options: []
        )

        // "Still working out?" for a workout left open on this iPhone. Finish
        // it opens Train (the In progress banner); Keep going asks later.
        let keepGoing = UNNotificationAction(
            identifier: ForgottenWorkoutReminder.keepAction,
            title: String(localized: "Keep going"),
            options: []
        )
        let finishIt = UNNotificationAction(
            identifier: ForgottenWorkoutReminder.finishAction,
            title: String(localized: "Finish it"),
            options: [.foreground]
        )
        let forgottenWorkout = UNNotificationCategory(
            identifier: ForgottenWorkoutReminder.category,
            actions: [finishIt, keepGoing],
            intentIdentifiers: [],
            options: []
        )

        center.setNotificationCategories([hydration, fastStart, fastEnd, learning,
                                          reminderFastStart, reminderFastEnd, reminderWorkout,
                                          reminderWater, reminderPractice, forgottenWorkout])
    }

    // MARK: - Request helpers

    /// Builds a calendar trigger that fires at `date`'s wall-clock time in the
    /// user's `timezone`, not the device's. Setting `comps.timeZone` makes
    /// UNCalendarNotificationTrigger interpret the components in that zone, so a
    /// JST user on a non-JST device still gets the reminder at the intended hour.
    nonisolated private static func trigger(for date: Date, timezone: TimeZone) -> UNCalendarNotificationTrigger {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        var comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        comps.timeZone = timezone
        return UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
    }

    /// Builds the notification request entirely in a nonisolated context and
    /// returns it `sending`, so the non-Sendable UNMutableNotificationContent /
    /// UNNotificationRequest are never merged into the @MainActor region.
    /// Handing the result to the nonisolated `center.add(_:)` then does not trip
    /// Swift 6 region isolation ("Sending 'request' risks causing data races",
    /// Xcode 26.5 Release archive, exit code 65). Inputs are all Sendable
    /// (String/Date/TimeZone), so nothing crosses the boundary tainted.
    nonisolated private static func makeRequest(
        id: String,
        title: String,
        body: String,
        category: String,
        fireDate: Date,
        timezone: TimeZone,
        route: String? = nil
    ) -> sending UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        content.sound = .default
        if let route { content.userInfo = [NotificationIdentifier.routeKey: route] }
        return UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: trigger(for: fireDate, timezone: timezone)
        )
    }

    // MARK: - Reminders the user turned on

    static func category(for kind: HabitReminderPlan.Kind) -> String {
        switch kind {
        case .fastStart: return NotificationIdentifier.reminderFastStartCategory
        case .fastEnd: return NotificationIdentifier.reminderFastEndCategory
        case .workoutReview: return NotificationIdentifier.reminderWorkoutCategory
        case .waterCheck: return NotificationIdentifier.reminderWaterCategory
        case .practice: return NotificationIdentifier.reminderPracticeCategory
        }
    }

    /// Replaces every pending "reminder." request with `reminders`. The user
    /// asked for these in Settings, and an empty list clears them when every
    /// switch is off.
    func replaceHabitReminders(_ reminders: [HabitReminderPlan.Reminder], timezone: TimeZone) async {
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter {
            $0.hasPrefix(HabitReminderPlan.identifierPrefix)
        })
        for reminder in reminders {
            let request = Self.makeRequest(
                id: reminder.identifier(timezone: timezone),
                title: reminder.title,
                body: reminder.body,
                category: Self.category(for: reminder.kind),
                fireDate: reminder.fireDate,
                timezone: timezone,
                route: reminder.route
            )
            do {
                try await center.add(request)
            } catch {
                logger.warning("Reminder add failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Posts a workout alert now. The user turned Workout detection on in
    /// Settings.
    func postNow(_ nudge: WorkoutNudgePlan.Nudge) async {
        let request = Self.makeImmediateRequest(id: nudge.identifier, title: nudge.title,
                                                body: nudge.body, route: nudge.route)
        do {
            try await center.add(request)
        } catch {
            logger.warning("Workout alert add failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Same as `makeRequest`, with no trigger so it is delivered right away.
    nonisolated private static func makeImmediateRequest(
        id: String,
        title: String,
        body: String,
        route: String
    ) -> sending UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = WorkoutNudgePlan.category
        content.sound = .default
        content.userInfo = [NotificationIdentifier.routeKey: route]
        return UNNotificationRequest(identifier: id, content: content, trigger: nil)
    }

    // MARK: - Still working out?

    /// Replaces the pending "Still working out?" questions (`identifiers`)
    /// with `questions`, for a workout left open on this iPhone.
    func replaceForgottenWorkoutQuestions(_ questions: [ForgottenWorkoutReminder.Question],
                                          removing identifiers: [String]) async {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        let timezone = UserCalendar.deviceCalendar().timeZone
        for question in questions {
            let request = Self.makeRequest(
                id: question.identifier,
                title: question.title,
                body: question.body,
                category: ForgottenWorkoutReminder.category,
                fireDate: question.fireDate,
                timezone: timezone,
                route: ForgottenWorkoutReminder.route
            )
            do {
                try await center.add(request)
            } catch {
                logger.warning("Still-working-out question add failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func cancelForgottenWorkoutQuestions(identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    /// Remove previously scheduled habit reminders after upgrading to status.
    func cancelHabitReminders() async {
        let requests = await center.pendingNotificationRequests()
        let categories = [NotificationIdentifier.learningCategory, NotificationIdentifier.hydrationCategory,
                          NotificationIdentifier.fastStartCategory, NotificationIdentifier.fastEndCategory]
        center.removePendingNotificationRequests(withIdentifiers: requests.filter {
            categories.contains($0.content.categoryIdentifier)
        }.map(\.identifier))
    }
}
