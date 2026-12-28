import XCTest
import UserNotifications
@testable import PersonalOptimization

@MainActor
final class ForgottenWorkoutReminderTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var fake: FakeNotificationCenter!
    private var service: NotificationService!

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "ForgottenWorkoutReminderTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        fake = FakeNotificationCenter()
        service = NotificationService(center: fake)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        service = nil
        fake = nil
        try await super.tearDown()
    }

    private func at(_ minutes: Double) -> Date {
        start.addingTimeInterval(minutes * 60)
    }

    private func minutesAfterStart(_ dates: [Date]) -> [Double] {
        dates.map { ($0.timeIntervalSince(start) / 60).rounded() }
    }

    func test_firstQuestionTwoHoursInThenFewerAndFewer() {
        let dates = ForgottenWorkoutReminder.fireDates(start: start, now: at(0), promptCount: 0)
        XCTAssertEqual(minutesAfterStart(dates), [120, 150, 210, 330])
    }

    func test_reopenedAfterTheLimitAsksSoon() {
        let dates = ForgottenWorkoutReminder.fireDates(start: start, now: at(600), promptCount: 0)
        XCTAssertEqual(minutesAfterStart(dates).first, 601)
    }

    func test_keepGoingStartsLater() {
        let dates = ForgottenWorkoutReminder.fireDates(start: start, now: at(125), promptCount: 1)
        XCTAssertEqual(minutesAfterStart(dates), [155, 215, 335, 575])
    }

    func test_plannedLongWorkoutWaits() {
        let dates = ForgottenWorkoutReminder.fireDates(start: start, now: at(0), promptCount: 0, plannedMinutes: 180)
        XCTAssertEqual(minutesAfterStart(dates).first, 270)
    }

    func test_questionsSayHowLongItHasRun() {
        let questions = ForgottenWorkoutReminder.questions(workoutTitle: "HIIT", start: start, now: at(0),
                                                           promptCount: 0, pirate: false)
        XCTAssertEqual(questions.count, ForgottenWorkoutReminder.chainLength)
        XCTAssertEqual(questions.first?.title, "Still working out?")
        XCTAssertEqual(questions.first?.body, "HIIT has run 2 hr. End it?")
        XCTAssertEqual(Set(questions.map(\.identifier)).count, questions.count)
    }

    func test_startStoresTheWorkoutAndReopeningLeavesItAlone() {
        let first = ForgottenWorkoutReminder.workoutStarted(title: "HIIT", start: start, now: at(1),
                                                            service: service, defaults: defaults)
        XCTAssertEqual(first.count, ForgottenWorkoutReminder.chainLength)
        let again = ForgottenWorkoutReminder.workoutStarted(title: "HIIT", start: start, now: at(30),
                                                            service: service, defaults: defaults)
        XCTAssertTrue(again.isEmpty, "Reopening the same workout must not stack questions")
        let other = ForgottenWorkoutReminder.workoutStarted(title: "Swim", start: at(500), now: at(500),
                                                            service: service, defaults: defaults)
        XCTAssertEqual(other.count, ForgottenWorkoutReminder.chainLength)
        XCTAssertEqual(defaults.integer(forKey: ForgottenWorkoutReminder.countKey), 0)
    }

    func test_keepGoingCountsUpAndEndClearsEverything() async {
        ForgottenWorkoutReminder.workoutStarted(title: "HIIT", start: start, now: at(1),
                                                service: service, defaults: defaults)
        let later = ForgottenWorkoutReminder.keepGoing(now: at(121), service: service, defaults: defaults)
        XCTAssertEqual(minutesAfterStart(later.map(\.fireDate)).first, 151)
        XCTAssertEqual(defaults.integer(forKey: ForgottenWorkoutReminder.countKey), 1)

        ForgottenWorkoutReminder.workoutEnded(service: service, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: ForgottenWorkoutReminder.startKey))
        XCTAssertTrue(ForgottenWorkoutReminder.keepGoing(now: at(200), service: service, defaults: defaults).isEmpty,
                      "Keep going after the workout ended schedules nothing")
    }

    func test_serviceReplacesThePendingQuestions() async {
        let questions = ForgottenWorkoutReminder.questions(workoutTitle: "HIIT", start: start, now: at(0),
                                                           promptCount: 0, pirate: false)
        await service.replaceForgottenWorkoutQuestions(questions, removing: ForgottenWorkoutReminder.allIdentifiers)
        await service.replaceForgottenWorkoutQuestions(questions, removing: ForgottenWorkoutReminder.allIdentifiers)
        XCTAssertEqual(fake.addedRequests.count, ForgottenWorkoutReminder.chainLength)
        let first = fake.addedRequests.first
        XCTAssertEqual(first?.content.categoryIdentifier, ForgottenWorkoutReminder.category)
        XCTAssertEqual(first?.content.userInfo[NotificationIdentifier.routeKey] as? String, "train")

        service.cancelForgottenWorkoutQuestions(identifiers: ForgottenWorkoutReminder.allIdentifiers)
        XCTAssertTrue(fake.addedRequests.isEmpty)
    }

    func test_categoryOffersFinishAndKeepGoing() async throws {
        try await service.register()
        let category = fake.registeredCategories.first { $0.identifier == ForgottenWorkoutReminder.category }
        XCTAssertEqual(category?.actions.map(\.identifier),
                       [ForgottenWorkoutReminder.finishAction, ForgottenWorkoutReminder.keepAction])
    }
}
