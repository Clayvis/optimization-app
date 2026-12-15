import XCTest
@testable import PersonalOptimization

@MainActor
final class WorkoutPresenceServiceTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = UserDefaults(suiteName: "WorkoutPresenceServiceTests")!
        defaults.removePersistentDomain(forName: "WorkoutPresenceServiceTests")
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: "WorkoutPresenceServiceTests")
        defaults = nil
        try await super.tearDown()
    }

    func testStartPersistsPresenceAndProducesCoachContext() {
        let service = WorkoutPresenceService(defaults: defaults)
        service.start(type: "basketball", at: Date())

        XCTAssertTrue(service.isActive)
        XCTAssertEqual(service.workoutType, "basketball")
        XCTAssertTrue(service.coachSummary.contains("Do not prescribe a second workout"))

        let restored = WorkoutPresenceService(defaults: defaults)
        XCTAssertTrue(restored.isActive)
        XCTAssertEqual(restored.workoutType, "basketball")
    }

    func testWatchEndEventClearsPresence() {
        let service = WorkoutPresenceService(defaults: defaults)
        service.start(type: "lift", at: Date())
        service.handle(WatchConnectivityEvent(kind: .workoutEnded, payload: ["type": "lift"]))

        XCTAssertFalse(service.isActive)
        XCTAssertNil(service.startedAt)
        XCTAssertEqual(service.coachSummary, "No live workout signal.")
    }

    func testQueuedStartArrivingAfterItsEndIsIgnored() {
        let service = WorkoutPresenceService(defaults: defaults)
        let started = Date().addingTimeInterval(-600)
        let id = UUID().uuidString
        let start = WatchConnectivityEvent(kind: .workoutStarted,
                                           payload: ["type": "lift", "template": "Push", "sessionID": id],
                                           timestamp: started)
        service.handle(start)
        XCTAssertTrue(service.isActive)
        XCTAssertEqual(service.workoutType, "Push")
        XCTAssertEqual(service.startedAt, started, "Elapsed time counts from the watch's start")
        XCTAssertEqual(service.sessionID, id)

        service.handle(WatchConnectivityEvent(kind: .workoutEnded, payload: ["type": "lift", "sessionID": id]))
        XCTAssertFalse(service.isActive)

        // The queued copies arrive later; the start must not bring the workout back.
        service.handle(start)
        XCTAssertFalse(service.isActive)
        XCTAssertFalse(WorkoutPresenceService(defaults: defaults).isActive, "Remembered across launches")
    }

    func testEndOfAnotherWatchWorkoutLeavesTheCurrentOne() {
        let service = WorkoutPresenceService(defaults: defaults)
        service.handle(WatchConnectivityEvent(kind: .workoutStarted, payload: ["type": "swim", "sessionID": "current"]))
        service.handle(WatchConnectivityEvent(kind: .workoutEnded, payload: ["type": "lift", "sessionID": "older"]))
        XCTAssertTrue(service.isActive)
        service.handle(WatchConnectivityEvent(kind: .workoutEnded, payload: ["type": "swim", "sessionID": "current"]))
        XCTAssertFalse(service.isActive)
    }

    func testStaleQueuedStartAndFutureTimestamp() {
        let service = WorkoutPresenceService(defaults: defaults)
        let now = Date()
        service.handle(WatchConnectivityEvent(kind: .workoutStarted, payload: ["type": "lift"],
                                              timestamp: now.addingTimeInterval(-7 * 60 * 60)), now: now)
        XCTAssertFalse(service.isActive, "A start queued hours ago is not a live workout")

        service.handle(WatchConnectivityEvent(kind: .workoutStarted, payload: ["type": "lift"],
                                              timestamp: now.addingTimeInterval(30)), now: now)
        XCTAssertTrue(service.isActive(at: now), "A watch clock slightly ahead still counts as started now")
        XCTAssertEqual(service.startedAt, now)
    }

    func testStalePersistedWorkoutIsDiscarded() {
        defaults.set(true, forKey: "workoutPresence.active")
        defaults.set("run", forKey: "workoutPresence.type")
        defaults.set(Date().addingTimeInterval(-7 * 60 * 60), forKey: "workoutPresence.startedAt")

        XCTAssertFalse(WorkoutPresenceService(defaults: defaults).isActive)
    }

    func testLivePresenceExpiresWithoutRelaunchAndRejectsFutureStart() {
        let service = WorkoutPresenceService(defaults: defaults)
        let start = Date()
        service.start(type: "Walking", at: start)
        XCTAssertTrue(service.isActive(at: start.addingTimeInterval(60)))
        XCTAssertFalse(service.isActive(at: start.addingTimeInterval(6 * 60 * 60)))
        XCTAssertFalse(service.isActive(at: start.addingTimeInterval(-1)))
    }
}
