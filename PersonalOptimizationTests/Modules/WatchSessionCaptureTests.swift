import XCTest
import SwiftData
@testable import PersonalOptimization

/// The watch's end flow through the shared session services (the watch builds
/// them without Health): the typed session gets the heart rate the watch
/// measured live, the effort record is a watch record linked to the HKWorkout
/// and found again by the id the watch chose, the ledger event carries the
/// HKWorkout UUID, and Undo and Discard remove only unfinished work.
@MainActor
final class WatchSessionCaptureTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!

    /// 2025-12-14 00:00 UTC.
    private let start = Date(timeIntervalSince1970: 1_765_670_400)

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
    }

    override func tearDown() async throws {
        await SessionLifecycleService.shared.lastDispatchedTask?.value
        SessionLifecycleService.shared.lastDispatchedTask = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    /// 40 minutes, average 145, max 172, 20 minutes in zone 1 and 20 in zone 4.
    private func summary(minutes: Double = 40, workout: UUID? = UUID()) -> LiveSessionSummary {
        LiveSessionSummary(start: start, end: start.addingTimeInterval(minutes * 60), activeSeconds: minutes * 60,
                           averageHR: 145.4, maxHR: 172, activeKcal: 380,
                           zoneSeconds: [1_200, 0, 0, 1_200, 0], hkWorkoutUUID: workout)
    }

    private func records() throws -> [WorkoutEffortRecord] {
        try context.fetch(FetchDescriptor<WorkoutEffortRecord>())
    }

    private func events() throws -> [WorkoutEvent] {
        try context.fetch(FetchDescriptor<WorkoutEvent>())
    }

    private func liftService() -> LiftService {
        LiftService(modelContext: context, templatesFile: LiftServiceTests.fixtureTemplates)
    }

    // MARK: - End with the watch's measurements

    func test_liftEnd_watchRecordHasMeasuredHeartRateZonesAndWorkout() async throws {
        let service = liftService()
        let session = try service.startFreestyleSession(name: "", at: start)
        try service.addCustomExercise(in: session, name: "Back Squat")
        let exercise = try XCTUnwrap(session.exercises?.first)
        try service.logSet(in: session, exercise: exercise, weightLbs: 225, reps: 5, restSeconds: 120, repsInReserve: 2)
        let measured = summary()

        let task = try service.endSession(session, durationMinutes: measured.durationMinutes,
                                          avgHR: measured.averageBPM, estimatedCalories: measured.activeKcal,
                                          effort: .watch(measured))
        await task?.value

        let sessionID = try XCTUnwrap(session.sessionID)
        XCTAssertEqual(session.avgHR, 145, "The measured average, not the last reading")
        let record = try XCTUnwrap(try records().first)
        XCTAssertEqual(record.origin, .watch)
        XCTAssertEqual(record.sessionRef, sessionID.uuidString)
        XCTAssertEqual(record.hkWorkoutUUID, measured.hkWorkoutUUID?.uuidString)
        XCTAssertEqual(record.avgHR ?? 0, 145.4, accuracy: 1e-9)
        XCTAssertEqual(record.maxHR, 172)
        XCTAssertEqual(record.zoneSeconds, [1_200, 0, 0, 1_200, 0], "Zone time measured live, not recomputed")
        XCTAssertEqual(record.activeKcal, 380)
        XCTAssertEqual(record.loadBasis, .heartRate, "Unrated: the load comes from the measured heart rate")
        XCTAssertNil(record.userEffort)

        let event = try XCTUnwrap(try events().first)
        XCTAssertEqual(event.sourceID, sessionID)
        XCTAssertEqual(event.hkWorkoutUUID, measured.hkWorkoutUUID, "Health imports dedupe against the watch's event")

        // The effort screen finds the record by the lift's id and rates it.
        let effort = WorkoutEffortService(modelContext: context, calendar: Calendar(identifier: .gregorian))
        let found = try XCTUnwrap(effort.liveRecord(forSessionRef: sessionID.uuidString))
        try effort.setUserEffort(8, for: found)
        XCTAssertEqual(found.loadBasis, .userEffort)
        XCTAssertEqual(found.load, 8 * 40, accuracy: 1e-9)
    }

    func test_liftEnd_withoutAvgParameterUsesMeasuredAverage() async throws {
        let service = liftService()
        let session = try service.startSession(templateName: "Lift A", at: start)
        _ = try service.endSession(session, durationMinutes: 40, effort: .watch(summary()))
        XCTAssertEqual(session.avgHR, 145)
    }

    func test_basketballEnd_storesMeasuredAverageMaxAndZoneMinutes() async throws {
        let service = BasketballService(modelContext: context)
        let session = try service.startSession(at: start)
        let measured = summary()
        let eventID = UUID()

        let task = try service.endSession(session, endTime: start.addingTimeInterval(40 * 60), achillesPostScore: 3,
                                          hydrationOz: 0, estimatedCalories: measured.activeKcal,
                                          effort: .watch(measured, eventSourceID: eventID))
        await task?.value

        XCTAssertEqual(session.avgHR, 145)
        XCTAssertEqual(session.maxHR, 172)
        XCTAssertEqual(session.hrZoneMinutes, ["zone1": 20, "zone4": 20])
        let event = try XCTUnwrap(try events().first)
        XCTAssertEqual(event.sourceID, eventID, "The watch picks the ledger id so it can find the record")
        XCTAssertEqual(event.hkWorkoutUUID, measured.hkWorkoutUUID)
        let record = try XCTUnwrap(try records().first)
        XCTAssertEqual(record.sessionRef, eventID.uuidString)
        XCTAssertEqual(record.origin, .watch)
        XCTAssertEqual(record.maxHR, 172)
    }

    func test_swimEnd_storesMeasuredAverageAndLinksWorkout() async throws {
        let service = SwimService(modelContext: context)
        let session = try service.startSession(at: start, poolLengthMeters: 25)
        try service.logLap(in: session, count: 16)
        let measured = summary(minutes: 30)
        let eventID = UUID()

        _ = try service.endSession(session, durationMinutes: measured.durationMinutes, avgHR: measured.averageBPM,
                                   estimatedCalories: measured.activeKcal, effort: .watch(measured, eventSourceID: eventID))

        XCTAssertEqual(session.avgHR, 145)
        XCTAssertEqual(session.totalMeters, 400)
        XCTAssertEqual(try events().first?.sourceID, eventID)
        XCTAssertEqual(try events().first?.hkWorkoutUUID, measured.hkWorkoutUUID)
        XCTAssertEqual(try records().first?.sessionRef, eventID.uuidString)
    }

    func test_customEnd_storesMeasuredAverageCaloriesAndWorkout() async throws {
        let service = CustomActivityService(modelContext: context)
        let template = try service.addTemplate(name: "Running", trackDistance: true)
        let session = try service.startSession(for: template, at: start)
        let measured = summary(minutes: 25)
        let eventID = UUID()

        _ = try service.endSession(session, durationMinutes: measured.durationMinutes, distanceMeters: 4_100,
                                   intensity: "hard", avgHR: measured.averageBPM, caloriesKcal: measured.activeKcal,
                                   effort: .watch(measured, eventSourceID: eventID))

        XCTAssertEqual(session.avgHR, 145)
        XCTAssertEqual(session.caloriesKcal, 380)
        XCTAssertEqual(try events().first?.hkWorkoutUUID, measured.hkWorkoutUUID)
        let record = try XCTUnwrap(try records().first)
        XCTAssertEqual(record.sessionRef, eventID.uuidString)
        XCTAssertEqual(record.activeKcal, 380)
    }

    func test_endWithoutHealth_wallClockWritesSessionAndUnmeasuredRecord() async throws {
        let service = SwimService(modelContext: context)
        let session = try service.startSession(at: start)
        let wallClock = LiveSessionSummary.wallClock(start: start, end: start.addingTimeInterval(20 * 60))
        let eventID = UUID()

        _ = try service.endSession(session, durationMinutes: wallClock.durationMinutes, avgHR: wallClock.averageBPM,
                                   estimatedCalories: nil, effort: .watch(wallClock, eventSourceID: eventID))

        XCTAssertNil(session.avgHR)
        XCTAssertNil(try events().first?.hkWorkoutUUID)
        let record = try XCTUnwrap(try records().first)
        XCTAssertEqual(record.origin, .watch)
        XCTAssertEqual(record.loadBasis, .activityDefault)
        XCTAssertEqual(record.load, 6 * 20, accuracy: 1e-9)
    }

    // MARK: - Undo a set

    func test_deleteSet_removesOnlyThatSetFromAnUnfinishedWorkout() throws {
        let service = liftService()
        let session = try service.startSession(templateName: "Lift A", at: start)
        let exercise = try XCTUnwrap(session.exercises?.first { $0.name == "Back Squat" })
        try service.logSet(in: session, exercise: exercise, weightLbs: 225, reps: 5)
        let wrong = try service.logSet(in: session, exercise: exercise, weightLbs: 2_250, reps: 5)

        try service.deleteSet(wrong, in: session)

        XCTAssertEqual(exercise.sets?.count, 1)
        XCTAssertEqual(exercise.sets?.first?.weightLbs, 225)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LiftSet>()), 1)
        let next = try service.suggestedSet(for: exercise)
        XCTAssertEqual(next.weightLbs, 225, "The suggestion follows the remaining last set")
    }

    func test_deleteSet_refusesFinishedWorkoutsAndForeignSets() throws {
        let service = liftService()
        let session = try service.startSession(templateName: "Lift A", at: start)
        let exercise = try XCTUnwrap(session.exercises?.first)
        let set = try service.logSet(in: session, exercise: exercise, weightLbs: 135, reps: 5)
        let other = try service.startSession(templateName: "Lift B", at: start.addingTimeInterval(3_600))
        XCTAssertThrowsError(try service.deleteSet(set, in: other))

        _ = try service.endSession(session, durationMinutes: 30)
        XCTAssertThrowsError(try service.deleteSet(set, in: session)) { error in
            XCTAssertEqual(error.localizedDescription, LiftServiceError.sessionFinished.localizedDescription)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LiftSet>()), 1, "History is kept")
    }

    // MARK: - Discard

    func test_discardLift_removesSessionAndReopensItsPlan() throws {
        let prescription = PrescribedWorkout(generatedAt: start, forDate: start, workoutType: .liftA,
            template: #"{"exercises":[{"name":"Goblet squat","sets":3,"reps":10}]}"#)
        context.insert(prescription)
        try context.save()
        let template = try SuggestedLiftPlan.read(prescription).template(title: "Legs", rationale: "")
        let service = liftService()
        let session = try service.startSession(template: template, at: start, prescription: prescription)
        let exercise = try XCTUnwrap(session.exercises?.first)
        try service.logSet(in: session, exercise: exercise, weightLbs: 50, reps: 10)
        XCTAssertEqual(prescription.status, .accepted)

        try service.discardSession(session)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LiftSession>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LiftSet>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEvent>()), 0)
        XCTAssertNil(prescription.sessionUUID)
        XCTAssertEqual(prescription.status, .suggested, "The plan can be started again")
        let again = try service.startSession(template: template, at: start, prescription: prescription)
        XCTAssertEqual(again.sessionID, prescription.sessionUUID)
    }

    func test_discard_refusesFinishedSessions() async throws {
        let lift = liftService()
        let liftSession = try lift.startSession(templateName: "Lift A", at: start)
        _ = try lift.endSession(liftSession, durationMinutes: 30)
        XCTAssertThrowsError(try lift.discardSession(liftSession))

        let swim = SwimService(modelContext: context)
        let swimSession = try swim.startSession(at: start)
        _ = try swim.endSession(swimSession, durationMinutes: 20)
        XCTAssertThrowsError(try swim.discardSession(swimSession)) { error in
            XCTAssertEqual(error as? SessionDiscardError, .finished)
        }

        let basketball = BasketballService(modelContext: context)
        let game = try basketball.startSession(at: start)
        _ = try basketball.endSession(game, endTime: start.addingTimeInterval(1_800), achillesPostScore: nil, hydrationOz: 0)
        XCTAssertThrowsError(try basketball.discardSession(game))

        let custom = CustomActivityService(modelContext: context)
        let template = try custom.addTemplate(name: "Yoga")
        let flow = try custom.startSession(for: template, at: start)
        _ = try custom.endSession(flow, durationMinutes: 30)
        XCTAssertThrowsError(try custom.discardSession(flow))

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LiftSession>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SwimSession>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BasketballSession>()), 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CustomActivitySession>()), 1)
    }

    func test_discard_removesUnfinishedSwimBasketballAndCustomSessions() throws {
        let swim = SwimService(modelContext: context)
        try swim.discardSession(try swim.startSession(at: start))
        let basketball = BasketballService(modelContext: context)
        try basketball.discardSession(try basketball.startSession(at: start))
        let custom = CustomActivityService(modelContext: context)
        let template = try custom.addTemplate(name: "HIIT")
        try custom.discardSession(try custom.startSession(for: template, at: start))

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SwimSession>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BasketballSession>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CustomActivitySession>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEvent>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CustomActivityTemplate>()), 1, "The template stays")
    }
}
