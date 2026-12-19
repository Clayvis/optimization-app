import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class SwimServiceTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var service: SwimService!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
        service = SwimService(modelContext: context)
    }

    override func tearDown() async throws {
        service = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    func test_startSession_default25m() throws {
        let s = try service.startSession(at: Date())
        XCTAssertEqual(s.poolLengthMeters, 25)
        XCTAssertEqual(s.laps, 0)
        XCTAssertEqual(s.totalMeters, 0)
    }

    func test_startSession_customPoolLength() throws {
        let s = try service.startSession(at: Date(), poolLengthMeters: 50, location: "Hansen")
        XCTAssertEqual(s.poolLengthMeters, 50)
        XCTAssertEqual(s.location, "Hansen")
    }

    func test_logLap_singleLap_updatesTotalMeters() throws {
        let s = try service.startSession(at: Date(), poolLengthMeters: 25)
        try service.logLap(in: s)
        XCTAssertEqual(s.laps, 1)
        XCTAssertEqual(s.totalMeters, 25)
    }

    func test_logLap_multipleLaps_accumulates() throws {
        let s = try service.startSession(at: Date(), poolLengthMeters: 25)
        try service.logLap(in: s, count: 10)
        try service.logLap(in: s, count: 6)
        XCTAssertEqual(s.laps, 16)
        XCTAssertEqual(s.totalMeters, 400)
    }

    func test_logLap_at50mPool_doublesPerLap() throws {
        let s = try service.startSession(at: Date(), poolLengthMeters: 50)
        try service.logLap(in: s, count: 8)
        XCTAssertEqual(s.totalMeters, 400)
    }

    func test_endSession_writesDurationAndAvgHR() async throws {
        let s = try service.startSession(at: Date())
        try service.logLap(in: s, count: 20)
        try service.endSession(s, durationMinutes: 35, avgHR: 145)
        XCTAssertEqual(s.durationMinutes, 35)
        XCTAssertEqual(s.avgHR, 145)
        XCTAssertEqual(s.totalMeters, 500)
    }

    func test_endSession_persistsToHealthKit_whenWired() async throws {
        let fake = FakeHealthKitService()
        let sw = SwimService(modelContext: context, healthKit: fake)
        let s = try sw.startSession(at: Date(), poolLengthMeters: 25)
        try sw.logLap(in: s, count: 32)  // 800 m
        try sw.endSession(s, durationMinutes: 30, avgHR: 140, estimatedCalories: 320)
        await SessionLifecycleService.shared.lastDispatchedTask?.value

        XCTAssertEqual(fake.savedWorkouts.count, 1)
        XCTAssertEqual(fake.savedWorkouts[0].0, .swimming)
        XCTAssertEqual(fake.savedWorkouts[0].4, 800)  // distance meters
    }

    func test_currentSession_returnsActiveSession() throws {
        _ = try service.startSession(at: Date())
        XCTAssertNotNil(service.currentSession(at: Date()))
    }

    func test_currentSession_returnsNilAfterEnd() async throws {
        let s = try service.startSession(at: Date())
        try service.endSession(s, durationMinutes: 30)
        XCTAssertNil(service.currentSession(at: Date()))
    }

    func test_endSession_twice_logsTheSwimOnce() throws {
        let s = try service.startSession(at: Date())
        try service.logLap(in: s, count: 4)
        try service.endSession(s, durationMinutes: 30)
        let second = try service.endSession(s, durationMinutes: 45)

        XCTAssertNil(second, "A second End is a no-op")
        XCTAssertEqual(s.durationMinutes, 30, "The first End's duration stands")
        let events = try context.fetch(FetchDescriptor<WorkoutEvent>())
        XCTAssertEqual(events.filter { $0.source == WorkoutEventSource.swim.rawValue }.count, 1,
                       "Only one ledger entry for the swim")
    }
}
