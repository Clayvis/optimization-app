import XCTest
import HealthKit
import SwiftData
@testable import PersonalOptimization

/// Phone session end flows (lift, swim, basketball, custom activity): the
/// WorkoutEffortRecord saved with the session, the heart rate read from Health
/// afterwards (real average, max and zones, never the last sample), measured
/// versus estimated energy, and the user's rating sent with the Health
/// workout. Health is the in-memory FakeHealthKitService.
@MainActor
final class SessionEffortCaptureTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var fake: FakeHealthKitService!

    /// 2025-12-14 00:00 UTC.
    private let start = Date(timeIntervalSince1970: 1_765_670_400)

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
        fake = FakeHealthKitService()
        SessionLifecycleService.shared.lastDispatchedTask = nil
    }

    override func tearDown() async throws {
        await SessionLifecycleService.shared.lastDispatchedTask?.value
        SessionLifecycleService.shared.lastDispatchedTask = nil
        fake = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    /// One reading a minute: `first` bpm for `firstMinutes`, then `second` bpm.
    private func heartRate(from start: Date, minutes: Int, first: Double, second: Double? = nil,
                           firstMinutes: Int? = nil) -> HeartRateSummary {
        let split = firstMinutes ?? minutes
        let samples = (0..<minutes).map { minute in
            TrainingLoad.HeartRateSample(date: start.addingTimeInterval(Double(minute) * 60),
                                         bpm: minute < split ? first : (second ?? first))
        }
        let values = samples.map(\.bpm)
        return HeartRateSummary(average: values.reduce(0, +) / Double(values.count),
                                maximum: values.max(), samples: samples)
    }

    private func records() throws -> [WorkoutEffortRecord] {
        try context.fetch(FetchDescriptor<WorkoutEffortRecord>())
    }

    private func events() throws -> [WorkoutEvent] {
        try context.fetch(FetchDescriptor<WorkoutEvent>())
    }

    private func liftService() -> LiftService {
        LiftService(modelContext: context, templatesFile: LiftServiceTests.fixtureTemplates, healthKit: fake)
    }

    // MARK: - Lift

    func test_liftEnd_savesRecordThenStoresHealthAverageNotLastSample() async throws {
        // 30 minutes at 120 then 30 at 160: average 140, last sample 160.
        fake.stubHeartRateSummary(heartRate(from: start, minutes: 60, first: 120, second: 160, firstMinutes: 30))
        let service = liftService()
        let session = try service.startSession(templateName: "Lift A", at: start)
        try service.logSet(in: session, exerciseName: "Back Squat", weightLbs: 225, reps: 5)

        let task = try service.endSession(session, durationMinutes: 60, estimatedCalories: 410,
                                          effort: SessionEffortInput(userEffort: 8, measuredKcal: 410))

        // Saved with the session, before Health answers.
        let saved = try XCTUnwrap(try records().first)
        let sessionID = try XCTUnwrap(session.sessionID)
        XCTAssertEqual(saved.sessionRef, sessionID.uuidString)
        XCTAssertEqual(saved.origin, .phone)
        XCTAssertEqual(saved.activity, .lift)
        XCTAssertEqual(saved.title, "Lift A")
        XCTAssertEqual(saved.userEffort, 8)
        XCTAssertEqual(saved.loadBasis, .userEffort)
        XCTAssertEqual(saved.load, 8 * 60, accuracy: 1e-9)
        XCTAssertEqual(saved.activeKcal, 410)
        XCTAssertNil(saved.hkWorkoutUUID, "The phone's own Health export never links, so it can merge with Apple's Workout app")
        XCTAssertEqual(try events().first?.sourceID, sessionID)

        await task?.value
        XCTAssertEqual(session.avgHR, 140, "The session keeps Health's average, not the last reading")
        XCTAssertEqual(saved.avgHR ?? 0, 140, accuracy: 1e-9)
        XCTAssertEqual(saved.maxHR, 160)
        XCTAssertGreaterThan(saved.zoneSeconds.reduce(0, +), 0)
        XCTAssertEqual(saved.load, 8 * 60, accuracy: 1e-9, "The user's rating still sets the load")
        XCTAssertEqual(fake.heartRateSummaryIntervals, [DateInterval(start: start, duration: 3600)])
        XCTAssertEqual(try records().count, 1, "The heart-rate update refreshes the same record")
        XCTAssertFalse(context.hasChanges, "The update is saved")

        await SessionLifecycleService.shared.lastDispatchedTask?.value
        XCTAssertEqual(fake.savedWorkouts.count, 1)
        XCTAssertEqual(fake.savedWorkouts.first?.3, 410)
        XCTAssertTrue(fake.savedEffortScores.isEmpty,
                      "The fake cannot return an HKWorkout, so nothing is related and nothing fails")
        XCTAssertTrue(SessionLifecycleService.shared.recentFailures(modelContext: context).isEmpty)
    }

    func test_liftEnd_estimatedEnergyNeverStoredAsMeasured() async throws {
        let service = liftService()
        let session = try service.startSession(templateName: "Lift A", at: start)
        let task = try service.endSession(session, durationMinutes: 45, estimatedCalories: 350,
                                          effort: SessionEffortInput(userEffort: nil, measuredKcal: nil))
        await task?.value
        let record = try XCTUnwrap(try records().first)
        XCTAssertNil(record.activeKcal, "Only measured energy goes in the record")
        await SessionLifecycleService.shared.lastDispatchedTask?.value
        XCTAssertEqual(fake.savedWorkouts.first?.3, 350, "The Health workout keeps the estimate as before")
    }

    func test_liftEnd_skippedRatingTakesEffortFromHeartRate() async throws {
        // 150 bpm with the 185 / 60 defaults: 72% of reserve, effort 1 + 9 x 0.64.
        fake.stubHeartRateSummary(heartRate(from: start, minutes: 60, first: 150))
        let service = liftService()
        let session = try service.startSession(templateName: "Lift A", at: start)
        let task = try service.endSession(session, durationMinutes: 60, effort: SessionEffortInput())

        let record = try XCTUnwrap(try records().first)
        XCTAssertEqual(record.loadBasis, .activityDefault, "Before Health answers: the activity's typical effort")
        XCTAssertEqual(record.load, 6 * 60, accuracy: 1e-9)

        await task?.value
        XCTAssertEqual(record.loadBasis, .heartRate)
        XCTAssertEqual(record.load, (1 + 9 * 0.64) * 60, accuracy: 0.01)
        XCTAssertEqual(record.zoneSeconds[2], 3600, accuracy: 1e-9, "Every minute in zone 3")
        XCTAssertEqual(session.avgHR, 150)
    }

    func test_liftEnd_withoutHealthReadingsLeavesAverageEmpty() async throws {
        let service = liftService()
        let session = try service.startSession(templateName: "Lift A", at: start)
        let task = try service.endSession(session, durationMinutes: 30, effort: SessionEffortInput(userEffort: 4))
        await task?.value
        XCTAssertNil(session.avgHR, "No readings: no guessed heart rate")
        let record = try XCTUnwrap(try records().first)
        XCTAssertNil(record.avgHR)
        XCTAssertEqual(record.load, 4 * 30, accuracy: 1e-9)
    }

    func test_liftEnd_withoutEffortInputWritesNoRecord() throws {
        // The watch path (stage 3) and older callers pass no effort input.
        let service = liftService()
        let session = try service.startSession(templateName: "Lift A", at: start)
        let task = try service.endSession(session, durationMinutes: 30, avgHR: 120)
        XCTAssertNil(task)
        XCTAssertEqual(session.avgHR, 120)
        XCTAssertTrue(try records().isEmpty)
    }

    func test_liftEnd_twiceWritesOneRecord() async throws {
        let service = liftService()
        let session = try service.startSession(templateName: "Lift A", at: start)
        let first = try service.endSession(session, durationMinutes: 30, effort: SessionEffortInput(userEffort: 5))
        let second = try service.endSession(session, durationMinutes: 30, effort: SessionEffortInput(userEffort: 5))
        await first?.value
        XCTAssertNil(second)
        XCTAssertEqual(try records().count, 1)
        XCTAssertEqual(try events().count, 1)
    }

    // MARK: - Basketball

    func test_basketballEnd_storesAverageMaxAndZoneMinutes() async throws {
        // 20 minutes at 120 (zone 1) then 20 at 170 (zone 4) with the defaults.
        fake.stubHeartRateSummary(heartRate(from: start, minutes: 40, first: 120, second: 170, firstMinutes: 20))
        let service = BasketballService(modelContext: context, healthKit: fake)
        let session = try service.startSession(at: start)
        let task = try service.endSession(session, endTime: start.addingTimeInterval(40 * 60), achillesPostScore: 3,
                                          hydrationOz: 0, estimatedCalories: 400,
                                          effort: SessionEffortInput(userEffort: 9))

        let record = try XCTUnwrap(try records().first)
        let event = try XCTUnwrap(try events().first)
        XCTAssertEqual(record.sessionRef, try XCTUnwrap(event.sourceID).uuidString,
                       "The record and the ledger entry share the session reference")
        XCTAssertEqual(record.activity, .basketball)
        XCTAssertEqual(record.load, 9 * 40, accuracy: 1e-9)

        await task?.value
        XCTAssertEqual(session.avgHR, 145)
        XCTAssertEqual(session.maxHR, 170)
        XCTAssertEqual(session.hrZoneMinutes, ["zone1": 20, "zone4": 20])
        XCTAssertEqual(session.hrZoneMinutes, TrainingLoadPresentation.zoneMinutes(record.zoneSeconds))
    }

    // MARK: - Swim

    func test_swimEnd_recordLinkedToEventAndAverageStored() async throws {
        fake.stubHeartRateSummary(heartRate(from: start, minutes: 30, first: 130))
        let service = SwimService(modelContext: context, healthKit: fake)
        let session = try service.startSession(at: start, poolLengthMeters: 25)
        try service.logLap(in: session, count: 20)
        let task = try service.endSession(session, durationMinutes: 30, estimatedCalories: 300,
                                          effort: SessionEffortInput(userEffort: 6))

        let record = try XCTUnwrap(try records().first)
        XCTAssertEqual(record.sessionRef, try XCTUnwrap(try events().first?.sourceID).uuidString)
        XCTAssertEqual(record.activity, .swim)
        XCTAssertEqual(record.durationSeconds, 30 * 60)
        await task?.value
        XCTAssertEqual(session.avgHR, 130)
    }

    // MARK: - Custom activity

    func test_customEnd_keepsEstimateOnSessionAndAverageFromHealth() async throws {
        fake.stubHeartRateSummary(heartRate(from: start, minutes: 25, first: 110))
        let service = CustomActivityService(modelContext: context, healthKit: fake)
        let template = try service.addTemplate(name: "Walking")
        let session = try service.startSession(for: template, at: start)
        let task = try service.endSession(session, durationMinutes: 25, caloriesKcal: 140,
                                          effort: SessionEffortInput(userEffort: 3, measuredKcal: nil))

        XCTAssertEqual(session.caloriesKcal, 140, "The session row keeps the measured-or-estimated figure")
        let record = try XCTUnwrap(try records().first)
        XCTAssertNil(record.activeKcal)
        XCTAssertEqual(record.activity, .custom)
        XCTAssertEqual(record.title, "Walking")
        XCTAssertEqual(record.sessionRef, try XCTUnwrap(try events().first?.sourceID).uuidString)
        await task?.value
        XCTAssertEqual(session.avgHR, 110)

        let again = try service.endSession(session, durationMinutes: 25, effort: SessionEffortInput(userEffort: 3))
        XCTAssertNil(again, "A finished session is not ended twice")
        XCTAssertEqual(try records().count, 1)
    }

    // MARK: - Health failures

    func test_failingHealth_stillSavesSessionAndRecord() async throws {
        let failing = FailingHealthKitService()
        let service = LiftService(modelContext: context, templatesFile: LiftServiceTests.fixtureTemplates,
                                  healthKit: failing)
        let session = try service.startSession(templateName: "Lift A", at: start)
        let task = try service.endSession(session, durationMinutes: 40, effort: SessionEffortInput(userEffort: 7))
        await task?.value
        await SessionLifecycleService.shared.lastDispatchedTask?.value

        XCTAssertEqual(session.durationMinutes, 40)
        XCTAssertEqual(try records().first?.load ?? 0, 7 * 40, accuracy: 1e-9)
        XCTAssertEqual(SessionLifecycleService.shared.recentFailures(modelContext: context).count, 1,
                       "The workout write failure is recorded as before")
    }

    func test_dispatch_withRatingButNoReturnedWorkout_savesWorkoutOnly() async throws {
        SessionLifecycleService.shared.dispatchHealthKitWorkout(
            activityType: .basketball, start: start, end: start.addingTimeInterval(1800),
            totalEnergyKcal: 300, totalDistanceMeters: nil, userEffort: 8,
            healthKit: fake, modelContainer: container)
        await SessionLifecycleService.shared.lastDispatchedTask?.value
        XCTAssertEqual(fake.savedWorkouts.count, 1)
        XCTAssertTrue(fake.savedEffortScores.isEmpty)
        XCTAssertTrue(SessionLifecycleService.shared.recentFailures(modelContext: context).isEmpty,
                      "A missing workout to relate the rating to is not a write failure")
    }
}
