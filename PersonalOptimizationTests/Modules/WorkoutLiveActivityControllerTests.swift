import XCTest
import SwiftData
@testable import PersonalOptimization

/// Mirror of `FastingLiveActivityControllerTests` for the workout
/// controller. Same closure-injection pattern, exercised with stubbed
/// start/update/endAll closures so ActivityKit doesn't need to be live.
@MainActor
final class WorkoutLiveActivityControllerTests: XCTestCase {

    func test_startInstance_callsStartWithCorrectAttributesAndStaleDate() async throws {
        var capturedAttrs: WorkoutActivityAttributes?
        var capturedState: WorkoutActivityAttributes.State?
        var capturedStale: Date?

        let controller = WorkoutLiveActivityController(
            start: { attrs, state, stale in
                capturedAttrs = attrs
                capturedState = state
                capturedStale = stale
                return "fake-workout-1"
            },
            update: { _, _ in },
            endAll: { }
        )

        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let id = await controller.startInstance(workoutType: "Lift A", startDate: start)
        XCTAssertEqual(id, "fake-workout-1")
        XCTAssertEqual(capturedAttrs?.workoutType, "Lift A")
        XCTAssertEqual(capturedAttrs?.startDate, start)
        XCTAssertEqual(capturedState?.elapsedSeconds, 0)
        XCTAssertEqual(capturedState?.primaryMetric, "—")
        XCTAssertEqual(capturedStale, start.addingTimeInterval(6 * 3600))
        XCTAssertEqual(controller.trackedActivityCount, 1)
    }

    func test_startInstance_returnsNilWhenLiveStartReturnsNil() async throws {
        let controller = WorkoutLiveActivityController(
            start: { _, _, _ in nil },
            update: { _, _ in },
            endAll: { }
        )
        let id = await controller.startInstance(workoutType: "Basketball")
        XCTAssertNil(id)
        XCTAssertEqual(controller.trackedActivityCount, 0)
    }

    func test_startInstance_swallowsErrorAndReturnsNil() async {
        let controller = WorkoutLiveActivityController(
            start: { _, _, _ in throw FakeError.activitiesDisabled },
            update: { _, _ in },
            endAll: { }
        )
        let id = await controller.startInstance(workoutType: "Lift", startDate: Date())
        XCTAssertNil(id)
        XCTAssertEqual(controller.trackedActivityCount, 0)
    }

    func test_updateInstance_callsUpdateWithCurrentValues() async {
        var capturedElapsed: Int?
        var capturedMetric: String?
        let controller = WorkoutLiveActivityController(
            start: { _, _, _ in "id" },
            update: { elapsed, metric in
                capturedElapsed = elapsed
                capturedMetric = metric
            },
            endAll: { }
        )
        await controller.updateInstance(elapsedSeconds: 305, primaryMetric: "12 reps")
        XCTAssertEqual(capturedElapsed, 305)
        XCTAssertEqual(capturedMetric, "12 reps")
    }

    /// Resuming a session (or rebuilding its screen) must not stack a second
    /// Workout Live Activity for it.
    func test_startInstance_sameSessionStartsOnce() async {
        var startCount = 0
        let controller = WorkoutLiveActivityController(
            start: { _, _, _ in
                startCount += 1
                return "activity-\(startCount)"
            },
            update: { _, _ in },
            endAll: { }
        )
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let first = await controller.startInstance(workoutType: "Pull day", startDate: start)
        let resumed = await controller.startInstance(workoutType: "Pull day", startDate: start)
        XCTAssertEqual(first, "activity-1")
        XCTAssertEqual(resumed, "activity-1", "The resume gets the running activity back")
        XCTAssertEqual(startCount, 1)
        XCTAssertEqual(controller.trackedActivityCount, 1)

        let other = await controller.startInstance(workoutType: "Pull day", startDate: start.addingTimeInterval(3600))
        XCTAssertEqual(other, "activity-2", "A different session gets its own activity")
        XCTAssertEqual(controller.trackedActivityCount, 2)
    }

    func test_startInstance_afterEndAllStartsAgain() async {
        var startCount = 0
        let controller = WorkoutLiveActivityController(
            start: { _, _, _ in
                startCount += 1
                return "activity-\(startCount)"
            },
            update: { _, _ in },
            endAll: { }
        )
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        _ = await controller.startInstance(workoutType: "Swim", startDate: start)
        await controller.endAllInstance()
        let restarted = await controller.startInstance(workoutType: "Swim", startDate: start)
        XCTAssertEqual(restarted, "activity-2")
        XCTAssertEqual(startCount, 2)
    }

    func test_startInstance_failedStartCanBeRetried() async {
        var attempts = 0
        let controller = WorkoutLiveActivityController(
            start: { _, _, _ in
                attempts += 1
                return attempts == 1 ? nil : "activity"
            },
            update: { _, _ in },
            endAll: { }
        )
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let none = await controller.startInstance(workoutType: "Lift", startDate: start)
        let retried = await controller.startInstance(workoutType: "Lift", startDate: start)
        XCTAssertNil(none)
        XCTAssertEqual(retried, "activity")
    }

    /// At launch a leftover workout activity ends unless a workout on this
    /// iPhone is still unfinished.
    func test_endLeftover_endsOnlyWhenNoWorkoutIsUnderWay() async throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        var endCallCount = 0
        let controller = WorkoutLiveActivityController(
            start: { _, _, _ in "id" },
            update: { _, _ in },
            endAll: { endCallCount += 1 }
        )
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let finished = LiftSession(date: now.addingTimeInterval(-3600), template: "Lift A")
        finished.durationMinutes = 45
        context.insert(finished)
        try context.save()
        let endedWithNothingOpen = await controller.endLeftoverInstance(modelContext: context, now: now)
        XCTAssertTrue(endedWithNothingOpen)
        XCTAssertEqual(endCallCount, 1)

        context.insert(BasketballSession(date: now, startTime: now.addingTimeInterval(-600), endTime: now.addingTimeInterval(-600)))
        try context.save()
        let endedWithAGameOpen = await controller.endLeftoverInstance(modelContext: context, now: now)
        XCTAssertFalse(endedWithAGameOpen)
        XCTAssertEqual(endCallCount, 1, "A workout under way keeps its activity")
    }

    func test_endAllInstance_clearsTrackedIDs() async throws {
        var endCallCount = 0
        let controller = WorkoutLiveActivityController(
            start: { _, _, _ in "id-1" },
            update: { _, _ in },
            endAll: { endCallCount += 1 }
        )
        _ = await controller.startInstance(workoutType: "Swim")
        await controller.endAllInstance()
        XCTAssertEqual(endCallCount, 1)
        XCTAssertEqual(controller.trackedActivityCount, 0)
    }
}

private enum FakeError: Error {
    case activitiesDisabled
}
