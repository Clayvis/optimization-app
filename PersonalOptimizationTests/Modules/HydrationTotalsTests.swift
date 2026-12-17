import XCTest
import SwiftData
@testable import PersonalOptimization

/// Hydration with real effort and cross-device totals: the training-adjusted
/// target from WorkoutEffortRecords (Hydration screen, protocol tally, streak
/// and trend history), reconciling DailyLog.waterOz with HydrationEntry rows,
/// the entry-aware DailyLog dedupe, electrolytes as a bottle attribute, and
/// basketball water logged live without double counting.
@MainActor
final class HydrationTotalsTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    private let tokyo = TimeZone(identifier: "Asia/Tokyo") ?? .gmt

    /// Mon/Fri lift 140-160, Tue/Thu basketball 160-190, Wed swim 120-140,
    /// Wed/Sun rest 110-130; Saturday falls back to rest.
    private static let targets = HydrationTargetsOz(
        rest: HydrationTarget(min: 110, max: 130, appliesTo: [3, 7]),
        lift: HydrationTarget(min: 140, max: 160, appliesTo: [1, 5]),
        basketball: HydrationTarget(min: 160, max: 190, appliesTo: [2, 4]),
        swim: HydrationTarget(min: 120, max: 140, appliesTo: [3])
    )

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

    // MARK: - Fixtures

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tokyo
        return cal
    }

    /// May 2026 in Tokyo: the 4th is a Monday (lift), the 9th a Saturday and
    /// the 10th a Sunday (rest).
    private func may(_ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 5, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    private func hydration(now: Date) -> HydrationService {
        HydrationService(modelContext: context, timezone: tokyo, targets: Self.targets, now: { now })
    }

    @discardableResult
    private func effortRecord(start: Date, minutes: Double, effort: Double, createdAt: Date,
                              origin: WorkoutEffortOrigin = .phone, uuid: String? = nil) -> WorkoutEffortRecord {
        let record = WorkoutEffortRecord(activity: .lift, origin: origin, startDate: start,
                                         endDate: start.addingTimeInterval(minutes * 60), title: "Lift",
                                         createdAt: createdAt)
        record.load = effort * minutes
        record.hkWorkoutUUID = uuid
        context.insert(record)
        return record
    }

    @discardableResult
    private func dailyLog(_ day: Date, waterOz: Double) -> DailyLog {
        let log = DailyLog(date: calendar.startOfDay(for: day), calendar: calendar)
        log.waterOz = waterOz
        context.insert(log)
        return log
    }

    private func entry(_ date: Date, oz: Double, _ beverage: BeverageType = .water) {
        context.insert(HydrationEntry(date: date, amountOz: oz, beverageType: beverage))
    }

    private func liveLogs(on day: Date) throws -> [DailyLog] {
        let start = calendar.startOfDay(for: day)
        return try context.fetch(FetchDescriptor<DailyLog>()).filter {
            $0.supersededAt == nil && calendar.isDate($0.date, inSameDayAs: start)
        }
    }

    // MARK: - Training adjustment

    func test_target_withoutRecords_isTheWeekdayTable() throws {
        let service = hydration(now: may(10))
        XCTAssertEqual(service.trainingAdjustmentOz(for: may(10)), 0)
        XCTAssertEqual(service.targetRange(for: may(10)), 110...130)
        XCTAssertEqual(service.targetRange(for: may(4)), 140...160)
        XCTAssertEqual(ProtocolRules.hydrationTargetMin(for: may(10), targets: Self.targets, calendar: calendar,
                                                        modelContext: context), 110)
    }

    func test_restDayWorkout_raisesTarget() throws {
        effortRecord(start: may(10, 9), minutes: 60, effort: 5, createdAt: may(10, 10))
        try context.save()
        let service = hydration(now: may(10, 18))
        XCTAssertEqual(service.trainingAdjustmentOz(for: may(10)), 21)
        XCTAssertEqual(service.targetRange(for: may(10)), 131...151)
        XCTAssertEqual(ProtocolRules.hydrationTargetMin(for: may(10), targets: Self.targets, calendar: calendar,
                                                        modelContext: context), 131)
    }

    func test_liftDayWorkout_isCoveredByTheLiftTarget() throws {
        effortRecord(start: may(4, 9), minutes: 45, effort: 5, createdAt: may(4, 10))
        try context.save()
        let service = hydration(now: may(4, 18))
        XCTAssertEqual(service.trainingAdjustmentOz(for: may(4)), 16)
        XCTAssertEqual(service.targetRange(for: may(4)), 140...160, "110 + 16 is under the lift day's 140")
    }

    func test_longHardSession_capsAt48() throws {
        effortRecord(start: may(10, 9), minutes: 150, effort: 9, createdAt: may(10, 12))
        try context.save()
        XCTAssertEqual(hydration(now: may(10, 18)).targetRange(for: may(10)), 158...178)
    }

    func test_workoutImportedAfterTheDay_doesNotMoveItsTarget() throws {
        effortRecord(start: may(10, 9), minutes: 60, effort: 7, createdAt: may(11, 8))
        try context.save()
        XCTAssertEqual(hydration(now: may(11, 9)).targetRange(for: may(10)), 110...130)
    }

    func test_duplicateAndSupersededRecords_countOnce() throws {
        effortRecord(start: may(10, 9), minutes: 60, effort: 5, createdAt: may(10, 10), origin: .watch, uuid: "ABC")
        effortRecord(start: may(10, 9), minutes: 60, effort: 5, createdAt: may(10, 11), origin: .healthImport, uuid: "abc")
        let old = effortRecord(start: may(10, 15), minutes: 60, effort: 9, createdAt: may(10, 16))
        old.supersededAt = may(10, 17)
        try context.save()
        XCTAssertEqual(hydration(now: may(10, 18)).trainingAdjustmentOz(for: may(10)), 21)
    }

    func test_recentDays_matchesPerDayTargetsAndTraining() throws {
        effortRecord(start: may(10, 9), minutes: 60, effort: 5, createdAt: may(10, 10))
        effortRecord(start: may(8, 9), minutes: 45, effort: 5, createdAt: may(8, 10))
        // Recorded after its day ended: does not move May 6.
        effortRecord(start: may(6, 9), minutes: 60, effort: 5, createdAt: may(7, 10))
        dailyLog(may(10), waterOz: 120)
        dailyLog(may(8), waterOz: 150)
        try context.save()

        let service = hydration(now: may(10, 18))
        let days = service.recentDays(7, asOf: may(10, 18))
        XCTAssertEqual(days.count, 7)
        for summary in days {
            let training = service.trainingAdjustmentOz(for: summary.day)
            XCTAssertEqual(summary.targetMinOz,
                           service.targetRange(for: summary.day, trainingAdjustmentOz: training).lowerBound,
                           "target differs on \(summary.day)")
            XCTAssertEqual(summary.trained, training > 0, "training differs on \(summary.day)")
            XCTAssertEqual(summary.intakeOz, service.intakeForDay(of: summary.day), accuracy: 0.001)
        }
        XCTAssertEqual(days[0].targetMinOz, 131)
        XCTAssertTrue(days[0].trained)
        XCTAssertEqual(days[0].intakeOz, 120, accuracy: 0.001)
        XCTAssertFalse(days[4].trained, "a workout stored after its day ended does not count for it")
    }

    func test_protocolTally_usesTheRaisedTarget() throws {
        dailyLog(may(10), waterOz: 120)
        try context.save()
        let summary = DailySummaryService(modelContext: context, timezone: tokyo, hydrationTargets: Self.targets)
        XCTAssertEqual(summary.todayProtocol(asOf: may(10, 20)).domains.first { $0.domain == .hydration }?.completed,
                       true)

        effortRecord(start: may(10, 9), minutes: 60, effort: 7, createdAt: may(10, 10))
        try context.save()
        XCTAssertEqual(summary.todayProtocol(asOf: may(10, 20)).domains.first { $0.domain == .hydration }?.completed,
                       false, "110 + 30 oz of training needs 140")
    }

    func test_streakHistory_unchangedWithoutRecords_andForLateImports() throws {
        dailyLog(may(9), waterOz: 120)
        dailyLog(may(10), waterOz: 120)
        try context.save()
        let streaks = StreakService(modelContext: context, timezone: tokyo, hydrationTargets: Self.targets)
        let before = try streaks.completedDays(domain: .hydration, asOf: may(10, 20))
        XCTAssertEqual(before, [calendar.startOfDay(for: may(9)), calendar.startOfDay(for: may(10))])

        // A workout from the 10th that only arrived on the 11th leaves the 10th alone.
        effortRecord(start: may(10, 9), minutes: 60, effort: 7, createdAt: may(11, 8))
        try context.save()
        XCTAssertEqual(try streaks.completedDays(domain: .hydration, asOf: may(11, 20)), before)

        // Training the app knew about on the 9th raises the 9th to 140.
        effortRecord(start: may(9, 9), minutes: 60, effort: 7, createdAt: may(9, 10))
        try context.save()
        XCTAssertEqual(try streaks.completedDays(domain: .hydration, asOf: may(11, 20)),
                       [calendar.startOfDay(for: may(10))])
    }

    func test_trendMissRatio_unchangedWithoutRecords() throws {
        dailyLog(may(9), waterOz: 120)
        dailyLog(may(10), waterOz: 120)
        try context.save()
        let range = DateRange(start: calendar.startOfDay(for: may(9)), end: calendar.startOfDay(for: may(10)))
        let trends = TrendAnalyticsService(modelContext: context, timezone: tokyo, hydrationTargets: Self.targets)
        XCTAssertEqual(trends.summaryForCoach(over: range).hydrationMissRatio, 0)

        effortRecord(start: may(10, 9), minutes: 60, effort: 7, createdAt: may(10, 10))
        try context.save()
        let fresh = TrendAnalyticsService(modelContext: context, timezone: tokyo, hydrationTargets: Self.targets)
        XCTAssertEqual(fresh.summaryForCoach(over: range).hydrationMissRatio, 0.5, accuracy: 1e-9)
    }

    // MARK: - Reconciling day totals

    func test_logToday_restoresOuncesLostToAnOverwrittenCounter() throws {
        // The watch's 8 oz entry arrived, but the phone's counter write won.
        entry(may(10, 8), oz: 16)
        entry(may(10, 9), oz: 8)
        dailyLog(may(10), waterOz: 16)
        try context.save()

        let service = hydration(now: may(10, 12))
        try service.logBottle(oz: 8, at: may(10, 12))
        XCTAssertEqual(service.intakeForDay(of: may(10)), 32)
    }

    func test_reconcileRecentDays_bringsTodayToTheEntrySum() throws {
        entry(may(10, 8), oz: 16)
        entry(may(10, 9), oz: 10, .coffee)
        dailyLog(may(10), waterOz: 40)
        try context.save()

        let service = hydration(now: may(10, 12))
        XCTAssertTrue(try service.reconcileRecentDays())
        XCTAssertEqual(service.intakeForDay(of: may(10)), 24, accuracy: 1e-9, "16 water + 10 coffee x 0.8")
        XCTAssertFalse(try service.reconcileRecentDays(), "Already in line: no second write")
    }

    func test_reconcile_olderDaysAreOnlyRaised() throws {
        entry(may(8, 9), oz: 24)
        dailyLog(may(8), waterOz: 40)
        entry(may(7, 9), oz: 24)
        dailyLog(may(7), waterOz: 10)
        try context.save()

        let service = hydration(now: may(10, 12))
        XCTAssertFalse(service.reconcileWaterTotal(for: may(8)))
        XCTAssertEqual(service.intakeForDay(of: may(8)), 40, "Never lowered on an older day")
        XCTAssertTrue(service.reconcileWaterTotal(for: may(7)))
        XCTAssertEqual(service.intakeForDay(of: may(7)), 24)
    }

    func test_reconcile_daysWithoutEntriesAreLeftAlone() throws {
        dailyLog(may(10), waterOz: 50)
        try context.save()

        let service = hydration(now: may(10, 12))
        XCTAssertFalse(try service.reconcileRecentDays())
        XCTAssertEqual(service.intakeForDay(of: may(10)), 50)
        XCTAssertTrue(try liveLogs(on: may(9)).isEmpty, "No row is created for a day with nothing logged")
    }

    func test_deleteToday_matchesTheRemainingEntries() throws {
        let service = hydration(now: may(10, 12))
        try service.logBottle(oz: 16, at: may(10, 8))
        try service.logBottle(oz: 8, at: may(10, 9))
        let log = try XCTUnwrap(liveLogs(on: may(10)).first)
        log.waterOz = 100   // a stale counter written by another device
        try context.save()

        let eight = try XCTUnwrap(service.entriesForDay(of: may(10)).first { $0.amountOz == 8 })
        try service.deleteEntry(eight)
        XCTAssertEqual(service.intakeForDay(of: may(10)), 16)
    }

    // MARK: - Dedupe

    func test_dedupe_withEntries_doesNotDoubleCountReconciledRows() throws {
        entry(may(10, 8), oz: 16)
        entry(may(10, 9), oz: 8)
        dailyLog(may(10), waterOz: 24)
        dailyLog(may(10), waterOz: 24)
        try context.save()

        XCTAssertEqual(try DailyLogStore(modelContext: context, calendar: calendar).dedupe(), 1)
        let live = try liveLogs(on: may(10))
        XCTAssertEqual(live.count, 1)
        XCTAssertEqual(live.first?.waterOz, 24)
    }

    func test_dedupe_withoutEntries_stillAddsRows() throws {
        dailyLog(may(9), waterOz: 16)
        dailyLog(may(9), waterOz: 8)
        try context.save()

        try DailyLogStore(modelContext: context, calendar: calendar).dedupe()
        XCTAssertEqual(try liveLogs(on: may(9)).first?.waterOz, 24)
    }

    func test_dedupe_keepsTheSameRowWhicheverDeviceRunsIt() throws {
        // The phone sees its own row first, the watch sees its own first;
        // both must keep the row with the smaller row ID.
        for phoneFirst in [true, false] {
            container = try InMemoryContainer.make()
            context = container.mainContext
            let phoneRow = DailyLog(date: may(10), calendar: calendar)
            phoneRow.setMetadata(DailyLogStore.rowIDKey, value: "B-phone")
            phoneRow.japaneseMinutes = 20
            let watchRow = DailyLog(date: may(10), calendar: calendar)
            watchRow.setMetadata(DailyLogStore.rowIDKey, value: "A-watch")
            watchRow.guitarMinutes = 15
            for row in phoneFirst ? [phoneRow, watchRow] : [watchRow, phoneRow] { context.insert(row) }
            try context.save()

            try DailyLogStore(modelContext: context, calendar: calendar).dedupe()
            let live = try liveLogs(on: may(10))
            XCTAssertEqual(live.count, 1)
            XCTAssertEqual(live.first?.metadata(DailyLogStore.rowIDKey, as: String.self), "A-watch")
            XCTAssertEqual(live.first?.japaneseMinutes, 20)
            XCTAssertEqual(live.first?.guitarMinutes, 15)
        }
    }

    func test_newRows_getARowID() throws {
        let row = DailyLogStore(modelContext: context, calendar: calendar).upsert(for: may(10))
        XCTAssertNotNil(row.metadata(DailyLogStore.rowIDKey, as: String.self))
    }

    func test_dedupeThenReconcile_repairsTodaysSplitRows() throws {
        // Phone and watch each made today's row and each counted its own drink.
        entry(may(10, 8), oz: 16)
        entry(may(10, 9), oz: 8)
        dailyLog(may(10), waterOz: 16)
        dailyLog(may(10), waterOz: 30)   // the watch's row also holds a stale 22
        try context.save()

        try DailyLogStore(modelContext: context, calendar: calendar).dedupe()
        try hydration(now: may(10, 12)).reconcileRecentDays()
        let live = try liveLogs(on: may(10))
        XCTAssertEqual(live.count, 1)
        XCTAssertEqual(live.first?.waterOz, 24)
    }

    // MARK: - Electrolytes are part of a bottle

    func test_logElectrolyte_isOneBottleCountedOnce() throws {
        let service = hydration(now: may(10, 12))
        try service.logElectrolyte(at: may(10, 10), servingOz: 24)

        let entries = service.entriesForDay(of: may(10))
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.amountOz, 24)
        XCTAssertEqual(entries.first?.beverageType, .electrolyte)
        XCTAssertEqual(service.intakeForDay(of: may(10)), 24 * 1.2, accuracy: 1e-9)
        XCTAssertEqual(service.electrolyteCount(for: may(10)), 1)
    }

    func test_electrolyteDrinkFromQuickLog_countsAServing() throws {
        let service = hydration(now: may(10, 12))
        try service.logBeverage(amountOz: 16, beverageType: .electrolyte, at: may(10, 10))
        XCTAssertEqual(service.electrolyteCount(for: may(10)), 1)
        XCTAssertEqual(service.entriesForDay(of: may(10)).count, 1)
    }

    func test_updateEntry_beverageChangeKeepsElectrolyteCountRight() throws {
        let service = hydration(now: may(10, 12))
        try service.logBottle(oz: 16, at: may(10, 10))
        let bottle = try XCTUnwrap(service.entriesForDay(of: may(10)).first)

        try service.updateEntry(bottle, newAmountOz: 16, newBeverageType: .electrolyte)
        XCTAssertEqual(service.electrolyteCount(for: may(10)), 1)
        XCTAssertEqual(service.intakeForDay(of: may(10)), 16 * 1.2, accuracy: 1e-9)

        try service.updateEntry(bottle, newAmountOz: 16, newBeverageType: .water)
        XCTAssertEqual(service.electrolyteCount(for: may(10)), 0)
        XCTAssertEqual(service.intakeForDay(of: may(10)), 16, accuracy: 1e-9)
    }

    // MARK: - Basketball water

    /// Noon on a fixed day in the service's own time zone (BasketballService
    /// keys its DailyLog on the user's calendar).
    private func courtStart() -> Date {
        let cal = UserCalendar.current(modelContext: context)
        let day = cal.startOfDay(for: Date(timeIntervalSince1970: 1_778_000_000))
        return cal.date(byAdding: .hour, value: 12, to: day) ?? day
    }

    private func courtHydration(now: Date) -> HydrationService {
        HydrationService(modelContext: context, timezone: UserCalendar.timezone(modelContext: context),
                         targets: Self.targets, now: { now })
    }

    func test_basketballWater_loggedLive_countsOnce() throws {
        let start = courtStart()
        let water = courtHydration(now: start.addingTimeInterval(1_800))
        let basketball = BasketballService(modelContext: context)
        let game = try basketball.startSession(at: start)

        try basketball.logSessionWater(game, oz: 8, hydration: water, at: start.addingTimeInterval(300))
        try basketball.logSessionWater(game, oz: 8, hydration: water, at: start.addingTimeInterval(600))
        try water.logBottle(oz: 12, at: start.addingTimeInterval(900))   // logged on the Hydration page
        XCTAssertEqual(water.intakeForDay(of: start), 28, "Each tap reaches the day total right away")
        XCTAssertEqual(basketball.sessionWaterOz(game, through: start.addingTimeInterval(1_200)), 28)

        try basketball.endSession(game, endTime: start.addingTimeInterval(1_800), achillesPostScore: nil,
                                  hydrationOz: 0)
        XCTAssertEqual(game.hydrationOz, 28)
        XCTAssertEqual(water.entriesForDay(of: start).count, 3, "Ending adds no extra entry")
        XCTAssertEqual(water.intakeForDay(of: start), 28)
    }

    func test_basketballUndo_removesOnlyItsOwnLatestEntry() throws {
        let start = courtStart()
        let water = courtHydration(now: start.addingTimeInterval(1_800))
        let basketball = BasketballService(modelContext: context)
        let game = try basketball.startSession(at: start)

        try basketball.logSessionWater(game, oz: 8, hydration: water, at: start.addingTimeInterval(300))
        try water.logBottle(oz: 12, at: start.addingTimeInterval(360))
        try basketball.logSessionWater(game, oz: 8, hydration: water, at: start.addingTimeInterval(420))

        let later = start.addingTimeInterval(600)
        XCTAssertTrue(try basketball.undoSessionWater(game, hydration: water, now: later))
        XCTAssertEqual(basketball.sessionWaterOz(game, through: later), 20)
        XCTAssertTrue(try basketball.undoSessionWater(game, hydration: water, now: later))
        XCTAssertEqual(basketball.sessionWaterOz(game, through: later), 12)
        XCTAssertFalse(try basketball.undoSessionWater(game, hydration: water, now: later),
                       "Water logged on the Hydration page is not removed")
        XCTAssertEqual(water.intakeForDay(of: start), 12)
    }

    func test_basketballLegacyBridge_addsOnlyTheUnloggedWater() throws {
        let start = courtStart()
        let water = courtHydration(now: start.addingTimeInterval(1_800))
        let basketball = BasketballService(modelContext: context)
        let game = try basketball.startSession(at: start)

        try basketball.logSessionWater(game, oz: 8, hydration: water, at: start.addingTimeInterval(300))
        try basketball.endSession(game, endTime: start.addingTimeInterval(1_800), achillesPostScore: nil,
                                  hydrationOz: 16)
        XCTAssertEqual(game.hydrationOz, 24)
        XCTAssertEqual(water.intakeForDay(of: start), 24)
    }
}
