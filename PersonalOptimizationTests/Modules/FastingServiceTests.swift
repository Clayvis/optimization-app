import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class FastingServiceTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!
    private var service: FastingService!
    private var profile: UserProfile!
    private let jst = TimeZone(identifier: "Asia/Tokyo")!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
        profile = UserProfile(name: "Test", dob: Date(timeIntervalSince1970: 764985600), sex: "male")
        // 21:00 to 09:00 the next morning, set in Settings > Daily plan > Fasting.
        profile.fastWindowStartHour = 21
        profile.fastWindowEndHour = 9
        context.insert(profile)
        try context.save()
        service = FastingService(modelContext: context, timezone: jst)
    }

    override func tearDown() async throws {
        service = nil
        profile = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: - windowStartingOnDay

    func test_windowStartingOnDay_usesTheProfileHours_endingNextMorning() {
        // Monday 2026-05-04 12:00 JST
        let monday = jstDate(2026, 5, 4, 12, 0)
        let window = service.windowStartingOnDay(of: monday, profile: profile)
        XCTAssertEqual(window.label, "daily")
        XCTAssertEqual(jstHourMinute(window.start), HM(h: 21, m: 0))
        XCTAssertEqual(jstHourMinute(window.end), HM(h: 9, m: 0))
        // End must be on the day AFTER start.
        let cal = Calendar(identifier: .gregorian)
        XCTAssertEqual(cal.dateComponents(in: jst, from: window.end).day, 5)
    }

    func test_windowStartingOnDay_isTheSameEveryDayOfTheWeek() {
        // Wednesday was a non-training day under the old Weeks 1-2 rollout.
        let wednesday = jstDate(2026, 5, 6, 12, 0)
        let window = service.windowStartingOnDay(of: wednesday, profile: profile)
        XCTAssertEqual(jstHourMinute(window.start), HM(h: 21, m: 0))
        XCTAssertEqual(jstHourMinute(window.end), HM(h: 9, m: 0))
    }

    func test_windowStartingOnDay_followsChangedHours() {
        profile.fastWindowStartHour = 22
        profile.fastWindowEndHour = 10
        let monday = jstDate(2026, 5, 4, 12, 0)
        let window = service.windowStartingOnDay(of: monday, profile: profile)
        XCTAssertEqual(jstHourMinute(window.start), HM(h: 22, m: 0))
        XCTAssertEqual(jstHourMinute(window.end), HM(h: 10, m: 0))
    }

    func test_windowStartingOnDay_laterEndHourEndsTheSameDay() {
        profile.fastWindowStartHour = 8
        profile.fastWindowEndHour = 20
        let monday = jstDate(2026, 5, 4, 6, 0)
        let window = service.windowStartingOnDay(of: monday, profile: profile)
        XCTAssertEqual(jstHourMinute(window.start), HM(h: 8, m: 0))
        XCTAssertEqual(jstHourMinute(window.end), HM(h: 20, m: 0))
        let cal = Calendar(identifier: .gregorian)
        XCTAssertEqual(cal.dateComponents(in: jst, from: window.end).day, 4)
    }

    // MARK: - currentWindow & state

    func test_state_insideTrainingWindow_returnsFasting() {
        // Mon 22:00 JST is inside Mon 21:00-Tue 09:00 fast.
        let date = jstDate(2026, 5, 4, 22, 0)
        XCTAssertEqual(service.state(at: date, profile: profile), .fasting)
        XCTAssertEqual(service.currentWindow(at: date, profile: profile)?.label, "daily")
    }

    func test_state_acrossMidnight_stillFasting() {
        // Tue 02:00 JST — within Mon-night fast.
        let date = jstDate(2026, 5, 5, 2, 0)
        XCTAssertEqual(service.state(at: date, profile: profile), .fasting)
        XCTAssertEqual(service.currentWindow(at: date, profile: profile)?.label, "daily")
    }

    func test_state_atFastStart_isFasting() {
        let date = jstDate(2026, 5, 4, 21, 0)
        XCTAssertEqual(service.state(at: date, profile: profile), .fasting)
    }

    func test_state_atFastEnd_isFasting() {
        // Tue 09:00 — last second of Mon fast (inclusive end).
        let date = jstDate(2026, 5, 5, 9, 0)
        XCTAssertEqual(service.state(at: date, profile: profile), .fasting)
    }

    func test_state_outsideAllWindows_isEating() {
        // Wed 12:00 — between Tue fast (ended 09:00 Wed via Tue window) and Wed 21:00 fast.
        let date = jstDate(2026, 5, 6, 12, 0)
        XCTAssertEqual(service.state(at: date, profile: profile), .eating)
        XCTAssertNil(service.currentWindow(at: date, profile: profile))
    }

    // MARK: - elapsed / remaining

    func test_elapsedFasting_returnsZero_whenEating() {
        let date = jstDate(2026, 5, 6, 12, 0)
        XCTAssertEqual(service.elapsedFasting(at: date, profile: profile), 0)
    }

    func test_elapsedFasting_returnsCorrectInterval_whenFasting() {
        // Mon 23:00 = 2 hours into Mon 21:00 fast.
        let date = jstDate(2026, 5, 4, 23, 0)
        XCTAssertEqual(service.elapsedFasting(at: date, profile: profile), 7200, accuracy: 1)
    }

    func test_remainingInFast_isNil_whenEating() {
        let date = jstDate(2026, 5, 6, 12, 0)
        XCTAssertNil(service.remainingInFast(at: date, profile: profile))
    }

    func test_remainingInFast_returnsCorrectInterval_whenFasting() throws {
        // Mon 23:00 — 10 hours until Tue 09:00 end.
        let date = jstDate(2026, 5, 4, 23, 0)
        let remaining = try XCTUnwrap(service.remainingInFast(at: date, profile: profile))
        XCTAssertEqual(remaining, 10 * 3600, accuracy: 1)
    }

    // MARK: - nextWindow

    func test_nextWindow_returnsTodayWindow_whenBeforeStart() {
        // Mon 12:00. Next fast starts Mon 21:00.
        let date = jstDate(2026, 5, 4, 12, 0)
        let next = service.nextWindow(after: date, profile: profile)
        XCTAssertEqual(jstHourMinute(next.start), HM(h: 21, m: 0))
        XCTAssertEqual(next.label, "daily")
    }

    func test_nextWindow_returnsTomorrowWindow_whenAfterStart() {
        // Mon 22:00, already inside tonight's fast. Next window is Tue's.
        let date = jstDate(2026, 5, 4, 22, 0)
        let next = service.nextWindow(after: date, profile: profile)
        // Every day uses the same 21:00 start.
        let cal = Calendar(identifier: .gregorian)
        XCTAssertEqual(cal.dateComponents(in: jst, from: next.start).day, 5)
        XCTAssertEqual(next.label, "daily")
    }

    // MARK: - logEarlyBreak

    func test_logEarlyBreak_updatesDailyLog() throws {
        // Mon 23:00, fast started 21:00. Break at 23:00.
        let date = jstDate(2026, 5, 4, 23, 0)
        try service.logEarlyBreak(at: date, reason: "social dinner", profile: profile)

        let logs = try context.fetch(FetchDescriptor<DailyLog>())
        XCTAssertEqual(logs.count, 1)
        XCTAssertTrue(logs.first?.fastBrokeEarly ?? false)
        XCTAssertEqual(logs.first?.fastBreakReason, "social dinner")
        XCTAssertNotNil(logs.first?.fastStart)
        XCTAssertNotNil(logs.first?.fastEnd)
    }

    func test_logEarlyBreak_whenEating_throwsNoActiveFast() throws {
        let date = jstDate(2026, 5, 6, 12, 0)
        XCTAssertThrowsError(try service.logEarlyBreak(at: date, reason: "x", profile: profile)) { error in
            guard case FastingError.noActiveFast = error else {
                XCTFail("Expected noActiveFast, got \(error)")
                return
            }
        }
    }

    // MARK: - Helpers

    private func jstDate(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        return cal.date(from: c)!
    }

    // MARK: - Manual fast (M3.7+ pass)

    func test_startManualFast_outsideScheduledWindow_marksLogStarted() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        // Friday 14:00 — well outside any 21:00/22:00 fast window.
        let now = cal.date(from: DateComponents(year: 2026, month: 5, day: 8, hour: 14))!
        let log = try service.startManualFast(at: now, profile: profile)
        XCTAssertEqual(log.fastStart, now)
        XCTAssertNil(log.fastEnd)
        XCTAssertEqual(service.state(at: now, profile: profile), .fasting)
    }

    func test_endManualFast_setsFastEnd_andTransitionsToEating() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        let start = cal.date(from: DateComponents(year: 2026, month: 5, day: 8, hour: 14))!
        let end = cal.date(from: DateComponents(year: 2026, month: 5, day: 8, hour: 18))!
        _ = try service.startManualFast(at: start, profile: profile)
        let log = try service.endManualFast(at: end, reason: "Hungry")
        XCTAssertEqual(log.fastEnd, end)
        XCTAssertEqual(log.fastBreakReason, "Hungry")
        XCTAssertTrue(log.fastBrokeEarly)
        XCTAssertEqual(service.state(at: end, profile: profile), .eating)
    }

    func test_startManualFast_whenAlreadyFasting_throws() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        let start = cal.date(from: DateComponents(year: 2026, month: 5, day: 8, hour: 14))!
        _ = try service.startManualFast(at: start, profile: profile)
        XCTAssertThrowsError(try service.startManualFast(at: start.addingTimeInterval(60), profile: profile)) { err in
            XCTAssertTrue(err is FastingError)
        }
    }

    func test_endManualFast_acrossMidnight_findsYesterdaysOpenFast() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        // Started Thursday 22:30 JST.
        let start = cal.date(from: DateComponents(year: 2026, month: 5, day: 7, hour: 22, minute: 30))!
        // Ending Friday 06:30 JST — different day.
        let end = cal.date(from: DateComponents(year: 2026, month: 5, day: 8, hour: 6, minute: 30))!
        _ = try service.startManualFast(at: start, profile: profile)
        XCTAssertNoThrow(try service.endManualFast(at: end))
        let log = service.activeFastWindow(at: end, profile: profile)
        XCTAssertNil(log, "Fast should be ended after explicit endManualFast")
    }

    /// A manual fast's window ends the plan's length after its start (what a
    /// pinned Lock Screen countdown shows), not one hour after "now".
    func test_activeFastWindow_manualFast_endsPlanLengthAfterStart() throws {
        let start = jstDate(2026, 5, 8, 14, 0)
        _ = try service.startManualFast(at: start, profile: profile)
        // Settings' 21:00 to 09:00 window is a 12-hour plan.
        let early = try XCTUnwrap(service.activeFastWindow(at: start.addingTimeInterval(3600), profile: profile))
        XCTAssertEqual(early.label, "manual")
        XCTAssertEqual(early.start, start)
        XCTAssertEqual(early.end, start.addingTimeInterval(12 * 3600))
        // The end does not move as time passes.
        let later = try XCTUnwrap(service.activeFastWindow(at: start.addingTimeInterval(5 * 3600), profile: profile))
        XCTAssertEqual(later.end, early.end)

        FastingPlan(enabled: true, startMinute: 20 * 60, lengthMinutes: 18 * 60, trainsFasted: false).write(to: profile)
        let afterPlanChange = try XCTUnwrap(service.activeFastWindow(at: start.addingTimeInterval(3600), profile: profile))
        XCTAssertEqual(afterPlanChange.end, start.addingTimeInterval(18 * 3600))
    }

    func test_endManualFast_whenNoneOpen_throwsNoActiveFast() {
        XCTAssertThrowsError(try service.endManualFast()) { err in
            guard let fastErr = err as? FastingError else {
                XCTFail("Expected FastingError, got \(err)")
                return
            }
            switch fastErr {
            case .noActiveFast: break
            default: XCTFail("Expected .noActiveFast, got \(fastErr)")
            }
        }
    }

    // MARK: - FastingPlan

    func test_plan_readsTheOldSettingsHours() {
        let plan = FastingPlan.read(from: profile)
        XCTAssertTrue(plan.enabled)
        XCTAssertEqual(plan.startMinute, 21 * 60)
        XCTAssertEqual(plan.lengthMinutes, 12 * 60)
        XCTAssertNil(plan.trainsFasted)
    }

    func test_plan_textsForASixteenHourFast() {
        let plan = FastingPlan(enabled: true, startMinute: 22 * 60, lengthMinutes: 16 * 60, trainsFasted: false)
        // The summary follows the device's 12 or 24-hour clock.
        if FastingPlan.usesTwentyFourHourClock {
            XCTAssertEqual(plan.summary, "22:00 to 14:00, 16 hours")
            XCTAssertEqual(plan.eatingWindowText, "Eating 14:00 to 22:00")
        } else {
            XCTAssertEqual(plan.summary, "10 PM to 2 PM, 16 hours")
            XCTAssertEqual(plan.eatingWindowText, "Eating 2 PM to 10 PM")
        }
        XCTAssertEqual(plan.ratioText, "16:8")
        // The coach always reads a 12-hour clock.
        XCTAssertTrue(plan.coachLine.contains("10 PM to 2 PM"), plan.coachLine)
        XCTAssertTrue(plan.coachLine.contains("eating 2 pm to 10 pm"), plan.coachLine)
        XCTAssertTrue(plan.coachLine.contains("does not train fasted"), plan.coachLine)
    }

    func test_plan_halfHoursAndClockText() {
        let plan = FastingPlan(enabled: true, startMinute: 22 * 60 + 30, lengthMinutes: 16 * 60 + 30, trainsFasted: nil)
        XCTAssertEqual(plan.ratioText, "16.5 h")
        XCTAssertEqual(plan.lengthText, "16.5 hours")
        XCTAssertEqual(FastingPlan.clockText(22 * 60 + 30, twentyFourHour: false), "10:30 PM")
        XCTAssertEqual(FastingPlan.clockText(0, twentyFourHour: false), "12 AM")
        XCTAssertEqual(FastingPlan.clockText(12 * 60, twentyFourHour: false), "12 PM")
    }

    func test_plan_clockText_onA24HourClock() {
        XCTAssertEqual(FastingPlan.clockText(22 * 60 + 30, twentyFourHour: true), "22:30")
        XCTAssertEqual(FastingPlan.clockText(0, twentyFourHour: true), "00:00")
        XCTAssertEqual(FastingPlan.clockText(9 * 60, twentyFourHour: true), "09:00")
    }

    func test_plan_offSaysSo() {
        let plan = FastingPlan(enabled: false, startMinute: 20 * 60, lengthMinutes: 16 * 60, trainsFasted: nil)
        XCTAssertEqual(plan.summary, "Fasting is off")
        XCTAssertFalse(plan.isFasting(atMinute: 23 * 60))
    }

    func test_plan_isFasting_wrapsPastMidnight() {
        let plan = FastingPlan(enabled: true, startMinute: 22 * 60, lengthMinutes: 16 * 60, trainsFasted: nil)
        XCTAssertTrue(plan.isFasting(atMinute: 23 * 60))
        XCTAssertTrue(plan.isFasting(atMinute: 0))
        XCTAssertTrue(plan.isFasting(atMinute: 13 * 60 + 59))
        XCTAssertFalse(plan.isFasting(atMinute: 14 * 60))
        XCTAssertFalse(plan.isFasting(atMinute: 21 * 60 + 59))
    }

    func test_plan_normalizesOutOfRangeValues() {
        XCTAssertEqual(FastingPlan(enabled: true, startMinute: -60, lengthMinutes: 10, trainsFasted: nil).startMinute, 23 * 60)
        XCTAssertEqual(FastingPlan(enabled: true, startMinute: 0, lengthMinutes: 10, trainsFasted: nil).lengthMinutes, 60)
        XCTAssertEqual(FastingPlan(enabled: true, startMinute: 0, lengthMinutes: 2000, trainsFasted: nil).lengthMinutes, 23 * 60)
    }

    func test_plan_writeThenRead_roundTripsAndKeepsOldHoursInStep() {
        let plan = FastingPlan(enabled: true, startMinute: 22 * 60, lengthMinutes: 16 * 60, trainsFasted: false)
        plan.write(to: profile)
        XCTAssertEqual(FastingPlan.read(from: profile), plan)
        XCTAssertEqual(profile.fastWindowStartHour, 22)
        XCTAssertEqual(profile.fastWindowEndHour, 14)
    }

    // MARK: - Windows from the plan

    func test_window_followsThePlansStartAndLength() {
        FastingPlan(enabled: true, startMinute: 22 * 60 + 30, lengthMinutes: 16 * 60, trainsFasted: false).write(to: profile)
        let window = service.windowStartingOnDay(of: jstDate(2026, 5, 4, 12, 0), profile: profile)
        XCTAssertEqual(jstHourMinute(window.start), HM(h: 22, m: 30))
        XCTAssertEqual(jstHourMinute(window.end), HM(h: 14, m: 30))
        XCTAssertEqual(window.end.timeIntervalSince(window.start), 16 * 3600)
    }

    func test_fastingOff_hasNoCurrentWindow() {
        FastingPlan(enabled: false, startMinute: 21 * 60, lengthMinutes: 12 * 60, trainsFasted: nil).write(to: profile)
        let mondayNight = jstDate(2026, 5, 4, 23, 0)
        XCTAssertNil(service.currentWindow(at: mondayNight, profile: profile))
        XCTAssertEqual(service.state(at: mondayNight, profile: profile), .eating)
    }

    // MARK: - Finished scheduled fasts

    func test_recordFinishedScheduledFast_creditsTheLatestWindowOnce() throws {
        // Mon 21:00 to Tue 09:00 has ended by Tue 10:00.
        let tuesday = jstDate(2026, 5, 5, 10, 0)
        XCTAssertTrue(try service.recordFinishedScheduledFast(asOf: tuesday, profile: profile))
        XCTAssertFalse(try service.recordFinishedScheduledFast(asOf: tuesday, profile: profile))

        let fasts = service.recentFasts(days: 7, asOf: tuesday)
        XCTAssertEqual(fasts.count, 1)
        let fast = try XCTUnwrap(fasts.first)
        XCTAssertEqual(fast.hours, 12, accuracy: 0.001)
        XCTAssertFalse(fast.brokeEarly)
        XCTAssertEqual(jstHourMinute(fast.start), HM(h: 21, m: 0))
    }

    func test_recordFinishedScheduledFast_waitsForTheFastToEnd() throws {
        let tuesdayMorning = jstDate(2026, 5, 5, 8, 0)
        XCTAssertFalse(try service.recordFinishedScheduledFast(asOf: tuesdayMorning, profile: profile))
        XCTAssertTrue(service.recentFasts(days: 7, asOf: tuesdayMorning).isEmpty)
    }

    func test_recordFinishedScheduledFast_keepsAnEarlyBreak() throws {
        try service.logEarlyBreak(at: jstDate(2026, 5, 5, 7, 0), reason: "Breakfast", profile: profile)
        let tuesday = jstDate(2026, 5, 5, 10, 0)
        XCTAssertFalse(try service.recordFinishedScheduledFast(asOf: tuesday, profile: profile))
        let fast = try XCTUnwrap(service.recentFasts(days: 7, asOf: tuesday).first)
        XCTAssertTrue(fast.brokeEarly)
        XCTAssertEqual(fast.hours, 10, accuracy: 0.001)
    }

    func test_recordFinishedScheduledFast_skipsWhenFastingIsOff() throws {
        FastingPlan(enabled: false, startMinute: 21 * 60, lengthMinutes: 12 * 60, trainsFasted: nil).write(to: profile)
        XCTAssertFalse(try service.recordFinishedScheduledFast(asOf: jstDate(2026, 5, 5, 10, 0), profile: profile))
    }

    // MARK: - Second fast on the same day

    /// A fast logged earlier in the day does not end tonight's scheduled
    /// fast: the scheduled window still shows.
    func test_earlierClosedFast_doesNotEndTonightsScheduledFast() throws {
        _ = try service.startManualFast(at: jstDate(2026, 5, 8, 10, 0), profile: profile)
        _ = try service.endManualFast(at: jstDate(2026, 5, 8, 12, 0))
        let tonight = jstDate(2026, 5, 8, 22, 0)
        let window = try XCTUnwrap(service.activeFastWindow(at: tonight, profile: profile))
        XCTAssertEqual(window.label, "daily")
        XCTAssertEqual(jstHourMinute(window.start), HM(h: 21, m: 0))
        XCTAssertEqual(service.state(at: tonight, profile: profile), .fasting)
    }

    /// A second manual fast the same day is refused instead of written over
    /// the first, which keeps its times.
    func test_secondManualFastSameDay_throwsAndKeepsTheFirst() throws {
        let start = jstDate(2026, 5, 8, 10, 0)
        let end = jstDate(2026, 5, 8, 12, 0)
        _ = try service.startManualFast(at: start, profile: profile)
        _ = try service.endManualFast(at: end)

        XCTAssertThrowsError(try service.startManualFast(at: jstDate(2026, 5, 8, 14, 0), profile: profile)) { error in
            guard case FastingError.alreadyLoggedToday = error else {
                return XCTFail("Expected alreadyLoggedToday, got \(error)")
            }
        }
        XCTAssertThrowsError(try service.startManualFast(at: jstDate(2026, 5, 8, 23, 0), profile: profile))

        let fasts = service.recentFasts(days: 7, asOf: jstDate(2026, 5, 8, 23, 0))
        XCTAssertEqual(fasts.count, 1)
        XCTAssertEqual(fasts.first?.start, start)
        XCTAssertEqual(fasts.first?.end, end)
    }

    /// Breaking tonight's scheduled fast early when the day already holds a
    /// finished fast is refused rather than erasing that fast.
    func test_earlyBreak_whenTheDayHoldsAnEarlierFast_throwsAndKeepsIt() throws {
        let start = jstDate(2026, 5, 8, 10, 0)
        let end = jstDate(2026, 5, 8, 12, 0)
        _ = try service.startManualFast(at: start, profile: profile)
        _ = try service.endManualFast(at: end)

        XCTAssertThrowsError(try service.logEarlyBreak(at: jstDate(2026, 5, 8, 23, 0), reason: "Hunger", profile: profile)) { error in
            guard case FastingError.alreadyLoggedToday = error else {
                return XCTFail("Expected alreadyLoggedToday, got \(error)")
            }
        }
        let fast = try XCTUnwrap(service.recentFasts(days: 7, asOf: jstDate(2026, 5, 8, 23, 0)).first)
        XCTAssertEqual(fast.start, start)
        XCTAssertEqual(fast.end, end)
        XCTAssertFalse(fast.brokeEarly)
    }

    /// Ending a scheduled fast still ends it, and a second break of the same
    /// fast says there is nothing to end.
    func test_earlyBreak_twice_secondThrowsNoActiveFast() throws {
        try service.logEarlyBreak(at: jstDate(2026, 5, 4, 23, 0), reason: "Hunger", profile: profile)
        XCTAssertNil(service.activeFastWindow(at: jstDate(2026, 5, 4, 23, 30), profile: profile))
        XCTAssertThrowsError(try service.logEarlyBreak(at: jstDate(2026, 5, 4, 23, 30), reason: "x", profile: profile)) { error in
            guard case FastingError.noActiveFast = error else {
                return XCTFail("Expected noActiveFast, got \(error)")
            }
        }
    }

    // MARK: - Long manual fasts

    /// A manual fast that crosses two midnights stays in progress and can
    /// be ended on the third day.
    func test_manualFast_acrossTwoMidnights_staysOpenAndEndable() throws {
        let start = jstDate(2026, 5, 4, 14, 0)
        _ = try service.startManualFast(at: start, profile: profile)
        let twoDaysLater = jstDate(2026, 5, 6, 10, 0)

        XCTAssertTrue(service.hasManualFastInProgress(asOf: twoDaysLater))
        let window = try XCTUnwrap(service.activeFastWindow(at: twoDaysLater, profile: profile))
        XCTAssertEqual(window.label, "manual")
        XCTAssertEqual(window.start, start)

        let log = try service.endManualFast(at: twoDaysLater)
        XCTAssertEqual(log.fastStart, start)
        XCTAssertEqual(log.fastEnd, twoDaysLater)
        XCTAssertFalse(service.hasManualFastInProgress(asOf: twoDaysLater))
    }

    /// A fast started on a later day is not "in progress" as of an earlier one.
    func test_openFast_isNotFoundBeforeTheDayItStarted() throws {
        _ = try service.startManualFast(at: jstDate(2026, 5, 6, 14, 0), profile: profile)
        XCTAssertFalse(service.hasManualFastInProgress(asOf: jstDate(2026, 5, 5, 14, 0)))
    }

    /// A fast left open more than a week ago no longer counts as in progress.
    func test_openFast_olderThanAWeek_isNotInProgress() throws {
        _ = try service.startManualFast(at: jstDate(2026, 5, 1, 14, 0), profile: profile)
        XCTAssertTrue(service.hasManualFastInProgress(asOf: jstDate(2026, 5, 7, 14, 0)))
        XCTAssertFalse(service.hasManualFastInProgress(asOf: jstDate(2026, 5, 10, 14, 0)))
    }

    private struct HM: Equatable { let h: Int; let m: Int }

    private func jstHourMinute(_ date: Date) -> HM {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        let comps = cal.dateComponents([.hour, .minute], from: date)
        return HM(h: comps.hour ?? -1, m: comps.minute ?? -1)
    }
}
