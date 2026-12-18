import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class ActiveStatusServiceTests: XCTestCase {
    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return cal
    }

    private func at(_ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 9, day: 26, hour: hour, minute: minute))!
    }

    private let practiceDay = [
        StatusBlock(activity: "Japanese study", startTime: "06:00", endTime: "06:30", module: "japanese"),
        StatusBlock(activity: "Lift A", startTime: "10:00", endTime: "11:00", module: "lift_a"),
        StatusBlock(activity: "Guitar", startTime: "16:00", endTime: "16:20", module: "guitar")
    ]

    func test_currentBlockLeadsAndStaysFreshUntilItEnds() {
        let content = ActiveStatusService.compose(blocks: practiceDay, practiceMinutes: [.japanese: 10],
                                                  moveKcal: 312.4, asOf: at(10, 15), calendar: calendar)
        XCTAssertEqual(content.message, "Now: Lift A · Japanese 10/30 min · Guitar 0/20 min · Move 312 kcal")
        XCTAssertEqual(content.freshUntil, at(11, 0))
        XCTAssertEqual(content.focusTitle, "Lift A")
        XCTAssertEqual(content.focusStart, at(10, 0))
        XCTAssertEqual(content.focusEnd, at(11, 0))
    }

    func test_betweenBlocksShowsNextAndTurnsStaleWhenItStarts() {
        let content = ActiveStatusService.compose(blocks: practiceDay, practiceMinutes: [:],
                                                  moveKcal: nil, asOf: at(12, 0), calendar: calendar)
        XCTAssertEqual(content.message, "Next: Guitar at 16:00 · Japanese 0/30 min · Guitar 0/20 min")
        XCTAssertEqual(content.freshUntil, at(16, 0))
        XCTAssertEqual(content.focusTitle, "Guitar")
        XCTAssertEqual(content.focusStart, at(16, 0))
        XCTAssertEqual(content.focusEnd, at(16, 20))
    }

    func test_practiceTargetsFollowTheUsersOwnSchedule() {
        // A tester without Japanese or guitar blocks never sees those targets.
        let blocks = [StatusBlock(activity: "Walk", startTime: "07:00", endTime: "07:30", module: nil)]
        let content = ActiveStatusService.compose(blocks: blocks, practiceMinutes: [.japanese: 0, .guitar: 0, .music: 0],
                                                  moveKcal: 120, asOf: at(8, 0), calendar: calendar)
        XCTAssertEqual(content.message, "Move 120 kcal")
        XCTAssertNil(content.freshUntil)
    }

    func test_loggedPracticeShowsEvenWhenUnscheduled() {
        let content = ActiveStatusService.compose(blocks: [], practiceMinutes: [.music: 15],
                                                  moveKcal: nil, asOf: at(20, 0), calendar: calendar)
        XCTAssertEqual(content.message, "Music 15/20 min")
    }

    /// A suggested workout is only a suggestion for the day: no "Next ... at
    /// 18:00", no countdown, no freshness deadline. It shows by name while
    /// today's training is open, and the next real block still counts down.
    private let liftDay = [
        StatusBlock(activity: "Deep work", startTime: "09:00", endTime: "11:00", module: nil),
        StatusBlock(activity: "Lift A", startTime: "18:00", endTime: "19:00", module: "lift_a", isWorkout: true),
        StatusBlock(activity: "Guitar", startTime: "20:00", endTime: "20:20", module: "guitar")
    ]

    func test_suggestedWorkoutIsNeverNextOrCountedDown() {
        let content = ActiveStatusService.compose(blocks: liftDay, practiceMinutes: [:], moveKcal: 576,
                                                  workoutOpen: true, asOf: at(16, 50), calendar: calendar)
        XCTAssertEqual(content.message, "Next: Guitar at 20:00 · Suggested: Lift A · Guitar 0/20 min · Move 576 kcal")
        XCTAssertEqual(content.focusTitle, "Guitar")
        XCTAssertEqual(content.focusStart, at(20, 0))
        XCTAssertEqual(content.freshUntil, at(20, 0))
    }

    func test_suggestedWorkoutIsNeverNowEither() {
        let content = ActiveStatusService.compose(blocks: liftDay, practiceMinutes: [:], moveKcal: nil,
                                                  workoutOpen: true, asOf: at(18, 15), calendar: calendar)
        XCTAssertEqual(content.focusTitle, "Guitar")
        XCTAssertFalse(content.message?.contains("Now: Lift A") ?? false)
        XCTAssertTrue(content.message?.contains("Suggested: Lift A") ?? false)
    }

    func test_onlyAWorkoutLeftMeansNoCountdownAtAll() {
        let blocks = [StatusBlock(activity: "Lift A", startTime: "18:00", endTime: "19:00",
                                  module: "lift_a", isWorkout: true)]
        let content = ActiveStatusService.compose(blocks: blocks, practiceMinutes: [:], moveKcal: nil,
                                                  workoutOpen: true, asOf: at(16, 50), calendar: calendar)
        XCTAssertEqual(content.message, "Suggested: Lift A")
        XCTAssertNil(content.focusTitle)
        XCTAssertNil(content.focusStart)
        XCTAssertNil(content.freshUntil)
    }

    func test_suggestionDropsOnceTrainingIsClosed() {
        let content = ActiveStatusService.compose(blocks: liftDay, practiceMinutes: [:], moveKcal: nil,
                                                  workoutOpen: false, asOf: at(16, 50), calendar: calendar)
        XCTAssertFalse(content.message?.contains("Lift A") ?? true)
    }

    func test_emptyDayHasNoMessageOrDeadline() {
        let content = ActiveStatusService.compose(blocks: [], practiceMinutes: [:],
                                                  moveKcal: nil, asOf: at(9, 0), calendar: calendar)
        XCTAssertNil(content.message)
        XCTAssertNil(content.freshUntil)
        XCTAssertNil(content.focusTitle)
    }
}

/// RootView asks for a Lock Screen and reminder refresh from launch,
/// foreground, confirmed logs and recomputes. The coordinator runs one at a
/// time and folds requests that arrive mid-run into exactly one more run.
@MainActor
final class StatusRefreshCoordinatorTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var probe: RefreshProbe!
    private var coordinator: StatusRefreshCoordinator!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
        let probe = RefreshProbe()
        self.probe = probe
        // The first pass parks until the test releases it, standing in for a
        // Live Activity round trip and a reminder rewrite still under way.
        coordinator = StatusRefreshCoordinator { _, startIfNeeded, reminders in
            probe.runs.append(startIfNeeded)
            probe.reminders.append(reminders)
            if probe.runs.count == 1 { await probe.hold() }
        }
    }

    override func tearDown() async throws {
        coordinator = nil
        probe = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    /// Starts the first request and returns once its pass is parked.
    private func startParkedRun(startIfNeeded: Bool) async -> Task<Void, Never> {
        let first = Task { @MainActor in
            await self.coordinator.request(context: self.context, startIfNeeded: startIfNeeded)
        }
        while !probe.isHeld { await Task.yield() }
        return first
    }

    func test_twoRequestsDuringARunLeadToExactlyOneMoreRun() async {
        let first = await startParkedRun(startIfNeeded: false)
        await coordinator.request(context: context, startIfNeeded: false)
        await coordinator.request(context: context, startIfNeeded: false)
        XCTAssertEqual(probe.runs, [false], "Requests during a run return at once and start nothing")
        probe.release()
        await first.value
        XCTAssertEqual(probe.runs, [false, false], "Both requests fold into one more run")
    }

    func test_startIfNeededOfFoldedRequestsIsOred() async {
        let first = await startParkedRun(startIfNeeded: false)
        await coordinator.request(context: context, startIfNeeded: true)
        await coordinator.request(context: context, startIfNeeded: false)
        probe.release()
        await first.value
        XCTAssertEqual(probe.runs, [false, true], "A foreground request is not lost to a later log")
    }

    func test_requestsWhileIdleEachRunWithTheirOwnFlag() async {
        let first = await startParkedRun(startIfNeeded: true)
        probe.release()
        await first.value
        await coordinator.request(context: context, startIfNeeded: false)
        await coordinator.request(context: context, startIfNeeded: true)
        XCTAssertEqual(probe.runs, [true, false, true], "The OR never carries past a finished run")
    }

    // MARK: - HealthKit observer deliveries

    /// Starts a Health delivery and returns once its own pass is parked.
    private func startParkedDelivery() async -> Task<Void, Never> {
        let first = Task { @MainActor in
            await self.coordinator.requestAfterHealthDelivery(context: self.context)
        }
        while !probe.isHeld { await Task.yield() }
        return first
    }

    func test_healthDeliveryDuringARunReturnsOnlyAfterTheFoldedPass() async {
        let first = await startParkedRun(startIfNeeded: true)
        let delivery = Task { @MainActor in
            await self.coordinator.requestAfterHealthDelivery(context: self.context)
            self.probe.deliveryReturned = true
        }
        while coordinator.waitingCount == 0 { await Task.yield() }
        XCTAssertFalse(probe.deliveryReturned, "The completion handler must wait for a pass that reads the new sample")
        XCTAssertEqual(probe.runs, [true], "A folded delivery starts nothing while a pass runs")
        probe.release()
        await delivery.value
        XCTAssertTrue(probe.deliveryReturned)
        XCTAssertEqual(probe.runs, [true, false], "The delivery folds into exactly one more pass, never starting the activity")
        XCTAssertEqual(probe.reminders, [true, false], "A pass made only of Health deliveries leaves reminders alone")
        await first.value
        XCTAssertEqual(coordinator.waitingCount, 0)
    }

    func test_healthDeliveryWhileIdleRunsStatusOnly() async {
        let delivery = await startParkedDelivery()
        XCTAssertEqual(probe.reminders, [false])
        probe.release()
        await delivery.value
        await coordinator.request(context: context, startIfNeeded: false)
        XCTAssertEqual(probe.runs, [false, false])
        XCTAssertEqual(probe.reminders, [false, true], "The status-only flag never carries into a later request")
    }

    func test_remindersOfFoldedRequestsAreOred() async {
        let delivery = await startParkedDelivery()
        await coordinator.request(context: context, startIfNeeded: false)
        let second = Task { @MainActor in
            await self.coordinator.requestAfterHealthDelivery(context: self.context)
        }
        while coordinator.waitingCount == 0 { await Task.yield() }
        probe.release()
        await delivery.value
        await second.value
        XCTAssertEqual(probe.runs.count, 2, "A log and a delivery during a delivery's pass fold into one more")
        XCTAssertEqual(probe.reminders, [false, true], "A log folded with a delivery still rewrites reminders")
    }
}

/// Records each refresh pass and can park one until released.
@MainActor
private final class RefreshProbe {
    var runs: [Bool] = []
    /// The `reminders` flag of each pass.
    var reminders: [Bool] = []
    /// Set by a test once a Health delivery's request returned.
    var deliveryReturned = false
    private var gate: CheckedContinuation<Void, Never>?

    var isHeld: Bool { gate != nil }

    func hold() async {
        await withCheckedContinuation { gate = $0 }
    }

    func release() {
        gate?.resume()
        gate = nil
    }
}
