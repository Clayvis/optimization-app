import XCTest
@testable import PersonalOptimization

/// Exercises the closure-injectable `FastingLiveActivityController`.
/// xctest can't host ActivityKit's Activity<Attrs> runtime, so the
/// controller's `init(start:endAll:)` lets us replace those closures with
/// observers that record calls. The static facade keeps using
/// `shared` in production so call sites don't change.
@MainActor
final class FastingLiveActivityControllerTests: XCTestCase {

    private func makeWindow(durationHours: Int = 16) -> FastWindow {
        let start = Date()
        return FastWindow(
            start: start,
            end: start.addingTimeInterval(TimeInterval(durationHours * 3600)),
            label: "training"
        )
    }

    func test_startInstance_callsStartWithCorrectAttributesAndStaleDate() async throws {
        var capturedAttrs: FastingActivityAttributes?
        var capturedState: FastingActivityAttributes.State?
        var capturedStale: Date?

        let controller = FastingLiveActivityController(
            start: { attrs, state, stale in
                capturedAttrs = attrs
                capturedState = state
                capturedStale = stale
                return "fake-id-1"
            },
            endAll: { /* not called in this test */ }
        )

        let window = makeWindow()
        let id = await controller.startInstance(window: window)
        XCTAssertEqual(id, "fake-id-1")
        XCTAssertEqual(capturedAttrs?.windowLabel, "training")
        XCTAssertEqual(capturedAttrs?.startDate, window.start)
        XCTAssertEqual(capturedAttrs?.endDate, window.end)
        XCTAssertEqual(capturedState?.isFasting, true)
        XCTAssertEqual(capturedStale, window.end.addingTimeInterval(60))
        XCTAssertEqual(controller.trackedActivityCount, 1)
    }

    func test_startInstance_returnsNilWhenLiveStartReturnsNil() async throws {
        let controller = FastingLiveActivityController(
            start: { _, _, _ in nil },
            endAll: { }
        )
        let id = await controller.startInstance(window: makeWindow())
        XCTAssertNil(id)
        XCTAssertEqual(controller.trackedActivityCount, 0)
    }

    func test_startInstance_swallowsErrorAndReturnsNil() async {
        // Mirrors ActivityKit's behavior when activities are disabled or the
        // OS rejects the request — the controller logs and returns nil; the
        // caller's path is never blocked.
        let controller = FastingLiveActivityController(
            start: { _, _, _ in throw FakeActivityError.disabled },
            endAll: { }
        )
        let id = await controller.startInstance(window: makeWindow())
        XCTAssertNil(id)
        XCTAssertEqual(controller.trackedActivityCount, 0)
    }

    func test_endAllInstance_clearsTrackedIDs() async throws {
        var endCallCount = 0
        let controller = FastingLiveActivityController(
            start: { _, _, _ in "id-1" },
            endAll: { endCallCount += 1 }
        )
        _ = await controller.startInstance(window: makeWindow())
        XCTAssertEqual(controller.trackedActivityCount, 1)
        await controller.endAllInstance()
        XCTAssertEqual(endCallCount, 1)
        XCTAssertEqual(controller.trackedActivityCount, 0)
    }

    func test_endAllInstance_safeWhenNothingStarted() async {
        var endCallCount = 0
        let controller = FastingLiveActivityController(
            start: { _, _, _ in "x" },
            endAll: { endCallCount += 1 }
        )
        await controller.endAllInstance()
        // The live ActivityKit endAll is itself idempotent (iterates the
        // empty activities list), so the controller forwards even with no
        // tracked IDs.
        XCTAssertEqual(endCallCount, 1)
    }

    // MARK: - Pin to Lock Screen

    private func attributes(for window: FastWindow) -> FastingActivityAttributes {
        FastingActivityAttributes(windowLabel: window.label, startDate: window.start, endDate: window.end)
    }

    func test_pin_whenActivitiesAreOff_saysSoAndRequestsNothing() async {
        var startCalls = 0
        let controller = FastingLiveActivityController(
            start: { _, _, _ in startCalls += 1; return "id" },
            endAll: { },
            running: { [] },
            enabled: { false })
        let outcome = await controller.pinInstance(window: makeWindow())
        XCTAssertEqual(outcome, .disabled)
        XCTAssertEqual(startCalls, 0)
    }

    func test_pin_sameFastTwice_doesNotStackActivities() async {
        let window = makeWindow()
        var running: [FastingActivityAttributes] = []
        var startCalls = 0
        var endCalls = 0
        let controller = FastingLiveActivityController(
            start: { attrs, _, _ in startCalls += 1; running.append(attrs); return "id-\(startCalls)" },
            endAll: { endCalls += 1; running.removeAll() },
            running: { running },
            enabled: { true })
        let first = await controller.pinInstance(window: window)
        let second = await controller.pinInstance(window: window)
        XCTAssertEqual(first, .pinned)
        XCTAssertEqual(second, .alreadyPinned)
        XCTAssertEqual(startCalls, 1)
        XCTAssertEqual(endCalls, 0)
        XCTAssertEqual(running.count, 1)
        XCTAssertTrue(controller.isPinnedInstance(window: window))
    }

    func test_pin_differentFast_replacesTheOldActivity() async {
        let old = makeWindow(durationHours: 16)
        let new = FastWindow(start: old.start.addingTimeInterval(3600), end: old.end.addingTimeInterval(3600), label: "manual")
        var running = [attributes(for: old)]
        var startCalls = 0
        var endCalls = 0
        let controller = FastingLiveActivityController(
            start: { attrs, _, _ in startCalls += 1; running.append(attrs); return "id" },
            endAll: { endCalls += 1; running.removeAll() },
            running: { running },
            enabled: { true })
        XCTAssertFalse(controller.isPinnedInstance(window: new))
        let outcome = await controller.pinInstance(window: new)
        XCTAssertEqual(outcome, .pinned)
        XCTAssertEqual(endCalls, 1)
        XCTAssertEqual(startCalls, 1)
        XCTAssertEqual(running.count, 1)
        XCTAssertTrue(controller.isPinnedInstance(window: new))
    }

    func test_pin_duplicatesAlreadyStacked_collapseToOne() async {
        let window = makeWindow()
        var running = [attributes(for: window), attributes(for: window)]
        var endCalls = 0
        let controller = FastingLiveActivityController(
            start: { attrs, _, _ in running.append(attrs); return "id" },
            endAll: { endCalls += 1; running.removeAll() },
            running: { running },
            enabled: { true })
        let outcome = await controller.pinInstance(window: window)
        XCTAssertEqual(outcome, .pinned)
        XCTAssertEqual(endCalls, 1)
        XCTAssertEqual(running.count, 1)
    }

    func test_pin_whenTheSystemRefuses_reportsFailure() async {
        let controller = FastingLiveActivityController(
            start: { _, _, _ in nil },
            endAll: { },
            running: { [] },
            enabled: { true })
        let outcome = await controller.pinInstance(window: makeWindow())
        XCTAssertEqual(outcome, .failed)
    }
}

private enum FakeActivityError: Error {
    case disabled
}
