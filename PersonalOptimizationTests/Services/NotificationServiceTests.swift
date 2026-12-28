import XCTest
import UserNotifications
@testable import PersonalOptimization

// MARK: - Service tests with fake center

final class FakeNotificationCenter: NotificationCenterProtocol, @unchecked Sendable {
    // Overlapping workout reminder tasks can add and cancel requests concurrently.
    private let requestLock = NSLock()
    private var requests: [UNNotificationRequest] = []
    var addedRequests: [UNNotificationRequest] { requestLock.withLock { requests } }
    var registeredCategories: Set<UNNotificationCategory> = []
    var authorizationRequestCount = 0
    var grantAuthorization = true

    func requestAuthorization(options: UNAuthorizationOptions) async throws -> Bool {
        authorizationRequestCount += 1
        return grantAuthorization
    }

    func add(_ request: sending UNNotificationRequest) async throws {
        requestLock.withLock { requests.append(request) }
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        registeredCategories = categories
    }

    func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        requestLock.withLock { requests.removeAll { identifiers.contains($0.identifier) } }
    }

    func pendingNotificationRequests() async -> [UNNotificationRequest] {
        addedRequests
    }
}

@MainActor
final class NotificationServiceTests: XCTestCase {
    private var fake: FakeNotificationCenter!
    private var service: NotificationService!
    private let jst = TimeZone(identifier: "Asia/Tokyo")!

    override func setUp() async throws {
        try await super.setUp()
        fake = FakeNotificationCenter()
        service = NotificationService(center: fake)
    }

    override func tearDown() async throws {
        service = nil
        fake = nil
        try await super.tearDown()
    }

    func test_register_isIdempotent() async throws {
        try await service.register()
        try await service.register()
        try await service.register()
        XCTAssertEqual(fake.authorizationRequestCount, 1)
    }

    func test_register_setsAllCategories() async throws {
        try await service.register()
        let ids = Set(fake.registeredCategories.map { $0.identifier })
        XCTAssertEqual(ids, [
            NotificationIdentifier.fastStartCategory,
            NotificationIdentifier.fastEndCategory,
            NotificationIdentifier.hydrationCategory,
            NotificationIdentifier.learningCategory,
            NotificationIdentifier.reminderFastStartCategory,
            NotificationIdentifier.reminderFastEndCategory,
            NotificationIdentifier.reminderWorkoutCategory,
            NotificationIdentifier.reminderWaterCategory,
            NotificationIdentifier.reminderPracticeCategory,
            ForgottenWorkoutReminder.category
        ])
    }

    func test_reminderWaterCarriesTheWaterButtons() async throws {
        try await service.register()
        let water = fake.registeredCategories.first { $0.identifier == NotificationIdentifier.reminderWaterCategory }
        XCTAssertEqual(water?.actions.map(\.identifier), [
            NotificationIdentifier.actionLog8oz, NotificationIdentifier.actionLog16oz,
            NotificationIdentifier.actionLog24oz, NotificationIdentifier.actionLog32oz,
            NotificationIdentifier.actionSkip
        ])
    }

    // The new reminders use their own categories, so the cleanup of the old
    // habit reminders (categories "hydration" and "learning") leaves them be.
    func test_waterAndPracticeRemindersSurviveTheOldReminderCleanup() async throws {
        let water = HabitReminderPlan.Reminder(kind: .waterCheck, fireDate: jstDate(2026, 5, 5, 14, 0),
                                               title: "t", body: "b", route: "water")
        let practice = HabitReminderPlan.Reminder(kind: .practice, fireDate: jstDate(2026, 5, 5, 19, 0),
                                                  title: "t", body: "b", route: "dojo")
        await service.replaceHabitReminders([water, practice], timezone: jst)
        await service.cancelHabitReminders()
        let pending = await fake.pendingNotificationRequests()
        XCTAssertEqual(pending.map(\.identifier).sorted(),
                       ["reminder.practice.2026-05-05", "reminder.water.2026-05-05"])
        XCTAssertEqual(Set(pending.map(\.content.categoryIdentifier)),
                       [NotificationIdentifier.reminderWaterCategory, NotificationIdentifier.reminderPracticeCategory])
    }

    func test_reminderFastEndCarriesTheWaterButtons() async throws {
        try await service.register()
        let fastEnd = fake.registeredCategories.first { $0.identifier == NotificationIdentifier.reminderFastEndCategory }
        XCTAssertEqual(fastEnd?.actions.map(\.identifier), [
            NotificationIdentifier.actionLog8oz, NotificationIdentifier.actionLog16oz,
            NotificationIdentifier.actionLog24oz, NotificationIdentifier.actionLog32oz,
            NotificationIdentifier.actionSkip
        ])
    }

    // Reminders the user turned on are scheduled, and a refresh replaces them
    // instead of stacking.
    func test_replaceHabitRemindersAddsAndReplaces() async throws {
        let first = HabitReminderPlan.Reminder(kind: .fastStart, fireDate: jstDate(2026, 5, 4, 20, 0),
                                               title: "t", body: "b", route: "fast")
        let second = HabitReminderPlan.Reminder(kind: .workoutReview, fireDate: jstDate(2026, 5, 5, 7, 30),
                                                title: "t", body: "b", route: "today")
        await service.replaceHabitReminders([first, second], timezone: jst)
        await service.replaceHabitReminders([first], timezone: jst)
        let pending = await fake.pendingNotificationRequests()
        XCTAssertEqual(pending.map(\.identifier), ["reminder.fast.start.2026-05-04"])
        XCTAssertEqual(pending.first?.content.categoryIdentifier, NotificationIdentifier.reminderFastStartCategory)
        XCTAssertEqual(pending.first?.content.userInfo[NotificationIdentifier.routeKey] as? String, "fast")
        let trigger = pending.first?.trigger as? UNCalendarNotificationTrigger
        XCTAssertEqual(trigger?.dateComponents.hour, 20)
        XCTAssertEqual(trigger?.dateComponents.timeZone, jst)
    }

    func test_replaceHabitRemindersWithNothingClearsOnlyReminders() async throws {
        try await fake.add(Self.pendingRequest(id: "fast.start.2026-05-04",
                                               category: NotificationIdentifier.fastStartCategory))
        let reminder = HabitReminderPlan.Reminder(kind: .fastEnd, fireDate: jstDate(2026, 5, 5, 12, 0),
                                                  title: "t", body: "b", route: "water")
        await service.replaceHabitReminders([reminder], timezone: jst)
        await service.replaceHabitReminders([], timezone: jst)
        let pending = await fake.pendingNotificationRequests()
        XCTAssertEqual(pending.map(\.identifier), ["fast.start.2026-05-04"])
    }

    // The live-status cleanup of old habit reminders leaves these alone.
    func test_cancelHabitRemindersKeepsTurnedOnReminders() async throws {
        let reminder = HabitReminderPlan.Reminder(kind: .fastEnd, fireDate: jstDate(2026, 5, 5, 12, 0),
                                                  title: "t", body: "b", route: "water")
        await service.replaceHabitReminders([reminder], timezone: jst)
        await service.cancelHabitReminders()
        let pending = await fake.pendingNotificationRequests()
        XCTAssertEqual(pending.count, 1)
    }

    // Workout alerts go out right away.
    func test_postNowAddsAnImmediateWorkoutAlert() async {
        let nudge = WorkoutNudgePlan.Nudge(identifier: "nudge.workout.live.1", title: "t", body: "b", route: "train")
        await service.postNow(nudge)
        XCTAssertEqual(fake.addedRequests.map(\.identifier), ["nudge.workout.live.1"])
        XCTAssertNil(fake.addedRequests.first?.trigger)
        XCTAssertEqual(fake.addedRequests.first?.content.categoryIdentifier, WorkoutNudgePlan.category)
        XCTAssertEqual(fake.addedRequests.first?.content.userInfo[NotificationIdentifier.routeKey] as? String, "train")
    }

    private func jstDate(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        return cal.date(from: c)!
    }

    /// A pending request left over from the old habit reminders. Built in a
    /// nonisolated context and returned `sending`, like the service's own
    /// requests, so handing it to the fake center does not trip Swift 6 region
    /// isolation.
    nonisolated private static func pendingRequest(id: String, category: String) -> sending UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.categoryIdentifier = category
        return UNNotificationRequest(identifier: id, content: content, trigger: nil)
    }

    func test_liveStatusUpgradeClearsOldHabitReminders() async throws {
        try await fake.add(Self.pendingRequest(id: "learning.Japanese.2026-05-04.0900",
                                               category: NotificationIdentifier.learningCategory))
        await service.cancelHabitReminders()
        let pending = await fake.pendingNotificationRequests()
        XCTAssertTrue(pending.isEmpty)
    }

}
