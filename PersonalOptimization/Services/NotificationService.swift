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
    static let routeKey = "route"

    static let actionLog8oz = "log_8oz"
    static let actionLog16oz = "log_16oz"
    static let actionLog24oz = "log_24oz"
    static let actionLog32oz = "log_32oz"
    static let actionSkip = "skip"
}

// MARK: - Suppression rules

enum NotificationSuppressionRules {

    /// Returns true if a hydration ping at `time` should be suppressed.
    /// Pure function: sleep window check, hydration cutoff, morning intake bypass.
    /// Sleep window comes from UserProfile (defaults 22:00 -> 07:00 if not set)
    /// so users who shift their schedule don't get nagged at the wrong hours.
    /// Handles cross-midnight bands (start > end) and same-day bands alike.
    static func shouldSuppressHydration(
        at time: Date,
        timezone: TimeZone,
        morningIntakeOz: Double,
        cutoffTime: String = "21:00",
        sleepStartHHMM: String = "22:00",
        sleepEndHHMM: String = "07:00"
    ) -> Bool {
        let minutes = minutesFromMidnight(time, timezone: timezone)
        let sleepStart = parseTimeMinutes(sleepStartHHMM) ?? (22 * 60)
        let sleepEnd = parseTimeMinutes(sleepEndHHMM) ?? (7 * 60)

        if sleepStart > sleepEnd {
            if minutes >= sleepStart || minutes < sleepEnd { return true }
        } else {
            if minutes >= sleepStart && minutes < sleepEnd { return true }
        }

        // Hydration cutoff (default 21:00).
        if let cutoffMinutes = parseTimeMinutes(cutoffTime), minutes >= cutoffMinutes {
            return true
        }

        // Pre-10:00 with morning intake already logged: no need to nag.
        if minutes < 10 * 60 && morningIntakeOz >= 16 {
            return true
        }

        return false
    }

    private static func minutesFromMidnight(_ date: Date, timezone: TimeZone) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let comps = cal.dateComponents([.hour, .minute], from: date)
        return (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
    }

    private static func parseTimeMinutes(_ s: String) -> Int? {
        let parts = s.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        return h * 60 + m
    }
}

// MARK: - Center protocol (for test doubles)

protocol NotificationCenterProtocol: AnyObject, Sendable {
    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool
    // `sending`: the @MainActor NotificationService.schedule* methods build a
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

    static let shared = NotificationService(usesLiveStatus: true)

    private let usesLiveStatus: Bool
    private let center: NotificationCenterProtocol
    private let logger = Logger.app
    private var authorizationRequested = false

    init(center: NotificationCenterProtocol = LiveNotificationCenter(), usesLiveStatus: Bool = false) {
        self.usesLiveStatus = usesLiveStatus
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

        center.setNotificationCategories([hydration, fastStart, fastEnd, learning,
                                          reminderFastStart, reminderFastEnd, reminderWorkout])
    }

    // MARK: - Trigger + identifier helpers

    /// Local calendar-day key (yyyy-MM-dd) in the user's timezone. Used to build
    /// stable per-behavior-per-day identifiers so re-scheduling replaces rather
    /// than stacks (Design Principle 3: one nudge per behavior per day).
    private static func localDayKey(_ date: Date, timezone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Local time-of-day key (HHmm) in the user's timezone. Lets a behavior that
    /// legitimately fires multiple times a day (hydration) stay idempotent per slot.
    private static func localTimeKey(_ date: Date, timezone: TimeZone) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let c = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d%02d", c.hour ?? 0, c.minute ?? 0)
    }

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

    // MARK: - Scheduling

    @discardableResult
    func scheduleFastStart(at date: Date, label: String, timezone: TimeZone) async throws -> String {
        let id = "fast.start.\(Self.localDayKey(date, timezone: timezone))"
        // Cancel-before-schedule: stable behavior+day id makes re-scheduling
        // idempotent so launches/foregrounds never stack duplicate pings.
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let request = Self.makeRequest(
            id: id,
            title: IdentityCopy.Notification.fastStartTitle,
            body: IdentityCopy.Notification.fastStartBody(label: label),
            category: NotificationIdentifier.fastStartCategory,
            fireDate: date,
            timezone: timezone
        )
        if !usesLiveStatus { try await center.add(request) }
        return id
    }

    @discardableResult
    func scheduleFastEnd(at date: Date, label: String, timezone: TimeZone) async throws -> String {
        let id = "fast.end.\(Self.localDayKey(date, timezone: timezone))"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let request = Self.makeRequest(
            id: id,
            title: IdentityCopy.Notification.fastEndTitle,
            body: IdentityCopy.Notification.fastEndBody(label: label),
            category: NotificationIdentifier.fastEndCategory,
            fireDate: date,
            timezone: timezone
        )
        if !usesLiveStatus { try await center.add(request) }
        return id
    }

    /// Schedules a hydration reminder. Returns the request identifier or nil if suppressed.
    /// Sleep window defaults are 22:00 -> 07:00. Production callers should
    /// pass `profile.sleepWindowStartHHMM` + `profile.sleepWindowEndHHMM` so
    /// the suppression matches the user's actual sleep schedule.
    @discardableResult
    func scheduleHydrationReminder(
        at date: Date,
        progressOz: Double,
        targetMaxOz: Double,
        timezone: TimeZone,
        morningIntakeOz: Double,
        cutoffTime: String = "21:00",
        sleepStartHHMM: String = "22:00",
        sleepEndHHMM: String = "07:00"
    ) async throws -> String? {
        if NotificationSuppressionRules.shouldSuppressHydration(
            at: date, timezone: timezone, morningIntakeOz: morningIntakeOz,
            cutoffTime: cutoffTime, sleepStartHHMM: sleepStartHHMM, sleepEndHHMM: sleepEndHHMM
        ) {
            logger.info("Suppressed hydration reminder at \(date, privacy: .public)")
            return nil
        }

        // Per-slot id (day + HHmm) keeps multiple legitimate daily hydration
        // nudges idempotent: re-scheduling the same slot replaces it.
        let id = "hydration.\(Self.localDayKey(date, timezone: timezone)).\(Self.localTimeKey(date, timezone: timezone))"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let request = Self.makeRequest(
            id: id,
            title: IdentityCopy.Notification.hydrationTitle,
            body: IdentityCopy.Notification.hydrationBody(progressOz: progressOz, targetMaxOz: targetMaxOz),
            category: NotificationIdentifier.hydrationCategory,
            fireDate: date,
            timezone: timezone
        )
        if !usesLiveStatus { try await center.add(request) }
        return id
    }

    @discardableResult
    func scheduleLearningReminder(at date: Date,
                                  moduleName: String,
                                  targetMinutes: Int,
                                  timezone: TimeZone) async throws -> String {
        let id = "learning.\(moduleName).\(Self.localDayKey(date, timezone: timezone)).\(Self.localTimeKey(date, timezone: timezone))"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        let request = Self.makeRequest(
            id: id,
            title: IdentityCopy.Notification.learningTitle(moduleName: moduleName),
            body: IdentityCopy.Notification.learningBody(moduleName: moduleName, targetMinutes: targetMinutes),
            category: NotificationIdentifier.learningCategory,
            fireDate: date,
            timezone: timezone
        )
        if !usesLiveStatus { try await center.add(request) }
        return id
    }

    // MARK: - Reminders the user turned on

    static func category(for kind: HabitReminderPlan.Kind) -> String {
        switch kind {
        case .fastStart: return NotificationIdentifier.reminderFastStartCategory
        case .fastEnd: return NotificationIdentifier.reminderFastEndCategory
        case .workoutReview: return NotificationIdentifier.reminderWorkoutCategory
        }
    }

    /// Replaces every pending "reminder." request with `reminders`. Not gated
    /// by the live status: the user asked for these in Settings, and an empty
    /// list clears them when every switch is off.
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

    /// Posts a workout alert now. Not gated by the live status: the user
    /// turned Workout detection on in Settings.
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

    /// Remove previously scheduled habit reminders after upgrading to status.
    func cancelHabitReminders() async {
        let requests = await center.pendingNotificationRequests()
        let categories = [NotificationIdentifier.learningCategory, NotificationIdentifier.hydrationCategory,
                          NotificationIdentifier.fastStartCategory, NotificationIdentifier.fastEndCategory]
        center.removePendingNotificationRequests(withIdentifiers: requests.filter {
            categories.contains($0.content.categoryIdentifier)
        }.map(\.identifier))
    }

    func cancel(identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }
}
