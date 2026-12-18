import XCTest
import HealthKit
@testable import PersonalOptimization

/// In-memory test double per TESTING.md (no third-party mocking framework).
final class FakeHealthKitService: HealthKitServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var _authorizationCallCount = 0
    private var _savedWorkouts: [(HKWorkoutActivityType, Date, Date, Double?, Double?)] = []
    private var _grantAuthorization = true

    var authorizationCallCount: Int {
        lock.withLock { _authorizationCallCount }
    }
    var savedWorkouts: [(HKWorkoutActivityType, Date, Date, Double?, Double?)] {
        lock.withLock { _savedWorkouts }
    }
    func setGrantAuthorization(_ value: Bool) {
        lock.withLock { _grantAuthorization = value }
    }

    /// Whether the Apple Health permission sheet has been answered. Default
    /// true so existing sync tests read Health as before.
    private var _healthAccessRequested = true
    func setHealthAccessRequested(_ value: Bool) {
        lock.withLock { _healthAccessRequested = value }
    }
    func healthAccessRequested() async -> Bool {
        lock.withLock { _healthAccessRequested }
    }

    func requestAuthorization() async throws -> Bool {
        lock.withLock {
            _authorizationCallCount += 1
            return _grantAuthorization
        }
    }

    /// Records the call. Returns nil: tests cannot build an HKWorkout without
    /// the deprecated initializers, so the related-effort save is not reached.
    @discardableResult
    func saveWorkout(activityType: HKWorkoutActivityType,
                     start: Date,
                     end: Date,
                     totalEnergyBurnedKcal: Double?,
                     totalDistanceMeters: Double?) async throws -> HKWorkout? {
        lock.withLock {
            _savedWorkouts.append((activityType, start, end, totalEnergyBurnedKcal, totalDistanceMeters))
        }
        return nil
    }

    // MARK: - M4.2 Fetch surface stubs

    private var _stubbedLatest: [String: Double] = [:]
    private var _stubbedSum: [String: Double] = [:]
    private var _stubbedSleepHours: Double?
    private var _stubbedMindfulMin: Double?
    private var _stubbedWorkouts: [HKWorkout] = []
    private var _workoutFetchCount = 0
    private var _workoutFetchFails = false

    var workoutFetchCount: Int { lock.withLock { _workoutFetchCount } }
    func setWorkoutFetchFails(_ value: Bool) { lock.withLock { _workoutFetchFails = value } }

    func stubLatest(_ identifier: HKQuantityTypeIdentifier, value: Double?) {
        lock.withLock {
            if let value { _stubbedLatest[identifier.rawValue] = value }
            else { _stubbedLatest.removeValue(forKey: identifier.rawValue) }
        }
    }

    func stubSum(_ identifier: HKQuantityTypeIdentifier, value: Double?) {
        lock.withLock {
            if let value { _stubbedSum[identifier.rawValue] = value }
            else { _stubbedSum.removeValue(forKey: identifier.rawValue) }
        }
    }

    func stubSleepHours(_ value: Double?) {
        lock.withLock { _stubbedSleepHours = value }
    }

    func stubMindfulMinutes(_ value: Double?) {
        lock.withLock { _stubbedMindfulMin = value }
    }

    func fetchLatestQuantity(_ identifier: HKQuantityTypeIdentifier,
                             unit: HKUnit,
                             on date: Date) async throws -> Double? {
        lock.withLock { _stubbedLatest[identifier.rawValue] }
    }

    func fetchSumQuantity(_ identifier: HKQuantityTypeIdentifier,
                          unit: HKUnit,
                          for date: Date) async throws -> Double? {
        lock.withLock { _stubbedSum[identifier.rawValue] }
    }

    func fetchSleepHours(for date: Date) async throws -> Double? {
        lock.withLock { _stubbedSleepHours }
    }

    private var _mindfulFetchError: (any Error)?
    func setMindfulFetchError(_ error: (any Error)?) { lock.withLock { _mindfulFetchError = error } }

    func fetchMindfulMinutes(for date: Date) async throws -> Double? {
        try lock.withLock {
            if let error = _mindfulFetchError { throw error }
            return _stubbedMindfulMin
        }
    }

    func fetchWorkouts(in range: DateInterval) async throws -> [HKWorkout] {
        try lock.withLock {
            _workoutFetchCount += 1
            if _workoutFetchFails {
                throw NSError(domain: "FakeHealthKit", code: 1, userInfo: [NSLocalizedDescriptionKey: "Workout fetch failed"])
            }
            return _stubbedWorkouts
        }
    }

    // MARK: - Nutrition surface (records every call; ids are fresh per save)

    private var _nutritionStatus: HKAuthorizationStatus = .notDetermined
    private var _nutritionRequestCount = 0
    private var _savedNutrition: [NutritionSample] = []
    private var _deletedNutrition: [(entryID: UUID, sampleIDs: [UUID])] = []
    private var _nutritionSaveFails = false
    private var _nutritionDeleteFails = false
    private var _beforeNutritionSave: (@Sendable (NutritionSample) async -> Void)?
    private var _beforeNutritionDelete: (@Sendable () async -> Void)?
    private var _storedNutrition: [UUID: NutritionSample] = [:]
    private var _nutritionAuthorizationReadOnMainThread = false

    var nutritionRequestCount: Int { lock.withLock { _nutritionRequestCount } }
    var savedNutrition: [NutritionSample] { lock.withLock { _savedNutrition } }
    var deletedNutrition: [(entryID: UUID, sampleIDs: [UUID])] { lock.withLock { _deletedNutrition } }
    var storedNutrition: [UUID: NutritionSample] { lock.withLock { _storedNutrition } }
    var nutritionAuthorizationReadOnMainThread: Bool { lock.withLock { _nutritionAuthorizationReadOnMainThread } }
    func beforeNutritionSave(_ action: @escaping @Sendable (NutritionSample) async -> Void) {
        lock.withLock { _beforeNutritionSave = action }
    }
    func beforeNutritionDelete(_ action: @escaping @Sendable () async -> Void) {
        lock.withLock { _beforeNutritionDelete = action }
    }
    func setNutritionStatus(_ value: HKAuthorizationStatus) { lock.withLock { _nutritionStatus = value } }
    func setNutritionSaveFails(_ value: Bool) { lock.withLock { _nutritionSaveFails = value } }
    func setNutritionDeleteFails(_ value: Bool) { lock.withLock { _nutritionDeleteFails = value } }

    func nutritionAuthorizationStatus() -> HKAuthorizationStatus {
        lock.withLock {
            _nutritionAuthorizationReadOnMainThread = _nutritionAuthorizationReadOnMainThread || Thread.isMainThread
            return _nutritionStatus
        }
    }

    func requestNutritionAuthorization() async throws -> Bool {
        lock.withLock {
            _nutritionRequestCount += 1
            _nutritionStatus = _grantAuthorization ? .sharingAuthorized : .sharingDenied
            return _grantAuthorization
        }
    }

    func saveNutrition(_ sample: NutritionSample) async throws -> [UUID] {
        let beforeSave = try lock.withLock {
            _savedNutrition.append(sample)
            if _nutritionSaveFails {
                throw NSError(domain: "FakeHealthKit", code: 2, userInfo: [NSLocalizedDescriptionKey: "Nutrition save failed"])
            }
            return _beforeNutritionSave
        }
        await beforeSave?(sample)
        lock.withLock { _storedNutrition[sample.entryID] = sample }
        return (0..<5).map { _ in UUID() }
    }

    func deleteNutrition(entryID: UUID, sampleIDs: [UUID]) async throws {
        let beforeDelete = lock.withLock { _beforeNutritionDelete }
        await beforeDelete?()
        try lock.withLock {
            _deletedNutrition.append((entryID: entryID, sampleIDs: sampleIDs))
            if _nutritionDeleteFails {
                throw NSError(domain: "FakeHealthKit", code: 3, userInfo: [NSLocalizedDescriptionKey: "Nutrition delete failed"])
            }
            _storedNutrition.removeValue(forKey: entryID)
        }
    }

    // MARK: - Effort surface (SchemaV14)

    private var _heartRateSummary = HeartRateSummary.empty
    private var _heartRateSummaryIntervals: [DateInterval] = []
    private var _workoutStatistics: WorkoutStatisticsSummary?
    private var _effortScores = WorkoutEffortScores.none
    private var _savedEffortScores: [(score: Double, workoutUUID: UUID)] = []
    private var _dateOfBirth: Date?

    var heartRateSummaryIntervals: [DateInterval] { lock.withLock { _heartRateSummaryIntervals } }
    var savedEffortScores: [(score: Double, workoutUUID: UUID)] { lock.withLock { _savedEffortScores } }
    func stubHeartRateSummary(_ value: HeartRateSummary) { lock.withLock { _heartRateSummary = value } }
    func stubWorkoutStatistics(_ value: WorkoutStatisticsSummary?) { lock.withLock { _workoutStatistics = value } }
    func stubEffortScores(_ value: WorkoutEffortScores) { lock.withLock { _effortScores = value } }
    func stubDateOfBirth(_ value: Date?) { lock.withLock { _dateOfBirth = value } }

    func heartRateSummary(in interval: DateInterval) async throws -> HeartRateSummary {
        lock.withLock {
            _heartRateSummaryIntervals.append(interval)
            return _heartRateSummary
        }
    }

    func workoutStatistics(for workout: HKWorkout) async throws -> WorkoutStatisticsSummary {
        lock.withLock { _workoutStatistics ?? WorkoutStatisticsSummary(durationSeconds: workout.duration) }
    }

    func effortScores(for workout: HKWorkout) async throws -> WorkoutEffortScores {
        lock.withLock { _effortScores }
    }

    func saveEffortScore(_ score: Double, relatedTo workout: HKWorkout) async throws {
        lock.withLock { _savedEffortScores.append((score: score, workoutUUID: workout.uuid)) }
    }

    func fetchDateOfBirth() async -> Date? {
        lock.withLock { _dateOfBirth }
    }
}

final class FakeHealthKitServiceTests: XCTestCase {

    func test_fakeService_recordsAuthorizationCall() async throws {
        let fake = FakeHealthKitService()
        let granted = try await fake.requestAuthorization()
        XCTAssertTrue(granted)
        XCTAssertEqual(fake.authorizationCallCount, 1)
    }

    func test_fakeService_returnsFalseWhenDenied() async throws {
        let fake = FakeHealthKitService()
        fake.setGrantAuthorization(false)
        let granted = try await fake.requestAuthorization()
        XCTAssertFalse(granted)
    }

    func test_fakeService_effortSurfaceReturnsStubs() async throws {
        let fake = FakeHealthKitService()
        let interval = DateInterval(start: Date(timeIntervalSince1970: 1_765_670_400), duration: 600)
        let emptySummary = try await fake.heartRateSummary(in: interval)
        XCTAssertEqual(emptySummary, .empty)
        let sample = TrainingLoad.HeartRateSample(date: interval.start, bpm: 140)
        fake.stubHeartRateSummary(HeartRateSummary(average: 140, maximum: 140, samples: [sample]))
        let summary = try await fake.heartRateSummary(in: interval)
        XCTAssertEqual(summary.samples, [sample])
        XCTAssertEqual(fake.heartRateSummaryIntervals, [interval, interval])
        let noDOB = await fake.fetchDateOfBirth()
        XCTAssertNil(noDOB)
    }

    func test_protocolDefaults_reportNoEffortData() async throws {
        let minimal = MinimalHealthKitService()
        let interval = DateInterval(start: Date(timeIntervalSince1970: 1_765_670_400), duration: 600)
        let summary = try await minimal.heartRateSummary(in: interval)
        XCTAssertEqual(summary, .empty)
        let dob = await minimal.fetchDateOfBirth()
        XCTAssertNil(dob)
    }

    func test_fakeService_recordsSaveWorkoutCalls() async throws {
        let fake = FakeHealthKitService()
        let start = Date()
        let end = start.addingTimeInterval(3600)
        try await fake.saveWorkout(activityType: .basketball, start: start, end: end, totalEnergyBurnedKcal: 600, totalDistanceMeters: nil)
        try await fake.saveWorkout(activityType: .swimming, start: start, end: end, totalEnergyBurnedKcal: nil, totalDistanceMeters: 800)

        let saved = fake.savedWorkouts
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved[0].0, .basketball)
        XCTAssertEqual(saved[0].3, 600)
        XCTAssertEqual(saved[1].0, .swimming)
        XCTAssertEqual(saved[1].4, 800)
    }
}

/// Implements only the required surface, so the protocol extension's defaults
/// are what the effort calls reach.
private final class MinimalHealthKitService: HealthKitServiceProtocol, @unchecked Sendable {
    func requestAuthorization() async throws -> Bool { false }
    func saveWorkout(activityType: HKWorkoutActivityType, start: Date, end: Date,
                     totalEnergyBurnedKcal: Double?, totalDistanceMeters: Double?) async throws -> HKWorkout? { nil }
    func fetchLatestQuantity(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit,
                             on date: Date) async throws -> Double? { nil }
    func fetchSumQuantity(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit,
                          for date: Date) async throws -> Double? { nil }
    func fetchSleepHours(for date: Date) async throws -> Double? { nil }
    func fetchMindfulMinutes(for date: Date) async throws -> Double? { nil }
    func fetchWorkouts(in range: DateInterval) async throws -> [HKWorkout] { [] }
}
