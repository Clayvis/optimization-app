import XCTest
import SwiftData
@testable import PersonalOptimization

/// WorkoutEffortService: effort-record writes, duplicate reconciliation
/// (supersede, never delete), load queries and heart-rate profile resolution.
@MainActor
final class WorkoutEffortServiceTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
    }

    override func tearDown() async throws {
        context = nil
        container = nil
        try await super.tearDown()
    }

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
        return cal
    }

    private let now = Date(timeIntervalSince1970: 1_765_670_400) // 2025-12-14 00:00 UTC

    private func service() -> WorkoutEffortService {
        let fixed = now
        return WorkoutEffortService(modelContext: context, calendar: calendar, now: { fixed })
    }

    private func start(daysAgo: Int = 0, hour: Int = 9) -> Date {
        let day = calendar.startOfDay(for: now)
        let shifted = calendar.date(byAdding: .day, value: -daysAgo, to: day) ?? day
        return calendar.date(byAdding: .hour, value: hour, to: shifted) ?? shifted
    }

    private func input(_ activity: WorkoutEffortActivity = .lift,
                       origin: WorkoutEffortOrigin = .phone,
                       start: Date,
                       minutes: Double = 60,
                       sessionRef: String? = nil,
                       uuid: UUID? = nil) -> WorkoutEffortService.SessionInput {
        WorkoutEffortService.SessionInput(activity: activity, title: "Session", origin: origin, start: start,
                                          end: start.addingTimeInterval(minutes * 60),
                                          sessionRef: sessionRef, hkWorkoutUUID: uuid)
    }

    private func allRecords() throws -> [WorkoutEffortRecord] {
        try context.fetch(FetchDescriptor<WorkoutEffortRecord>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    // MARK: - Writes

    func test_record_usesActivityDefaultWithoutMeasurements() throws {
        let record = try service().record(input(.basketball, start: start(), minutes: 45))
        XCTAssertEqual(record.loadBasis, .activityDefault)
        XCTAssertEqual(record.load, 7 * 45, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(record.effortScore), 7, accuracy: 1e-9)
        XCTAssertEqual(record.durationSeconds, 45 * 60)
        XCTAssertEqual(record.origin, .phone)
        XCTAssertNil(record.supersededAt)
    }

    func test_record_userEffortWinsAndSessionRefUpdatesInPlace() throws {
        let effort = service()
        var value = input(start: start(), sessionRef: "lift-1")
        value.estimatedEffort = 4
        try effort.record(value)
        value.userEffort = 8
        value.averageHR = 140
        let updated = try effort.record(value)
        XCTAssertEqual(try allRecords().count, 1, "Same sessionRef updates the same row")
        XCTAssertEqual(updated.loadBasis, .userEffort)
        XCTAssertEqual(updated.load, 8 * 60, accuracy: 1e-9)
        XCTAssertEqual(updated.avgHR, 140)
    }

    func test_record_nilInputsNeverClearStoredValues() throws {
        let effort = service()
        var value = input(start: start(), sessionRef: "lift-2")
        value.activeKcal = 420
        value.maxHR = 175
        try effort.record(value)
        let refreshed = try effort.record(input(start: start(), sessionRef: "lift-2"))
        XCTAssertEqual(refreshed.activeKcal, 420)
        XCTAssertEqual(refreshed.maxHR, 175)
    }

    func test_record_computesZonesAndHeartRateFromSamples() throws {
        let profile = UserProfile()
        profile.dob = calendar.date(from: DateComponents(year: 1995, month: 1, day: 1)) ?? .distantPast
        context.insert(profile)
        let begin = start()
        var value = input(.cardio, start: begin, minutes: 10)
        value.heartRateSamples = (0..<10).map {
            TrainingLoad.HeartRateSample(date: begin.addingTimeInterval(Double($0) * 60), bpm: $0 < 5 ? 100 : 170)
        }
        let record = try service().record(value)
        XCTAssertEqual(record.avgHR, 135)
        XCTAssertEqual(record.maxHR, 170)
        // Age 30, max 187 (Tanaka), resting 60: 100 bpm is Z1, 170 bpm is Z4.
        XCTAssertEqual(record.zoneSeconds, [300, 0, 0, 300, 0])
        XCTAssertEqual(record.loadBasis, .heartRate)
    }

    func test_record_rejectsReversedInterval() {
        let begin = start()
        let reversed = WorkoutEffortService.SessionInput(activity: .lift, origin: .phone, start: begin, end: begin)
        XCTAssertThrowsError(try service().record(reversed)) { error in
            XCTAssertEqual(error as? WorkoutEffortError, .invalidInterval)
        }
    }

    func test_setUserEffort_recomputesLoadAndRejectsOutOfRange() throws {
        let effort = service()
        let record = try effort.record(input(.swim, start: start(), minutes: 30))
        try effort.setUserEffort(9, for: record)
        XCTAssertEqual(record.load, 270, accuracy: 1e-9)
        XCTAssertEqual(record.loadBasis, .userEffort)
        try effort.setUserEffort(12, for: record)
        XCTAssertNil(record.userEffort)
        XCTAssertEqual(record.loadBasis, .activityDefault)
    }

    // MARK: - Health import and reconcile

    func test_healthImport_enrichesWatchRecordWithoutReplacingTheUsersRating() throws {
        let effort = service()
        let uuid = UUID()
        var watch = input(origin: .watch, start: start(), uuid: uuid)
        watch.userEffort = 7
        try effort.record(watch)
        var imported = input(origin: .healthImport, start: start(), uuid: uuid)
        imported.userEffort = 3
        imported.estimatedEffort = 6
        imported.averageHR = 128
        imported.activeKcal = 510
        let record = try effort.recordHealthImport(imported)
        XCTAssertEqual(try allRecords().count, 1, "Same UUID enriches the watch row")
        XCTAssertEqual(record.origin, .watch)
        XCTAssertEqual(record.userEffort, 7)
        XCTAssertEqual(record.estimatedEffort, 6)
        XCTAssertEqual(record.avgHR, 128)
        XCTAssertEqual(record.activeKcal, 510)
        XCTAssertEqual(record.load, 7 * 60, accuracy: 1e-9)
    }

    func test_reconcile_supersedesImportWhenWatchRecordArrivesAndNeverDeletes() throws {
        let effort = service()
        let uuid = UUID()
        var imported = input(origin: .healthImport, start: start(), uuid: uuid)
        imported.averageHR = 132
        imported.estimatedEffort = 5
        try effort.recordHealthImport(imported)
        // The watch's own record arrives later through CloudKit as a separate row.
        let watch = WorkoutEffortRecord(activity: .lift, origin: .watch, startDate: start(),
                                        endDate: start().addingTimeInterval(3600), createdAt: now)
        watch.hkWorkoutUUID = uuid.uuidString
        watch.userEffort = 8
        context.insert(watch)
        try context.save()

        XCTAssertEqual(effort.liveRecords(in: DateInterval(start: start(daysAgo: 1), end: start(hour: 23))).count, 1,
                       "Reads collapse duplicates before reconcile runs")
        XCTAssertEqual(try effort.reconcile(), 1)
        let records = try allRecords()
        XCTAssertEqual(records.count, 2, "Reconcile supersedes; it never deletes")
        let live = records.filter { $0.supersededAt == nil }
        XCTAssertEqual(live.count, 1)
        XCTAssertEqual(live.first?.origin, .watch)
        XCTAssertEqual(live.first?.avgHR, 132, "The kept record takes values it lacked")
        XCTAssertEqual(live.first?.estimatedEffort, 5)
        XCTAssertEqual(live.first?.loadBasis, .userEffort)
        XCTAssertEqual(try effort.reconcile(), 0, "Reconcile is idempotent")
    }

    func test_reconcile_matchesPhoneLogToImportByActivityAndStartWindow() throws {
        let effort = service()
        try effort.record(input(.lift, origin: .phone, start: start(), sessionRef: "lift-3"))
        var imported = input(.lift, origin: .healthImport, start: start().addingTimeInterval(90), uuid: UUID())
        imported.averageHR = 120
        try effort.recordHealthImport(imported)
        try effort.recordHealthImport(input(.basketball, origin: .healthImport,
                                            start: start().addingTimeInterval(60), uuid: UUID()))
        XCTAssertEqual(try effort.reconcile(), 1)
        let live = try allRecords().filter { $0.supersededAt == nil }
        XCTAssertEqual(live.count, 2, "Basketball is a different workout")
        let lift = try XCTUnwrap(live.first { $0.activity == .lift })
        XCTAssertEqual(lift.sessionRef, "lift-3")
        XCTAssertNotNil(lift.hkWorkoutUUID, "The phone log gains the Health UUID")
        XCTAssertEqual(lift.avgHR, 120)
    }

    /// Apple's estimate and heart rate arrive with the workout; the user's
    /// own rating (on the watch after the workout, or edited in Fitness) can
    /// reach Health later, so the effort scores are read again until it does.
    func test_healthRead_keepsAskingForTheUsersRating() throws {
        let effort = service()
        let uuid = UUID()
        XCTAssertEqual(effort.healthRead(forHealthKitUUID: uuid), .everything, "No record yet")
        var imported = input(origin: .healthImport, start: start(), uuid: uuid)
        imported.estimatedEffort = 5
        try effort.recordHealthImport(imported)
        XCTAssertEqual(effort.healthRead(forHealthKitUUID: uuid), .everything, "No heart rate yet")
        imported.averageHR = 130
        try effort.recordHealthImport(imported)
        XCTAssertEqual(effort.healthRead(forHealthKitUUID: uuid), .effortScores,
                       "Apple's estimate is stored, the user's rating is not")

        var ratingOnly = input(origin: .healthImport, start: start(), uuid: uuid)
        ratingOnly.userEffort = 8
        let record = try effort.recordHealthImport(ratingOnly)
        XCTAssertEqual(record.loadBasis, .userEffort)
        XCTAssertEqual(record.load, 480, accuracy: 1e-9)
        XCTAssertEqual(record.avgHR, 130, "An effort-only read keeps the heart rate")
        XCTAssertEqual(record.estimatedEffort, 5)
        XCTAssertEqual(effort.healthRead(forHealthKitUUID: uuid), .nothing)
    }

    // MARK: - Reads

    func test_summaryAndDailyLoadsSkipSupersededRecords() throws {
        let effort = service()
        for daysAgo in stride(from: 1, through: 25, by: 3) {
            var value = input(start: start(daysAgo: daysAgo), minutes: 50)
            value.userEffort = 6
            try effort.record(value)
        }
        let stale = try effort.record(input(start: start(daysAgo: 2), minutes: 600, sessionRef: "stale"))
        stale.supersededAt = now
        try context.save()
        XCTAssertNil(effort.summary(asOf: now).ratio, "Tracked history (25 days) does not cover the 4-week window yet")
        // An older record (outside the 4-week window) shows tracking began earlier.
        var older = input(start: start(daysAgo: 40), minutes: 50)
        older.userEffort = 6
        try effort.record(older)
        XCTAssertEqual(effort.historyStart(), start(daysAgo: 40))

        let summary = effort.summary(asOf: now)
        // Sessions 1, 4 days ago fall in the last 7 days: 2 x 300.
        XCTAssertEqual(summary.acuteLoad, 600, accuracy: 1e-9)
        XCTAssertEqual(summary.sessionsLast28Days, 9)
        XCTAssertNotNil(summary.ratio)
        let daily = effort.dailyLoads(in: DateInterval(start: start(daysAgo: 3, hour: 0), end: now))
        XCTAssertEqual(daily.values.reduce(0, +), 300, accuracy: 1e-9)
    }

    /// The first launch imports Health workouts from the week before, but
    /// that week's sessions in the app were never recorded. Tracking starts
    /// when the import was written, so the readiness ratio waits 4 weeks from
    /// the upgrade instead of reading a window that is missing a week.
    func test_historyStart_countsAHealthBackfillFromWhenItWasWritten() throws {
        let upgrade = start(daysAgo: 27, hour: 10)
        let atUpgrade = WorkoutEffortService(modelContext: context, calendar: calendar, now: { upgrade })
        var walk = input(.cardio, origin: .healthImport, start: start(daysAgo: 34), minutes: 30, uuid: UUID())
        walk.userEffort = 3
        try atUpgrade.recordHealthImport(walk)
        // Lifts logged in the app from the upgrade on, each recorded as it ends.
        for daysAgo in stride(from: 26, through: 2, by: -2) {
            let liftStart = start(daysAgo: daysAgo, hour: 18)
            var lift = input(start: liftStart, minutes: 50)
            lift.userEffort = 6
            let atEnd = WorkoutEffortService(modelContext: context, calendar: calendar,
                                             now: { liftStart.addingTimeInterval(50 * 60) })
            try atEnd.record(lift)
        }

        let effort = service()
        XCTAssertEqual(effort.historyStart(), upgrade, "Not the walk's start a week before")
        XCTAssertEqual(WorkoutEffortService.historyStart(of: try allRecords()), upgrade, "Views use the same rule")
        let readiness = effort.summary(asOf: now, includeToday: false)
        XCTAssertNil(readiness.ratio, "The window's first day is before the upgrade")
        XCTAssertEqual(readiness.sessionsLast28Days, 13, "The load itself still counts")
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: now))
        XCTAssertNotNil(effort.summary(asOf: tomorrow, includeToday: false).ratio,
                        "4 weeks after the upgrade the window is covered")
    }

    func test_heartRateProfile_fromProfileDOBObservedMaxAndDailyLogs() throws {
        let effort = service()
        XCTAssertEqual(effort.heartRateProfile(asOf: now), .fallback)

        let profile = UserProfile()
        profile.dob = calendar.date(from: DateComponents(year: 1994, month: 6, day: 1)) ?? .distantPast
        context.insert(profile)
        for daysAgo in 0..<9 {
            let log = DailyLog(date: start(daysAgo: daysAgo), calendar: calendar)
            log.restingHR = 50 + daysAgo
            context.insert(log)
        }
        try context.save()
        var resolved = effort.heartRateProfile(asOf: now)
        XCTAssertEqual(resolved.maxHR, 208 - 0.7 * 31, accuracy: 1e-9)
        XCTAssertEqual(resolved.maxSource, .agePredicted)
        XCTAssertEqual(resolved.restingHR, 53, "Median of the 7 most recent (50...56)")

        var hard = input(start: start(daysAgo: 30))
        hard.maxHR = 196
        try effort.record(hard)
        resolved = effort.heartRateProfile(asOf: now)
        XCTAssertEqual(resolved.maxHR, 196)
        XCTAssertEqual(resolved.maxSource, .observed)

        let later = calendar.date(byAdding: .day, value: 125, to: now) ?? now
        XCTAssertEqual(effort.heartRateProfile(asOf: later).maxSource, .agePredicted,
                       "Observations older than 120 days no longer count")
        XCTAssertEqual(effort.heartRateProfile(asOf: now, dateOfBirth: calendar.date(from: DateComponents(year: 1960, month: 1, day: 1))).maxHR,
                       196, "An explicit date of birth is used, and the observed max still wins")
    }

    func test_resolveDateOfBirth_prefersProfileThenHealth() async throws {
        let effort = service()
        let fake = FakeHealthKitService()
        let healthDOB = Date(timeIntervalSince1970: 800_000_000)
        fake.stubDateOfBirth(healthDOB)
        let fromHealth = await effort.resolveDateOfBirth(healthKit: fake)
        XCTAssertEqual(fromHealth, healthDOB)
        let profile = UserProfile()
        let stored = Date(timeIntervalSince1970: 790_000_000)
        profile.dob = stored
        context.insert(profile)
        let fromProfile = await effort.resolveDateOfBirth(healthKit: fake)
        XCTAssertEqual(fromProfile, stored)
        let none = await effort.resolveDateOfBirth(healthKit: nil)
        XCTAssertEqual(none, stored)
    }
}
