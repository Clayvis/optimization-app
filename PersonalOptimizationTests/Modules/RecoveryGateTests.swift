import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class RecoveryGateTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var gate: RecoveryGate!
    private let jst = TimeZone(identifier: "Asia/Tokyo")!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
        gate = RecoveryGate(modelContext: context, timezone: jst)
    }

    override func tearDown() async throws {
        gate = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    func test_emptyData_returnsNormal() {
        let profile = UserProfile()
        context.insert(profile)
        let status = gate.evaluate(profile: profile)
        XCTAssertEqual(status.recommendation, .normal)
    }

    func test_oldPoorSleepIsNotReportedAsLastNightsSleep() throws {
        let profile = UserProfile()
        context.insert(profile)
        let calendar = cal()
        let today = calendar.date(from: DateComponents(year: 2026, month: 9, day: 8, hour: 12))!
        for offset in 1...7 {
            let day = calendar.date(byAdding: .day, value: -offset, to: today)!
            let log = DailyLog(date: day, calendar: calendar)
            log.sleepHours = 4.0
            context.insert(log)
        }
        try context.save()
        let detail = gate.evaluateDetailed(profile: profile, asOf: today)
        XCTAssertEqual(detail.recommendation, .normal)
        XCTAssertFalse(detail.hasData)
    }

    func test_lowSleep_returnsDowngrade() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let log = DailyLog(date: c.startOfDay(for: Date()), calendar: c)
        log.sleepHours = 5.0
        context.insert(log)
        try context.save()

        let status = gate.evaluate(profile: profile)
        XCTAssertEqual(status.recommendation, .downgrade)
    }

    func test_veryLowSleep_returnsRest() throws {
        let profile = UserProfile()
        context.insert(profile)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        let log = DailyLog(date: cal.startOfDay(for: Date()), calendar: cal)
        log.sleepHours = 4.0
        context.insert(log)
        try context.save()

        let status = gate.evaluate(profile: profile)
        XCTAssertEqual(status.recommendation, .rest)
    }

    func test_highAchillesPain_returnsRest() throws {
        let profile = UserProfile()
        context.insert(profile)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        let log = DailyLog(date: cal.startOfDay(for: Date()), calendar: cal)
        log.achillesPain = 8
        context.insert(log)
        try context.save()

        let status = gate.evaluate(profile: profile)
        XCTAssertEqual(status.recommendation, .rest)
    }

    /// "Train today" on a gate rest day: the day trains, eased off, and the
    /// reason still names the cause.
    func test_trainAnyway_turnsARestDayIntoAnEasierDay() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let log = DailyLog(date: c.startOfDay(for: Date()), calendar: c)
        log.sleepHours = 4.0
        log.setMetadata(DailyLogStore.trainAnywayKey, value: true)
        context.insert(log)
        try context.save()

        let detail = gate.evaluateDetailed(profile: profile)
        XCTAssertEqual(detail.recommendation, .downgrade)
        XCTAssertEqual(detail.headline, "Ease off today")
        XCTAssertTrue(detail.reason.hasPrefix("You chose to train today"))
        XCTAssertTrue(detail.reason.contains("4.5h floor"), "The cause stays in the reason: \(detail.reason)")
        XCTAssertEqual(WorkoutPlanningContext.readiness(detail), .downgrade, "The planners build a workout, not rest")
    }

    /// The choice only softens a rest verdict; a normal day stays normal.
    func test_trainAnyway_leavesOtherVerdictsAlone() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let log = DailyLog(date: c.startOfDay(for: Date()), calendar: c)
        log.sleepHours = 8.0
        log.setMetadata(DailyLogStore.trainAnywayKey, value: true)
        context.insert(log)
        try context.save()

        XCTAssertEqual(gate.evaluate(profile: profile).recommendation, .normal)
    }

    func test_moderateAchillesPain_returnsDowngrade() throws {
        let profile = UserProfile()
        context.insert(profile)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = jst
        let log = DailyLog(date: cal.startOfDay(for: Date()), calendar: cal)
        log.achillesPain = 5
        context.insert(log)
        try context.save()

        let status = gate.evaluate(profile: profile)
        XCTAssertEqual(status.recommendation, .downgrade)
    }

    func test_recordOverride_incrementsCounter() throws {
        let profile = UserProfile()
        context.insert(profile)
        try context.save()
        XCTAssertEqual(profile.recoveryOverrideCountThisMonth, 0)
        gate.recordOverride(profile: profile)
        XCTAssertEqual(profile.recoveryOverrideCountThisMonth, 1)
        gate.recordOverride(profile: profile)
        XCTAssertEqual(profile.recoveryOverrideCountThisMonth, 2)
    }

    // MARK: - evaluateDetailed (Gap 3 transparent breakdown)

    private func cal() -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = jst
        return c
    }

    func test_detail_noData_hidesCard() throws {
        let profile = UserProfile()
        context.insert(profile)
        try context.save()
        let d = gate.evaluateDetailed(profile: profile)
        XCTAssertFalse(d.hasData)
        XCTAssertTrue(d.components.isEmpty)
    }

    func test_detail_hrvComponent_showsUnfavorableDownDirection() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let today = c.startOfDay(for: Date())
        for i in 1...4 {
            let log = DailyLog(date: c.date(byAdding: .day, value: -i, to: today)!, calendar: c)
            log.hrvRmssd = 58
            log.restingHR = 50
            log.sleepHours = 7.5
            context.insert(log)
        }
        let todayLog = DailyLog(date: today, calendar: c)
        todayLog.hrvRmssd = 42
        todayLog.restingHR = 50
        todayLog.sleepHours = 7.5
        context.insert(todayLog)
        try context.save()

        let d = gate.evaluateDetailed(profile: profile)
        XCTAssertTrue(d.hasData)
        let hrv = d.components.first { $0.label == "HRV" }
        XCTAssertEqual(hrv?.direction, .down)
        XCTAssertEqual(hrv?.isFavorable, false)
    }

    func test_detail_lowSleep_downgrade_reducesLoad() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let log = DailyLog(date: c.startOfDay(for: Date()), calendar: c)
        log.sleepHours = 5.0
        context.insert(log)
        try context.save()

        let d = gate.evaluateDetailed(profile: profile)
        XCTAssertEqual(d.recommendation, .downgrade)
        XCTAssertEqual(d.loadMultiplier, 0.7, accuracy: 0.001)
        XCTAssertEqual(d.loadAdjustment, "Reduce today's load ~30%")
        XCTAssertEqual(d.headline, "Ease off today")
        let sleep = d.components.first { $0.label == "Sleep" }
        XCTAssertEqual(sleep?.isFavorable, false)
    }

    func test_detail_veryLowSleep_rest_loadZero() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let log = DailyLog(date: c.startOfDay(for: Date()), calendar: c)
        log.sleepHours = 4.0
        context.insert(log)
        try context.save()

        let d = gate.evaluateDetailed(profile: profile)
        XCTAssertEqual(d.recommendation, .rest)
        XCTAssertEqual(d.loadMultiplier, 0.0, accuracy: 0.001)
        XCTAssertEqual(d.headline, "Rest day")
    }

    func test_detail_doesNotFabricateHRVorRHRfromBaseline() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let today = c.startOfDay(for: Date())
        for i in 1...4 {
            let log = DailyLog(date: c.date(byAdding: .day, value: -i, to: today)!, calendar: c)
            log.hrvRmssd = 58
            log.restingHR = 50
            log.sleepHours = 7.5
            context.insert(log)
        }
        let todayLog = DailyLog(date: today, calendar: c)
        todayLog.sleepHours = 7.5   // sleep synced today, but no HRV/RHR sample
        context.insert(todayLog)
        try context.save()

        let d = gate.evaluateDetailed(profile: profile)
        XCTAssertNil(d.components.first { $0.label == "HRV" }, "No HRV reading today; must not fabricate from baseline.")
        XCTAssertNil(d.components.first { $0.label == "Resting HR" })
        XCTAssertNotNil(d.components.first { $0.label == "Sleep" })
    }

    func test_detail_achillesOnly_isDataAndComponentShown() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let log = DailyLog(date: c.startOfDay(for: Date()), calendar: c)
        log.achillesPain = 6   // no HRV/RHR/sleep today, only achilles
        context.insert(log)
        try context.save()

        let d = gate.evaluateDetailed(profile: profile)
        XCTAssertTrue(d.hasData, "Achilles pain is same-day data, so the card renders.")
        XCTAssertNotNil(d.components.first { $0.label == "Achilles" })
        XCTAssertEqual(d.recommendation, .downgrade)
    }

    func test_detail_normal_fullLoadAndData() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let log = DailyLog(date: c.startOfDay(for: Date()), calendar: c)
        log.sleepHours = 7.5
        context.insert(log)
        try context.save()

        let d = gate.evaluateDetailed(profile: profile)
        XCTAssertEqual(d.recommendation, .normal)
        XCTAssertEqual(d.loadMultiplier, 1.0, accuracy: 0.001)
        XCTAssertEqual(d.headline, "Recovered")
        XCTAssertTrue(d.hasData)
    }

    // MARK: - Training-load rule (SchemaV14)

    private func loadSummary(ratio: Double?, flags: Set<TrainingLoad.Flag>, yesterday: Double = 0) -> TrainingLoad.Summary {
        let today = cal().startOfDay(for: Date())
        return TrainingLoad.Summary(day: today, windowEnd: today, todayLoad: 0, yesterdayLoad: yesterday,
                                    acuteLoad: 1500, chronicWeeklyLoad: 900, ratio: ratio,
                                    averageTrainingDayLoad: 300, sessionsLast7Days: 5, sessionsLast28Days: 14,
                                    flags: flags)
    }

    /// HRV baseline 60 ms over four prior days; today's reading is `todayHRV`.
    private func seedHRV(todayHRV: Double) throws {
        let c = cal()
        let today = c.startOfDay(for: Date())
        for i in 1...4 {
            let log = DailyLog(date: try XCTUnwrap(c.date(byAdding: .day, value: -i, to: today)), calendar: c)
            log.hrvRmssd = 60
            log.sleepHours = 7.5
            context.insert(log)
        }
        let todayLog = DailyLog(date: today, calendar: c)
        todayLog.hrvRmssd = todayHRV
        todayLog.sleepHours = 7.5
        context.insert(todayLog)
        try context.save()
    }

    func test_trainingLoad_spikeDowngradesAndShowsTheCause() throws {
        let profile = UserProfile()
        context.insert(profile)
        try seedHRV(todayHRV: 60)
        let loaded = RecoveryGate(modelContext: context, timezone: jst,
                                  trainingLoad: loadSummary(ratio: 1.67, flags: [.spike]))
        let d = loaded.evaluateDetailed(profile: profile)
        XCTAssertEqual(d.recommendation, .downgrade)
        XCTAssertEqual(d.reason, "Training load this week is 1.7x your 4-week average.")
        XCTAssertEqual(d.loadMultiplier, 0.7, accuracy: 0.001)
        let component = try XCTUnwrap(d.components.first { $0.label == "Training load" })
        XCTAssertEqual(component.valueText, "Ratio 1.67")
        XCTAssertFalse(component.isFavorable)
        XCTAssertEqual(gate.evaluate(profile: profile).recommendation, .normal,
                       "Without a load summary the same day stays normal")
    }

    func test_trainingLoad_heavyYesterdayNeedsHRVBelowBaseline() throws {
        let profile = UserProfile()
        context.insert(profile)
        try seedHRV(todayHRV: 55)   // 8% below baseline: under the 20% HRV rule
        let heavy = loadSummary(ratio: 1.2, flags: [.heavyYesterday], yesterday: 700)
        let loaded = RecoveryGate(modelContext: context, timezone: jst, trainingLoad: heavy)
        let d = loaded.evaluateDetailed(profile: profile)
        XCTAssertEqual(d.recommendation, .downgrade)
        XCTAssertEqual(d.reason, "Yesterday's training was heavier than usual and HRV is below baseline.")
        XCTAssertEqual(d.components.first { $0.label == "Training load" }?.valueText, "Yesterday 700")
    }

    func test_trainingLoad_heavyYesterdayWithSteadyHRVStaysNormal() throws {
        let profile = UserProfile()
        context.insert(profile)
        try seedHRV(todayHRV: 59)   // within the 3% deadband
        let heavy = loadSummary(ratio: 1.2, flags: [.heavyYesterday], yesterday: 700)
        let d = RecoveryGate(modelContext: context, timezone: jst, trainingLoad: heavy).evaluateDetailed(profile: profile)
        XCTAssertEqual(d.recommendation, .normal)
    }

    func test_trainingLoad_heavyYesterdayAloneOnANormalDayHasNoData() throws {
        let profile = UserProfile()
        context.insert(profile)
        // No same-day HRV, resting HR, sleep or Achilles entry.
        let heavy = loadSummary(ratio: 1.2, flags: [.heavyYesterday], yesterday: 700)
        let d = RecoveryGate(modelContext: context, timezone: jst, trainingLoad: heavy).evaluateDetailed(profile: profile)
        XCTAssertEqual(d.recommendation, .normal)
        XCTAssertTrue(d.components.isEmpty, "No marker claims recovery is within range")
        XCTAssertFalse(d.hasData, "The readiness card stays hidden")
    }

    func test_trainingLoad_spikeAloneStillShowsItsCause() throws {
        let profile = UserProfile()
        context.insert(profile)
        let spiking = loadSummary(ratio: 1.67, flags: [.spike])
        let d = RecoveryGate(modelContext: context, timezone: jst, trainingLoad: spiking).evaluateDetailed(profile: profile)
        XCTAssertEqual(d.recommendation, .downgrade)
        XCTAssertEqual(d.components.map(\.label), ["Training load"])
        XCTAssertTrue(d.hasData, "The card explains the downgrade")
    }

    func test_trainingLoad_withoutFlagsChangesNothing() throws {
        let profile = UserProfile()
        context.insert(profile)
        try seedHRV(todayHRV: 50)
        let steady = loadSummary(ratio: 1.1, flags: [])
        let withLoad = RecoveryGate(modelContext: context, timezone: jst, trainingLoad: steady).evaluateDetailed(profile: profile)
        let without = gate.evaluateDetailed(profile: profile)
        XCTAssertEqual(withLoad, without)
        XCTAssertEqual(withLoad.recommendation, .normal)
    }

    /// Effort records with load 300 each (effort 6 x 50 min): four 8-20 days
    /// ago and three 1-5 days ago, so the week before `asOf` is a spike. With
    /// `trackedSinceDaysAgo` a record that old (outside the 4-week window)
    /// shows tracking began long enough ago for the ratio to count; without
    /// it this is a new install's first weeks.
    private func seedSpike(asOf: Date, trackedSinceDaysAgo: Int? = 40) throws {
        let c = cal()
        let effort = WorkoutEffortService(modelContext: context, calendar: c)
        for daysAgo in [1, 3, 5, 8, 12, 16, 20] + [trackedSinceDaysAgo].compactMap({ $0 }) {
            let day = try XCTUnwrap(c.date(byAdding: .day, value: -daysAgo, to: c.startOfDay(for: asOf)))
            let start = day.addingTimeInterval(9 * 3600)
            try effort.record(WorkoutEffortService.SessionInput(activity: .lift, origin: .phone, start: start,
                                                                end: start.addingTimeInterval(50 * 60),
                                                                userEffort: 6))
        }
    }

    func test_withTrainingLoad_appliesTheLoadRuleFromEffortRecords() throws {
        let profile = UserProfile()
        context.insert(profile)
        let asOf = try XCTUnwrap(cal().date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 8)))
        try seedSpike(asOf: asOf)
        // Today's own workout is not part of the readiness check.
        let today = cal().startOfDay(for: asOf).addingTimeInterval(6 * 3600)
        try WorkoutEffortService(modelContext: context, calendar: cal()).record(
            WorkoutEffortService.SessionInput(activity: .basketball, origin: .phone, start: today,
                                              end: today.addingTimeInterval(90 * 60), userEffort: 9))

        let loaded = RecoveryGate.withTrainingLoad(modelContext: context, timezone: jst, asOf: asOf)
        let summary = try XCTUnwrap(loaded.trainingLoad)
        XCTAssertEqual(summary.acuteLoad, 900, accuracy: 1e-9)
        XCTAssertEqual(summary.chronicWeeklyLoad, 525, accuracy: 1e-9)
        XCTAssertTrue(summary.isSpike)
        let d = loaded.evaluateDetailed(profile: profile, asOf: asOf)
        XCTAssertEqual(d.recommendation, .downgrade)
        XCTAssertEqual(d.reason, "Training load this week is 1.7x your 4-week average.")
        XCTAssertEqual(gate.evaluate(profile: profile, asOf: asOf).recommendation, .normal,
                       "The plain gate ignores load")
    }

    /// Cold start: the effort table starts empty at the upgrade and Health
    /// imports cover one week, so the first weeks of records look like a
    /// spike against a mostly empty 4-week window. No load verdict until the
    /// tracked history covers the window.
    func test_withTrainingLoad_newHistoryIsNotASpike() throws {
        let profile = UserProfile()
        context.insert(profile)
        let asOf = try XCTUnwrap(cal().date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 8)))
        try seedSpike(asOf: asOf, trackedSinceDaysAgo: nil)

        let loaded = RecoveryGate.withTrainingLoad(modelContext: context, timezone: jst, asOf: asOf)
        let summary = try XCTUnwrap(loaded.trainingLoad)
        XCTAssertEqual(summary.acuteLoad, 900, accuracy: 1e-9)
        XCTAssertNil(summary.ratio, "20 days of records do not cover the 4-week window")
        XCTAssertFalse(summary.isSpike)
        XCTAssertEqual(loaded.evaluateDetailed(profile: profile, asOf: asOf).recommendation, .normal)
    }

    func test_withTrainingLoad_withoutRecordsMatchesThePlainGate() throws {
        let profile = UserProfile()
        context.insert(profile)
        let asOf = Date()
        let loaded = RecoveryGate.withTrainingLoad(modelContext: context, timezone: jst, asOf: asOf)
        XCTAssertEqual(loaded.trainingLoad?.hasHistory, false)
        XCTAssertEqual(loaded.evaluateDetailed(profile: profile, asOf: asOf),
                       gate.evaluateDetailed(profile: profile, asOf: asOf))
    }

    func test_trainingLoad_neverOverridesRecoveryMarkerRules() throws {
        let profile = UserProfile()
        context.insert(profile)
        let c = cal()
        let log = DailyLog(date: c.startOfDay(for: Date()), calendar: c)
        log.sleepHours = 4.0
        context.insert(log)
        try context.save()
        let loaded = RecoveryGate(modelContext: context, timezone: jst,
                                  trainingLoad: loadSummary(ratio: 2.0, flags: [.spike, .heavyYesterday]))
        let d = loaded.evaluateDetailed(profile: profile)
        XCTAssertEqual(d.recommendation, .rest, "Rest rules still win")
        XCTAssertTrue(d.reason.hasPrefix("Sleep last night"))
    }

    // MARK: - RecoveryCard (Today computes the detail; the card hides without data)

    func test_recoveryCardReadiness_nilWithoutProfile() {
        XCTAssertNil(RecoveryCard.readiness(modelContext: context, profile: nil, asOf: Date()))
    }

    func test_recoveryCardReadiness_hiddenWithoutSameDayHealthData() throws {
        let profile = UserProfile()
        context.insert(profile)
        let calendar = UserCalendar.current(modelContext: context)
        let now = Date()
        // Earlier days only: their readings are a baseline, not today's data.
        for offset in 1...3 {
            let log = DailyLog(date: calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now))!,
                               calendar: calendar)
            log.hrvRmssd = 55
            log.restingHR = 50
            log.sleepHours = 7.5
            context.insert(log)
        }
        try context.save()

        let detail = try XCTUnwrap(RecoveryCard.readiness(modelContext: context, profile: profile, asOf: now))
        XCTAssertFalse(detail.hasData, "No same-day Health data: the readiness card stays hidden.")
    }

    func test_recoveryCardReadiness_showsSameDayHealthData() throws {
        let profile = UserProfile()
        context.insert(profile)
        let calendar = UserCalendar.current(modelContext: context)
        let now = Date()
        let today = calendar.startOfDay(for: now)
        for offset in 1...3 {
            let log = DailyLog(date: calendar.date(byAdding: .day, value: -offset, to: today)!, calendar: calendar)
            log.hrvRmssd = 58
            log.sleepHours = 7.4
            context.insert(log)
        }
        let todayLog = DailyLog(date: today, calendar: calendar)
        todayLog.hrvRmssd = 42
        todayLog.sleepHours = 5.2
        context.insert(todayLog)
        try context.save()

        let detail = try XCTUnwrap(RecoveryCard.readiness(modelContext: context, profile: profile, asOf: now))
        XCTAssertTrue(detail.hasData)
        XCTAssertEqual(Set(detail.components.map(\.label)), ["HRV", "Sleep"])
        XCTAssertNotEqual(detail.recommendation, .normal, "HRV well under its baseline and 5.2 h of sleep ease the day.")
    }
}

final class WatchReadingsTests: XCTestCase {
    func test_todayBesideTheWeekAverage_inAFixedOrder() {
        let today = WatchDay(hrv: 32, restingHR: 61, sleepHours: 7 + 20.0 / 60, respiratoryRate: 14.84,
                             oxygenPercent: 97.4, wristTemperatureC: 34.6, steps: 8_412, daylightMinutes: 38)
        let history = [
            WatchDay(hrv: 60, restingHR: 55, sleepHours: 7, respiratoryRate: 14, oxygenPercent: 98,
                     wristTemperatureC: 34.5, steps: 6_000, daylightMinutes: 20),
            WatchDay(hrv: 80, restingHR: 57, sleepHours: 8, respiratoryRate: 15, oxygenPercent: 96,
                     wristTemperatureC: 34.3, steps: 10_000, daylightMinutes: 40)
        ]
        let readings = WatchReadings.make(today: today, history: history)

        XCTAssertEqual(readings.map(\.label), ["HRV", "Resting heart rate", "Sleep", "Respiratory rate",
                                               "Blood oxygen", "Wrist temperature", "Steps", "Daylight"])
        XCTAssertEqual(readings[0].value, "32 ms")
        XCTAssertEqual(readings[0].comparison, "7-day avg 70 ms")
        XCTAssertEqual(readings[1].value, "61 bpm")
        XCTAssertEqual(readings[2].value, "7h 20m")
        XCTAssertEqual(readings[2].comparison, "7-day avg 7h 30m")
        XCTAssertEqual(readings[3].value, "14.8 br/min")
        XCTAssertEqual(readings[4].value, "97%")
        XCTAssertEqual(readings[5].value, "+0.4°F", "34.6 °C against a 34.4 °C average is 0.2 °C, 0.36 °F warmer")
        XCTAssertEqual(readings[7].value, "38 min")
        XCTAssertEqual(readings[7].comparison, "7-day avg 30 min")
    }

    func test_missingReadingsAreLeftOut_andNoHistoryMeansNoAverage() {
        let readings = WatchReadings.make(today: WatchDay(hrv: 45, wristTemperatureC: 34.6, steps: 1_200), history: [])

        XCTAssertEqual(readings.map(\.label), ["HRV", "Steps"],
                       "Wrist temperature needs an average to compare against, so a first day leaves it out")
        XCTAssertNil(readings[0].comparison)
    }

    func test_noReadingsToday_showsNothing() {
        XCTAssertTrue(WatchReadings.make(today: WatchDay(), history: [WatchDay(hrv: 50)]).isEmpty)
    }

    func test_weeklyGoalText() {
        XCTAssertEqual(DailyWorkoutCard.daysText(1), "1 day")
        XCTAssertEqual(DailyWorkoutCard.daysText(4), "4 days")
    }
}
