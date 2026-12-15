import XCTest
import SwiftData
import HealthKit
@testable import PersonalOptimization

/// Covers automatic workout import (the "app realizes you worked out" fix).
/// Exercises the pure persistence + dedupe logic with synthetic ImportedWorkout
/// values, plus the HKWorkoutActivityType source mapping.
@MainActor
final class WorkoutImportServiceTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private let jst = TimeZone(identifier: "Asia/Tokyo")!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
    }

    override func tearDown() async throws {
        container = nil
        context = nil
        try await super.tearDown()
    }

    private func calendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        return cal
    }

    private func service() -> WorkoutImportService {
        WorkoutImportService(modelContext: context, calendar: calendar())
    }

    private func sample(
        _ source: WorkoutEventSource = .lift,
        start: Date = Date(timeIntervalSince1970: 1_760_000_000)
    ) -> ImportedWorkout {
        ImportedWorkout(hkUUID: UUID(), source: source, start: start, end: start.addingTimeInterval(1800))
    }

    func test_import_createsWorkoutEventAndCompletionHistory() throws {
        let w = sample(.lift)
        XCTAssertEqual(try service().importWorkouts([w]), 1)

        let events = try context.fetch(FetchDescriptor<WorkoutEvent>())
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.hkWorkoutUUID, w.hkUUID)
        XCTAssertEqual(events.first?.completed, true)
        XCTAssertEqual(events.first?.source, WorkoutEventSource.lift.rawValue)

        let workoutHistory = try context.fetch(FetchDescriptor<CompletionHistory>())
            .filter { $0.domain == StreakDomain.workout.rawValue }
        XCTAssertEqual(workoutHistory.count, 1)
    }

    func test_import_dedupesAcrossCalls() throws {
        let w = sample()
        XCTAssertEqual(try service().importWorkouts([w]), 1)
        XCTAssertEqual(try service().importWorkouts([w]), 0, "Same HealthKit UUID must not import twice.")
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutEvent>()).count, 1)
    }

    func test_import_dedupesWithinBatch() throws {
        let w = sample()
        XCTAssertEqual(try service().importWorkouts([w, w, w]), 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutEvent>()).count, 1)
    }

    func test_import_skipsWhenLedgerAlreadyHasUUID() throws {
        let uuid = UUID()
        context.insert(WorkoutEvent(date: Date(), completed: true, source: .lift, hkWorkoutUUID: uuid))
        try context.save()

        let w = ImportedWorkout(hkUUID: uuid, source: .swim, start: Date(), end: Date().addingTimeInterval(600))
        XCTAssertEqual(try service().importWorkouts([w]), 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutEvent>()).count, 1)
    }

    func test_import_usesUserCalendarDayKey() throws {
        // A 23:30 JST workout keys to that JST day, not the device day.
        let cal = calendar()
        let start = cal.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 23, minute: 30))!
        let w = ImportedWorkout(hkUUID: UUID(), source: .custom, start: start, end: start.addingTimeInterval(1800))
        try service().importWorkouts([w])
        let event = try XCTUnwrap(try context.fetch(FetchDescriptor<WorkoutEvent>()).first)
        XCTAssertEqual(event.date, cal.startOfDay(for: start))
    }

    func test_sourceMapping() {
        XCTAssertEqual(WorkoutEventSource.from(.functionalStrengthTraining), .lift)
        XCTAssertEqual(WorkoutEventSource.from(.traditionalStrengthTraining), .lift)
        XCTAssertEqual(WorkoutEventSource.from(.basketball), .basketball)
        XCTAssertEqual(WorkoutEventSource.from(.swimming), .swim)
        XCTAssertEqual(WorkoutEventSource.from(.running), .custom)
        XCTAssertEqual(WorkoutEventSource.from(.yoga), .custom)
    }

    func test_ownPhoneExportsDoNotEarnDuplicateCredit() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        for bundle in [BuildConfig.bundlePrefix] {
            let workout = ImportedWorkout(hkUUID: UUID(), source: .custom, start: start,
                                          end: start.addingTimeInterval(600), sourceBundleIdentifier: bundle)
            XCTAssertEqual(try service().importWorkouts([workout]), 0)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEvent>()), 0)
    }

    /// Previously asserted one WorkoutEvent here, which double-counted the
    /// workout once the watch's own event arrived by CloudKit. The watch's
    /// event is the credit; the import only writes the effort record.
    func test_ownWatchWorkoutWritesEffortRecordButNoSecondWorkoutEvent() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let workout = ImportedWorkout(hkUUID: UUID(), source: .custom, start: start,
                                      end: start.addingTimeInterval(600),
                                      sourceBundleIdentifier: "\(BuildConfig.bundlePrefix).watchkitapp",
                                      estimatedEffort: 4)
        XCTAssertEqual(try service().importWorkouts([workout]), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEvent>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CompletionHistory>()), 0)
        let record = try XCTUnwrap(try context.fetch(FetchDescriptor<WorkoutEffortRecord>()).first)
        XCTAssertEqual(record.origin, .healthImport)
        XCTAssertEqual(record.hkWorkoutUUID, workout.hkUUID.uuidString)
        XCTAssertEqual(record.load, 40, accuracy: 1e-9)
    }

    func test_watchWorkoutWithMatchingLocalSessionIsNotCountedAgain() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        context.insert(CustomActivitySession(date: start, templateName: "Walking", durationMinutes: 10))
        context.insert(WorkoutEvent(date: calendar().startOfDay(for: start), completed: true, source: .custom))
        try context.save()
        let workout = ImportedWorkout(hkUUID: UUID(), source: .custom, start: start,
                                      end: start.addingTimeInterval(610),
                                      sourceBundleIdentifier: "\(BuildConfig.bundlePrefix).watchkitapp")
        XCTAssertEqual(try service().importWorkouts([workout]), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEvent>()), 1)
    }

    func test_thirdPartyWorkoutStillEarnsCredit() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let workout = ImportedWorkout(hkUUID: UUID(), source: .custom, start: start,
                                      end: start.addingTimeInterval(600), sourceBundleIdentifier: "com.example.workout")
        XCTAssertEqual(try service().importWorkouts([workout]), 1)
    }

    func test_zeroLengthAndReversedWorkoutsAreIgnored() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        for duration: TimeInterval in [0, -60] {
            let workout = ImportedWorkout(hkUUID: UUID(), source: .custom, start: start,
                                          end: start.addingTimeInterval(duration))
            XCTAssertEqual(try service().importWorkouts([workout]), 0)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEffortRecord>()), 0)
    }

    // MARK: - Effort records (SchemaV14)

    private func effortRecords() throws -> [WorkoutEffortRecord] {
        try context.fetch(FetchDescriptor<WorkoutEffortRecord>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    func test_import_writesEffortRecordWithStatisticsZonesAndAppleEffort() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        // Default profile (max 185, resting 60): 150 bpm is 72% of reserve, zone 3.
        let samples = (0..<30).map {
            TrainingLoad.HeartRateSample(date: start.addingTimeInterval(Double($0) * 60), bpm: 150)
        }
        let workout = ImportedWorkout(hkUUID: UUID(), source: .lift, start: start, end: start.addingTimeInterval(1800),
                                      sourceBundleIdentifier: "com.apple.health.workout",
                                      title: "Strength training", activeKcal: 260, averageHR: 150, maxHR: 168,
                                      heartRateSamples: samples, estimatedEffort: 6)
        XCTAssertEqual(try service().importWorkouts([workout]), 1)
        let record = try XCTUnwrap(try effortRecords().first)
        XCTAssertEqual(record.activity, .lift)
        XCTAssertEqual(record.title, "Strength training")
        XCTAssertEqual(record.origin, .healthImport)
        XCTAssertEqual(record.durationSeconds, 1800)
        XCTAssertEqual(record.activeKcal, 260)
        XCTAssertEqual(record.avgHR, 150)
        XCTAssertEqual(record.maxHR, 168)
        XCTAssertEqual(record.zoneSeconds, [0, 0, 1800, 0, 0])
        XCTAssertEqual(record.estimatedEffort, 6)
        XCTAssertEqual(record.loadBasis, .appleEffort)
        XCTAssertEqual(record.load, 180, accuracy: 1e-9)
    }

    func test_reimport_refreshesEffortRecordInPlace() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let uuid = UUID()
        let first = ImportedWorkout(hkUUID: uuid, source: .basketball, start: start,
                                    end: start.addingTimeInterval(3600), averageHR: 140)
        try service().importWorkouts([first])
        // Apple's estimate and the user's rating land in Health later.
        let later = ImportedWorkout(hkUUID: uuid, source: .basketball, start: start,
                                    end: start.addingTimeInterval(3600), userEffort: 8, estimatedEffort: 7)
        XCTAssertEqual(try service().importWorkouts([later]), 0, "No second WorkoutEvent")
        let records = try effortRecords()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.avgHR, 140, "A later read without heart rate keeps the stored value")
        XCTAssertEqual(records.first?.userEffort, 8)
        XCTAssertEqual(records.first?.loadBasis, .userEffort)
        XCTAssertEqual(records.first?.load ?? 0, 480, accuracy: 1e-9)
    }

    func test_ownWatchWorkout_enrichesTheWatchRecordByUUID() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let uuid = UUID()
        let watch = WorkoutEffortRecord(activity: .lift, origin: .watch, startDate: start,
                                        endDate: start.addingTimeInterval(2400))
        watch.hkWorkoutUUID = uuid.uuidString
        watch.userEffort = 7
        context.insert(watch)
        try context.save()

        let workout = ImportedWorkout(hkUUID: uuid, source: .lift, start: start, end: start.addingTimeInterval(2400),
                                      sourceBundleIdentifier: "\(BuildConfig.bundlePrefix).watchkitapp",
                                      activeKcal: 300, averageHR: 128, estimatedEffort: 5)
        XCTAssertEqual(try service().importWorkouts([workout]), 0)
        let records = try effortRecords()
        XCTAssertEqual(records.count, 1, "The import enriches the watch's record instead of adding one")
        XCTAssertEqual(records.first?.origin, .watch)
        XCTAssertEqual(records.first?.userEffort, 7)
        XCTAssertEqual(records.first?.estimatedEffort, 5)
        XCTAssertEqual(records.first?.avgHR, 128)
        XCTAssertEqual(records.first?.activeKcal, 300)
        XCTAssertEqual(records.first?.load ?? 0, 7 * 40, accuracy: 1e-9)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEvent>()), 0)
    }

    func test_watchRecordArrivingAfterImport_supersedesTheImportOnTheNextRun() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let uuid = UUID()
        let workout = ImportedWorkout(hkUUID: uuid, source: .custom, start: start, end: start.addingTimeInterval(1200),
                                      sourceBundleIdentifier: "\(BuildConfig.bundlePrefix).watchkitapp",
                                      averageHR: 135, estimatedEffort: 5)
        try service().importWorkouts([workout])
        // The watch's own record syncs in through CloudKit as a separate row.
        let watch = WorkoutEffortRecord(activity: .custom, origin: .watch, startDate: start,
                                        endDate: start.addingTimeInterval(1200))
        watch.hkWorkoutUUID = uuid.uuidString
        watch.userEffort = 6
        context.insert(watch)
        try context.save()

        try service().importWorkouts([workout])
        let records = try effortRecords()
        XCTAssertEqual(records.count, 2, "Superseded, never deleted")
        let live = records.filter { $0.supersededAt == nil }
        XCTAssertEqual(live.count, 1)
        XCTAssertEqual(live.first?.origin, .watch)
        XCTAssertEqual(live.first?.avgHR, 135)
        XCTAssertEqual(live.first?.loadBasis, .userEffort)
    }

    func test_phoneLogAndAppleWorkoutOverlap_keepOneLiveEffortRecord() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let phone = WorkoutEffortRecord(activity: .lift, origin: .phone, startDate: start,
                                        endDate: start.addingTimeInterval(3000))
        phone.sessionRef = UUID().uuidString
        context.insert(phone)
        try context.save()
        let workout = ImportedWorkout(hkUUID: UUID(), source: .lift, start: start.addingTimeInterval(45),
                                      end: start.addingTimeInterval(3000),
                                      sourceBundleIdentifier: "com.apple.health.workout", averageHR: 118)
        try service().importWorkouts([workout])
        let live = try effortRecords().filter { $0.supersededAt == nil }
        XCTAssertEqual(live.count, 1)
        XCTAssertEqual(live.first?.origin, .phone)
        XCTAssertEqual(live.first?.hkWorkoutUUID, workout.hkUUID.uuidString)
        XCTAssertEqual(live.first?.avgHR, 118)
    }

    /// A phone custom "Running" session is recorded as .custom; Apple's
    /// Workout app run on the watch imports as .cardio. Same workout, so one
    /// live record (and one load).
    func test_phoneCustomRunAndAppleWorkoutRunKeepOneLiveEffortRecord() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let phone = WorkoutEffortRecord(activity: .custom, origin: .phone, startDate: start,
                                        endDate: start.addingTimeInterval(1800), title: "Running")
        phone.sessionRef = UUID().uuidString
        phone.userEffort = 6
        context.insert(phone)
        try context.save()
        let run = ImportedWorkout(hkUUID: UUID(), source: .custom, start: start.addingTimeInterval(20),
                                  end: start.addingTimeInterval(1820), sourceBundleIdentifier: "com.apple.health.workout",
                                  activity: .cardio, title: "Running", averageHR: 150)
        try service().importWorkouts([run])
        let live = try effortRecords().filter { $0.supersededAt == nil }
        XCTAssertEqual(live.count, 1, "The load is counted once")
        XCTAssertEqual(live.first?.origin, .phone)
        XCTAssertEqual(live.first?.hkWorkoutUUID, run.hkUUID.uuidString)
        XCTAssertEqual(live.first?.avgHR, 150)
    }

    /// Load is scored on Health's active duration (pauses excluded), while
    /// the record's start and end stay wall clock for matching.
    func test_import_scoresLoadOnActiveDuration() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let uuid = UUID()
        let game = ImportedWorkout(hkUUID: uuid, source: .basketball, start: start, end: start.addingTimeInterval(7200),
                                   sourceBundleIdentifier: "com.apple.health.workout", averageHR: 150,
                                   userEffort: 6, activeDurationSeconds: 4800)
        try service().importWorkouts([game])
        let record = try XCTUnwrap(try effortRecords().first)
        XCTAssertEqual(record.durationSeconds, 4800)
        XCTAssertEqual(record.load, 480, accuracy: 1e-9, "6 x 80 active minutes, not 6 x 120")
        XCTAssertEqual(record.endDate, start.addingTimeInterval(7200))

        // A later read without statistics (only the effort scores) keeps it.
        let ratingOnly = ImportedWorkout(hkUUID: uuid, source: .basketball, start: start,
                                         end: start.addingTimeInterval(7200), userEffort: 7)
        try service().importWorkouts([ratingOnly])
        XCTAssertEqual(record.durationSeconds, 4800)
        XCTAssertEqual(record.load, 560, accuracy: 1e-9)
    }

    func test_ownPhoneExportsWriteNoEffortRecord() throws {
        let start = Date(timeIntervalSince1970: 1_760_000_000)
        let workout = ImportedWorkout(hkUUID: UUID(), source: .lift, start: start, end: start.addingTimeInterval(600),
                                      sourceBundleIdentifier: BuildConfig.bundlePrefix, averageHR: 120)
        try service().importWorkouts([workout])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEffortRecord>()), 0)
    }

    func test_effortActivityMapping() {
        XCTAssertEqual(WorkoutEffortActivity.from(.traditionalStrengthTraining), .lift)
        XCTAssertEqual(WorkoutEffortActivity.from(.basketball), .basketball)
        XCTAssertEqual(WorkoutEffortActivity.from(.swimming), .swim)
        XCTAssertEqual(WorkoutEffortActivity.from(.running), .cardio)
        XCTAssertEqual(WorkoutEffortActivity.from(.highIntensityIntervalTraining), .cardio)
        XCTAssertEqual(WorkoutEffortActivity.from(.yoga), .other)
        XCTAssertEqual(WorkoutEffortActivity(WorkoutEventSource.custom), .custom)
        XCTAssertEqual(WorkoutEffortActivity.title(for: .walking), "Walk")
    }
}
