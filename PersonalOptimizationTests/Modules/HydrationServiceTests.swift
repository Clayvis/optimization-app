import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class HydrationServiceTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var service: HydrationService!
    private let jst = TimeZone(identifier: "Asia/Tokyo")!

    private static let fixtureTargets: HydrationTargetsOz = {
        let json = """
        {
          "rest":       { "min": 110, "max": 130, "appliesTo": [3, 7] },
          "lift":       { "min": 140, "max": 160, "appliesTo": [1, 5] },
          "basketball": { "min": 160, "max": 190, "appliesTo": [2, 4] },
          "swim":       { "min": 120, "max": 140, "appliesTo": [3] }
        }
        """.data(using: .utf8)!
        return try! JSONDecoder().decode(HydrationTargetsOz.self, from: json)
    }()

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
        service = HydrationService(modelContext: context, timezone: jst, targets: Self.fixtureTargets)
    }

    override func tearDown() async throws {
        service = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: - dayType

    func test_dayType_monday_isLift() {
        XCTAssertEqual(service.dayType(for: jstDate(2026, 5, 4, 12, 0)), .lift)
    }

    func test_dayType_tuesday_isBasketball() {
        XCTAssertEqual(service.dayType(for: jstDate(2026, 5, 5, 12, 0)), .basketball)
    }

    func test_dayType_wednesday_priorityPicksSwimOverRest() {
        XCTAssertEqual(service.dayType(for: jstDate(2026, 5, 6, 12, 0)), .swim)
    }

    func test_dayType_thursday_isBasketball() {
        XCTAssertEqual(service.dayType(for: jstDate(2026, 5, 7, 12, 0)), .basketball)
    }

    func test_dayType_friday_isLift() {
        XCTAssertEqual(service.dayType(for: jstDate(2026, 5, 8, 12, 0)), .lift)
    }

    func test_dayType_saturday_fallsBackToRest() {
        // Saturday is not in any appliesTo, default to rest.
        XCTAssertEqual(service.dayType(for: jstDate(2026, 5, 9, 12, 0)), .rest)
    }

    func test_dayType_sunday_isRest() {
        XCTAssertEqual(service.dayType(for: jstDate(2026, 5, 10, 12, 0)), .rest)
    }

    /// The user's own call on a day beats the schedule: Train today turns a
    /// scheduled rest day into a training day, and I need a rest day rests a
    /// scheduled training day. The other days keep the schedule.
    func test_dayType_followsTheUsersChoiceForThatDay() throws {
        let sunday = jstDate(2026, 5, 10, 12, 0)
        let monday = jstDate(2026, 5, 4, 12, 0)
        let tuesday = jstDate(2026, 5, 5, 12, 0)

        try service.setDayChoice(.train, for: sunday)
        try service.setDayChoice(.rest, for: monday)
        try service.setDayChoice(.train, for: tuesday)

        XCTAssertEqual(service.dayType(for: sunday), .lift)
        XCTAssertEqual(service.dayChoice(for: sunday), .train)
        XCTAssertEqual(service.dayType(for: monday), .rest)
        XCTAssertEqual(service.dayTypeRange(for: monday), 110...130)
        XCTAssertEqual(service.dayType(for: tuesday), .basketball, "Training keeps the scheduled kind")
        XCTAssertEqual(service.scheduledDayType(for: monday), .lift)
        XCTAssertEqual(service.dayType(for: jstDate(2026, 5, 8, 12, 0)), .lift, "Other days keep the schedule")

        try service.setDayChoice(.train, for: monday)
        XCTAssertEqual(service.dayType(for: monday), .lift, "Each choice replaces the other")
    }

    func test_dayLabel_namesTheUsersChoice() {
        XCTAssertEqual(HydrationView.dayLabel(.lift, choice: .train), "TRAINING DAY")
        XCTAssertEqual(HydrationView.dayLabel(.lift, choice: .rest), "REST DAY")
        XCTAssertEqual(HydrationView.dayLabel(.rest), "REST DAY")
    }

    // MARK: - targetRange

    func test_targetRange_lift_140to160() {
        XCTAssertEqual(service.targetRange(for: jstDate(2026, 5, 4, 12, 0)), 140...160)
    }

    func test_targetRange_basketball_160to190() {
        XCTAssertEqual(service.targetRange(for: jstDate(2026, 5, 5, 12, 0)), 160...190)
    }

    func test_targetRange_swim_120to140() {
        XCTAssertEqual(service.targetRange(for: jstDate(2026, 5, 6, 12, 0)), 120...140)
    }

    // MARK: - logBottle

    func test_logBottle_createsDailyLogWithAmount() throws {
        let date = jstDate(2026, 5, 4, 9, 0)
        try service.logBottle(oz: 16, at: date)

        let logs = try context.fetch(FetchDescriptor<DailyLog>())
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.waterOz, 16)
    }

    func test_logBottle_accumulatesAcrossMultipleCalls() throws {
        let date = jstDate(2026, 5, 4, 9, 0)
        try service.logBottle(oz: 16, at: date)
        try service.logBottle(oz: 24, at: date.addingTimeInterval(3600))
        try service.logBottle(oz: 32, at: date.addingTimeInterval(7200))

        let logs = try context.fetch(FetchDescriptor<DailyLog>())
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.waterOz, 72)
    }

    func test_logBottle_separatesDays() throws {
        let monday = jstDate(2026, 5, 4, 9, 0)
        let tuesday = jstDate(2026, 5, 5, 9, 0)
        try service.logBottle(oz: 16, at: monday)
        try service.logBottle(oz: 24, at: tuesday)

        let logs = try context.fetch(FetchDescriptor<DailyLog>(sortBy: [SortDescriptor(\.date)]))
        XCTAssertEqual(logs.count, 2)
        XCTAssertEqual(logs.first?.waterOz, 16)
        XCTAssertEqual(logs.last?.waterOz, 24)
    }

    // MARK: - logElectrolyte

    func test_logElectrolyte_incrementsCounter() throws {
        let date = jstDate(2026, 5, 4, 9, 0)
        try service.logElectrolyte(at: date)
        try service.logElectrolyte(at: date)
        try service.logElectrolyte(at: date)

        let logs = try context.fetch(FetchDescriptor<DailyLog>())
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs.first?.electrolyteSessions, 3)
    }

    // MARK: - intakeForDay & electrolyteCount

    func test_intakeForDay_emptyDay_returnsZero() {
        XCTAssertEqual(service.intakeForDay(of: jstDate(2026, 5, 4, 12, 0)), 0)
    }

    func test_intakeForDay_returnsLoggedTotal() throws {
        let date = jstDate(2026, 5, 4, 9, 0)
        try service.logBottle(oz: 16, at: date)
        try service.logBottle(oz: 24, at: date)
        XCTAssertEqual(service.intakeForDay(of: date), 40)
    }

    func test_electrolyteCount_returnsLoggedSessions() throws {
        let date = jstDate(2026, 5, 4, 9, 0)
        try service.logElectrolyte(at: date)
        try service.logElectrolyte(at: date)
        XCTAssertEqual(service.electrolyteCount(for: date), 2)
    }

    // MARK: - Edit / delete (M3.7+ pass)

    func test_updateEntry_adjustsDailyLogWaterOz() throws {
        let date = jstDate(2026, 5, 8, 9, 0)
        let log1 = try service.logBeverage(amountOz: 16, beverageType: .water, at: date)
        XCTAssertEqual(log1.waterOz, 16)

        let entries = service.entriesForDay(of: date)
        let entry = try XCTUnwrap(entries.first)

        try service.updateEntry(entry, newAmountOz: 20, newBeverageType: .water)
        let log2 = try XCTUnwrap(service.entriesForDay(of: date).first)
        XCTAssertEqual(log2.amountOz, 20)
        XCTAssertEqual(service.intakeForDay(of: date), 20)
    }

    func test_updateEntry_changingBeverageRecomputesEffectiveOz() throws {
        let date = jstDate(2026, 5, 8, 9, 0)
        _ = try service.logBeverage(amountOz: 10, beverageType: .water, at: date)
        let entry = try XCTUnwrap(service.entriesForDay(of: date).first)

        try service.updateEntry(entry, newAmountOz: 10, newBeverageType: .coffee)
        // Coffee coefficient 0.8 → 8 effective oz.
        XCTAssertEqual(service.intakeForDay(of: date), 8, accuracy: 0.001)
    }

    func test_deleteEntry_rollsBackWaterOz() throws {
        let date = jstDate(2026, 5, 8, 9, 0)
        _ = try service.logBeverage(amountOz: 16, beverageType: .water, at: date)
        _ = try service.logBeverage(amountOz: 8, beverageType: .water, at: date)
        XCTAssertEqual(service.intakeForDay(of: date), 24)

        let entries = service.entriesForDay(of: date)
        let toDelete = try XCTUnwrap(entries.first { $0.amountOz == 16 })
        try service.deleteEntry(toDelete)
        XCTAssertEqual(service.intakeForDay(of: date), 8)
    }

    func test_deleteEntry_electrolyte_decrementsSessionCount() throws {
        let date = jstDate(2026, 5, 8, 9, 0)
        _ = try service.logElectrolyte(at: date, servingOz: 16)
        XCTAssertEqual(service.electrolyteCount(for: date), 1)

        let entry = try XCTUnwrap(service.entriesForDay(of: date).first)
        try service.deleteEntry(entry)
        XCTAssertEqual(service.electrolyteCount(for: date), 0)
    }

    // MARK: - Day type from the user's own schedule

    func test_dayTypeForTrainingModules_basketballThenSwimThenLift() {
        XCTAssertEqual(HydrationTargetsOz.dayType(forTrainingModules: ["lift", "Basketball practice"]), .basketball)
        XCTAssertEqual(HydrationTargetsOz.dayType(forTrainingModules: ["swim", "lift"]), .swim)
        XCTAssertEqual(HydrationTargetsOz.dayType(forTrainingModules: ["strength"]), .lift)
        XCTAssertEqual(HydrationTargetsOz.dayType(forTrainingModules: []), .rest)
    }

    func test_followingSchedule_usesTheUsersTrainingBlocks() {
        let override = ScheduleBlock(dayOfWeek: 4, startTime: "18:00", endTime: "19:00",
                                     activity: "Pickup", type: .training, module: "basketball")
        override.isOverride = true
        let blocks = [
            ScheduleBlock(dayOfWeek: 1, startTime: "17:00", endTime: "18:00", activity: "Lift", type: .training, module: "lift"),
            ScheduleBlock(dayOfWeek: 2, startTime: "18:00", endTime: "20:00", activity: "Hoops", type: .training, module: "basketball"),
            ScheduleBlock(dayOfWeek: 3, startTime: "07:00", endTime: "08:00", activity: "Laps", type: .training, module: "swim"),
            ScheduleBlock(dayOfWeek: 4, startTime: "09:00", endTime: "10:00", activity: "Study", type: .study),
            override
        ]
        let targets = Self.fixtureTargets.followingSchedule(blocks: blocks)
        let scheduled = HydrationService(modelContext: context, timezone: jst, targets: targets)
        XCTAssertEqual(scheduled.dayType(for: jstDate(2026, 5, 4, 12, 0)), .lift)        // Mon
        XCTAssertEqual(scheduled.dayType(for: jstDate(2026, 5, 5, 12, 0)), .basketball)  // Tue
        XCTAssertEqual(scheduled.dayType(for: jstDate(2026, 5, 6, 12, 0)), .swim)        // Wed
        XCTAssertEqual(scheduled.dayType(for: jstDate(2026, 5, 7, 12, 0)), .rest)        // Thu: study and an override only
        XCTAssertEqual(scheduled.dayType(for: jstDate(2026, 5, 9, 12, 0)), .rest)        // Sat
        // Ranges stay the same; only the weekdays move.
        XCTAssertEqual(targets.lift.min, 140)
        XCTAssertEqual(targets.swim.max, 140)
        XCTAssertEqual(targets.rest.appliesTo, [4, 5, 6, 7])
    }

    func test_followingSchedule_noTrainingAtAll_isRestEveryDay() {
        let targets = Self.fixtureTargets.followingSchedule(blocks: [])
        XCTAssertEqual(targets.rest.appliesTo, [1, 2, 3, 4, 5, 6, 7])
        XCTAssertTrue(targets.swim.appliesTo.isEmpty)
    }

    // MARK: - History and the coach summary

    func test_recentDays_newestFirst_withIntakeAndTarget() throws {
        let friday = jstDate(2026, 5, 8, 15, 0)
        _ = try service.logBeverage(amountOz: 20, beverageType: .water, at: friday)
        _ = try service.logBeverage(amountOz: 130, beverageType: .water, at: jstDate(2026, 5, 6, 10, 0))
        _ = try service.logElectrolyte(at: jstDate(2026, 5, 6, 11, 0), servingOz: 16)

        let days = service.recentDays(7, asOf: friday)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days[0].intakeOz, 20, accuracy: 0.001)
        XCTAssertEqual(days[0].targetMinOz, 140)          // Friday is lift
        XCTAssertFalse(days[0].met)
        XCTAssertEqual(days[1].intakeOz, 0)               // Thursday, nothing logged
        XCTAssertEqual(days[2].intakeOz, 149.2, accuracy: 0.001) // electrolytes count 1.2x
        XCTAssertEqual(days[2].targetMinOz, 120)          // Wednesday is swim
        XCTAssertEqual(days[2].electrolyteDrinks, 1)
        XCTAssertTrue(days[2].met)
        XCTAssertGreaterThan(days[0].day, days[1].day)
    }

    func test_coachSummary_emptyWhenNothingLogged() {
        XCTAssertEqual(service.coachSummary(asOf: jstDate(2026, 5, 8, 15, 0)), "")
    }

    func test_coachSummary_reportsTodayAndTheWeek() throws {
        let friday = jstDate(2026, 5, 8, 14, 0)
        _ = try service.logBeverage(amountOz: 20, beverageType: .water, at: friday)
        _ = try service.logBeverage(amountOz: 130, beverageType: .water, at: jstDate(2026, 5, 6, 10, 0))

        let summary = service.coachSummary(asOf: friday)
        // 14:00 is half way through the 6 AM to 10 PM pace: 70 of 140 expected.
        XCTAssertTrue(summary.contains("Hydration today: 20 of 140 oz minimum, 50 oz behind pace"), summary)
        XCTAssertTrue(summary.contains("target met 1/7"), summary)
        XCTAssertTrue(summary.contains("average 130 oz on 1 logged day(s)"), summary)
    }

    func test_paceFraction_runsFromSixAMToTenPM() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        XCTAssertEqual(HydrationRules.paceFraction(at: jstDate(2026, 5, 8, 5, 0), calendar: cal), 0)
        XCTAssertEqual(HydrationRules.paceFraction(at: jstDate(2026, 5, 8, 14, 0), calendar: cal), 0.5, accuracy: 0.0001)
        XCTAssertEqual(HydrationRules.paceFraction(at: jstDate(2026, 5, 8, 23, 0), calendar: cal), 1)
    }

    // MARK: - Helpers

    private func jstDate(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        return cal.date(from: c)!
    }
}
