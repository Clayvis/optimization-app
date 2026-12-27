import XCTest
@testable import PersonalOptimization

final class HabitReminderPlanTests: XCTestCase {
    private let jst = TimeZone(identifier: "Asia/Tokyo")!

    // Fast 20:00 to 12:00 the next day, water target floor 100 oz, wake 07:00,
    // water cutoff 21:00, so pace at noon is 100 x 5/14 = 35.7 oz.

    func test_allOnSchedulesEachReminderInOrder() {
        let plan = HabitReminderPlan.make(inputs(now: jstDate(4, 8, 0)))
        XCTAssertEqual(plan.reminders.map(\.kind), [.fastEnd, .fastStart, .workoutReview, .fastEnd])
        XCTAssertEqual(plan.reminders.map(\.fireDate), [
            jstDate(4, 12, 0), jstDate(4, 20, 0), jstDate(5, 7, 30), jstDate(5, 12, 0)
        ])
        XCTAssertEqual(plan.reminders.map(\.route), ["water", "fast", "today", "water"])
    }

    func test_fastEndTodaySaysHowFarBehind() {
        let plan = HabitReminderPlan.make(inputs(now: jstDate(4, 8, 0), loggedOz: 0))
        let body = plan.reminders.first { $0.kind == .fastEnd }?.body ?? ""
        XCTAssertTrue(body.contains("36 oz behind"), body)
    }

    func test_fastEndOnPaceOnlyAsksForALog() {
        let plan = HabitReminderPlan.make(inputs(now: jstDate(4, 8, 0), loggedOz: 30))
        let body = plan.reminders.first { $0.kind == .fastEnd }?.body ?? ""
        XCTAssertFalse(body.contains("behind"), body)
        XCTAssertTrue(body.contains("Log"), body)
    }

    func test_fastEndOnALaterDayGivesThePace() {
        let plan = HabitReminderPlan.make(inputs(now: jstDate(4, 8, 0), loggedOz: 0))
        let later = plan.reminders.last { $0.kind == .fastEnd }
        XCTAssertEqual(later?.fireDate, jstDate(5, 12, 0))
        XCTAssertTrue(later?.body.contains("36 oz") ?? false, later?.body ?? "")
        XCTAssertFalse(later?.body.contains("behind") ?? true)
    }

    func test_fastStartedByHandSkipsOnlyTheNextStart() {
        let plan = HabitReminderPlan.make(inputs(now: jstDate(4, 19, 0), fastInProgress: true, windows: 3))
        let starts = plan.reminders.filter { $0.kind == .fastStart }.map(\.fireDate)
        XCTAssertEqual(starts, [jstDate(5, 20, 0)])
    }

    func test_fastEndedEarlySkipsTodaysEnd() {
        let plan = HabitReminderPlan.make(inputs(now: jstDate(4, 8, 0), currentFastAlreadyEnded: true))
        let ends = plan.reminders.filter { $0.kind == .fastEnd }.map(\.fireDate)
        XCTAssertEqual(ends, [jstDate(5, 12, 0)])
    }

    func test_workoutReviewSkipsTodayOnceTrained() {
        let trained = HabitReminderPlan.make(inputs(now: jstDate(4, 6, 0), trainedToday: true))
        let notYet = HabitReminderPlan.make(inputs(now: jstDate(4, 6, 0), trainedToday: false))
        XCTAssertEqual(trained.reminders.filter { $0.kind == .workoutReview }.map(\.fireDate), [jstDate(5, 7, 30)])
        XCTAssertEqual(notYet.reminders.filter { $0.kind == .workoutReview }.map(\.fireDate),
                       [jstDate(4, 7, 30), jstDate(5, 7, 30)])
    }

    func test_onlyTheSwitchesThatAreOnSchedule() {
        let off = HabitReminderPlan.Settings(fastStart: false, fastEnd: false, workoutReview: false,
                                             workoutReviewMinutesAfterWake: 30)
        XCTAssertTrue(HabitReminderPlan.make(inputs(now: jstDate(4, 8, 0), settings: off)).reminders.isEmpty)
        let startOnly = HabitReminderPlan.Settings(fastStart: true, fastEnd: false, workoutReview: false,
                                                   workoutReviewMinutesAfterWake: 30)
        let kinds = Set(HabitReminderPlan.make(inputs(now: jstDate(4, 8, 0), settings: startOnly)).reminders.map(\.kind))
        XCTAssertEqual(kinds, [.fastStart])
    }

    func test_workoutReviewFollowsTheChosenMinutes() {
        let settings = HabitReminderPlan.Settings(fastStart: false, fastEnd: false, workoutReview: true,
                                                  workoutReviewMinutesAfterWake: 90)
        let plan = HabitReminderPlan.make(inputs(now: jstDate(4, 6, 0), settings: settings))
        XCTAssertEqual(plan.reminders.first?.fireDate, jstDate(4, 8, 30))
    }

    func test_paceIsZeroBeforeWakeAndFullAfterCutoff() {
        XCTAssertEqual(HabitReminderPlan.paceOz(at: jstDate(4, 6, 0), targetOz: 100, wakeHHMM: "07:00",
                                                cutoffHHMM: "21:00", timezone: jst), 0)
        XCTAssertEqual(HabitReminderPlan.paceOz(at: jstDate(4, 22, 0), targetOz: 100, wakeHHMM: "07:00",
                                                cutoffHHMM: "21:00", timezone: jst), 100)
        XCTAssertEqual(HabitReminderPlan.paceOz(at: jstDate(4, 14, 0), targetOz: 100, wakeHHMM: "07:00",
                                                cutoffHHMM: "21:00", timezone: jst), 50, accuracy: 0.001)
    }

    func test_identifierIsStablePerKindAndLocalDay() {
        let reminder = HabitReminderPlan.Reminder(kind: .fastEnd, fireDate: jstDate(5, 0, 30),
                                                  title: "t", body: "b", route: "water")
        XCTAssertEqual(reminder.identifier(timezone: jst), "reminder.fast.end.2026-05-05")
    }

    func test_minutesAfterMidnightReadsStoredClockTimes() {
        XCTAssertEqual(HabitReminderPlan.minutesAfterMidnight("07:00"), 420)
        XCTAssertEqual(HabitReminderPlan.minutesAfterMidnight("7:05"), 425)
        XCTAssertEqual(HabitReminderPlan.minutesAfterMidnight(" 06:30 "), 390)
        XCTAssertEqual(HabitReminderPlan.minutesAfterMidnight("00:00"), 0)
        XCTAssertEqual(HabitReminderPlan.minutesAfterMidnight("23:59"), 1439)
    }

    func test_minutesAfterMidnightRejectsAnythingElse() {
        for text in ["", "7", "7am", "24:00", "07:60", "07:", ":30", "7:00 PM", "07:00:00"] {
            XCTAssertNil(HabitReminderPlan.minutesAfterMidnight(text), text)
        }
    }

    func test_workoutReviewCountsFromTheWakeTimeGiven() {
        let settings = HabitReminderPlan.Settings(fastStart: false, fastEnd: false, workoutReview: true,
                                                  workoutReviewMinutesAfterWake: 30)
        let input = HabitReminderPlan.Inputs(
            now: jstDate(4, 5, 0), timezone: jst, settings: settings, fastDays: [],
            fastInProgress: false, currentFastAlreadyEnded: false, waterLoggedTodayOz: 0, trainedToday: false,
            wakeHHMM: " 5:45 ", waterCutoffHHMM: "21:00", days: 1)
        XCTAssertEqual(HabitReminderPlan.make(input).reminders.map(\.fireDate), [jstDate(4, 6, 15)])
    }

    // MARK: - Water check and practice

    // Wake 07:00 and cutoff 21:00 put the water check at 14:00, where the
    // pace on a 100 oz day is 50 oz.

    func test_waterCheckComesHalfwayThroughTheDayWhenBehind() {
        let plan = HabitReminderPlan.make(extraInputs(now: jstDate(4, 8, 0), settings: waterOnly, loggedOz: 10))
        XCTAssertEqual(plan.reminders.map(\.kind), [.waterCheck, .waterCheck])
        XCTAssertEqual(plan.reminders.map(\.fireDate), [jstDate(4, 14, 0), jstDate(5, 14, 0)])
        XCTAssertEqual(plan.reminders.map(\.route), ["water", "water"])
        XCTAssertTrue(plan.reminders[0].body.contains("40 oz behind"), plan.reminders[0].body)
        // A later day has no log yet, so it gives the pace instead.
        XCTAssertTrue(plan.reminders[1].body.contains("50 oz"), plan.reminders[1].body)
        XCTAssertFalse(plan.reminders[1].body.contains("behind"), plan.reminders[1].body)
    }

    func test_waterCheckStaysSilentTodayWhenOnPace() {
        let plan = HabitReminderPlan.make(extraInputs(now: jstDate(4, 8, 0), settings: waterOnly, loggedOz: 45))
        XCTAssertEqual(plan.reminders.map(\.fireDate), [jstDate(5, 14, 0)])
    }

    func test_waterCheckThatAlreadyPassedIsNotScheduled() {
        let plan = HabitReminderPlan.make(extraInputs(now: jstDate(4, 15, 0), settings: waterOnly, loggedOz: 0))
        XCTAssertEqual(plan.reminders.map(\.fireDate), [jstDate(5, 14, 0)])
    }

    // One water nudge a day: the end-of-fast reminder already is one.
    func test_waterCheckYieldsToTheEndOfFastReminder() {
        var settings = waterOnly
        settings.fastEnd = true
        let fasting = HabitReminderPlan.make(extraInputs(now: jstDate(4, 8, 0), settings: settings, windows: 2))
        XCTAssertEqual(Set(fasting.reminders.map(\.kind)), [.fastEnd])
        let notFasting = HabitReminderPlan.make(extraInputs(now: jstDate(4, 8, 0), settings: settings, windows: 0))
        XCTAssertEqual(Set(notFasting.reminders.map(\.kind)), [.waterCheck])
    }

    func test_waterCheckNeedsATargetAndAReadableDay() {
        var input = extraInputs(now: jstDate(4, 8, 0), settings: waterOnly)
        input.waterTargetsOz = [0, 100]
        XCTAssertEqual(HabitReminderPlan.make(input).reminders.map(\.fireDate), [jstDate(5, 14, 0)],
                       "A day with no target gets no check")
        input.waterTargetsOz = []
        XCTAssertTrue(HabitReminderPlan.make(input).reminders.isEmpty)
        XCTAssertEqual(HabitReminderPlan.waterCheckMinutes(wakeHHMM: "07:00", cutoffHHMM: "21:00"), 14 * 60)
        XCTAssertEqual(HabitReminderPlan.waterCheckMinutes(wakeHHMM: "06:30", cutoffHHMM: "21:00"), 13 * 60 + 45)
        XCTAssertNil(HabitReminderPlan.waterCheckMinutes(wakeHHMM: "21:00", cutoffHHMM: "07:00"))
        XCTAssertNil(HabitReminderPlan.waterCheckMinutes(wakeHHMM: "", cutoffHHMM: "21:00"))
    }

    func test_practiceFollowsTheLearningTimeAndSkipsTodayOncePracticed() {
        let notYet = HabitReminderPlan.make(extraInputs(now: jstDate(4, 8, 0), settings: practiceOnly))
        XCTAssertEqual(notYet.reminders.map(\.kind), [.practice, .practice])
        XCTAssertEqual(notYet.reminders.map(\.fireDate), [jstDate(4, 19, 30), jstDate(5, 19, 30)])
        XCTAssertEqual(notYet.reminders.map(\.route), ["dojo", "dojo"])
        let practiced = HabitReminderPlan.make(extraInputs(now: jstDate(4, 8, 0), settings: practiceOnly,
                                                           practicedToday: true))
        XCTAssertEqual(practiced.reminders.map(\.fireDate), [jstDate(5, 19, 30)])
        let late = HabitReminderPlan.make(extraInputs(now: jstDate(4, 20, 0), settings: practiceOnly))
        XCTAssertEqual(late.reminders.map(\.fireDate), [jstDate(5, 19, 30)])
    }

    func test_practiceWithAnUnreadableTimeSchedulesNothing() {
        var input = extraInputs(now: jstDate(4, 8, 0), settings: practiceOnly)
        input.practiceHHMM = ""
        XCTAssertTrue(HabitReminderPlan.make(input).reminders.isEmpty)
    }

    func test_newKindsHaveTheirOwnIdentifiersAndCountAsEnabled() {
        let water = HabitReminderPlan.Reminder(kind: .waterCheck, fireDate: jstDate(4, 14, 0),
                                               title: "t", body: "b", route: "water")
        let practice = HabitReminderPlan.Reminder(kind: .practice, fireDate: jstDate(4, 19, 30),
                                                  title: "t", body: "b", route: "dojo")
        XCTAssertEqual(water.identifier(timezone: jst), "reminder.water.2026-05-04")
        XCTAssertEqual(practice.identifier(timezone: jst), "reminder.practice.2026-05-04")
        XCTAssertTrue(waterOnly.anyEnabled)
        XCTAssertTrue(practiceOnly.anyEnabled)
        XCTAssertFalse(HabitReminderPlan.Settings(fastStart: false, fastEnd: false, workoutReview: false,
                                                  workoutReviewMinutesAfterWake: 30).anyEnabled)
    }

    func test_settingsReadTheNewSwitches() throws {
        let name = "HabitReminderPlanTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(HabitReminderSettings.current(defaults).waterCheck, "Off until turned on")
        XCTAssertFalse(HabitReminderSettings.current(defaults).practice, "Off until turned on")
        defaults.set(true, forKey: HabitReminderSettings.waterCheckKey)
        defaults.set(true, forKey: HabitReminderSettings.practiceKey)
        XCTAssertTrue(HabitReminderSettings.current(defaults).waterCheck)
        XCTAssertTrue(HabitReminderSettings.current(defaults).practice)
        XCTAssertFalse(HabitReminderSettings.current(defaults).fastStart)
    }

    // MARK: - Helpers

    private let waterOnly = HabitReminderPlan.Settings(fastStart: false, fastEnd: false, workoutReview: false,
                                                       workoutReviewMinutesAfterWake: 30, waterCheck: true)
    private let practiceOnly = HabitReminderPlan.Settings(fastStart: false, fastEnd: false, workoutReview: false,
                                                          workoutReviewMinutesAfterWake: 30, practice: true)

    /// Two days planned, 100 oz each, practice at 19:30.
    private func extraInputs(now: Date, settings: HabitReminderPlan.Settings, loggedOz: Double = 0,
                             practicedToday: Bool = false, windows: Int = 0) -> HabitReminderPlan.Inputs {
        var input = inputs(now: now, settings: settings, loggedOz: loggedOz, windows: windows)
        input.waterTargetsOz = [100, 100]
        input.practicedToday = practicedToday
        input.practiceHHMM = "19:30"
        return input
    }

    private let allOn = HabitReminderPlan.Settings(fastStart: true, fastEnd: true, workoutReview: true,
                                                   workoutReviewMinutesAfterWake: 30)

    private func inputs(now: Date,
                        settings: HabitReminderPlan.Settings? = nil,
                        loggedOz: Double = 0,
                        fastInProgress: Bool = false,
                        currentFastAlreadyEnded: Bool = false,
                        trainedToday: Bool = false,
                        windows: Int = 2) -> HabitReminderPlan.Inputs {
        // Windows begin with the one that started May 3 and covers the morning of May 4.
        let days = (0..<windows).map { i in
            HabitReminderPlan.FastDay(start: jstDate(3 + i, 20, 0), end: jstDate(4 + i, 12, 0), waterTargetOz: 100)
        }
        return HabitReminderPlan.Inputs(
            now: now, timezone: jst, settings: settings ?? allOn, fastDays: days,
            fastInProgress: fastInProgress, currentFastAlreadyEnded: currentFastAlreadyEnded,
            waterLoggedTodayOz: loggedOz, trainedToday: trainedToday,
            wakeHHMM: "07:00", waterCutoffHHMM: "21:00", days: 2)
    }

    private func jstDate(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var c = DateComponents()
        c.year = 2026; c.month = 5; c.day = day; c.hour = hour; c.minute = minute
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        return cal.date(from: c)!
    }
}
