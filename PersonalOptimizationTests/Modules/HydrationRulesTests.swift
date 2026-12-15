import XCTest
@testable import PersonalOptimization

/// HydrationRules (pure): the training adjustment to the day's water target
/// and the reconciliation of a day's stored total with its drink entries.
final class HydrationRulesTests: XCTestCase {

    private typealias Session = HydrationRules.TrainingSession

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
        return cal
    }

    private func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    private func session(day: Int = 14, hour: Int = 9, minutes: Double, effort: Double?,
                         recordedDay: Int? = nil, recordedHour: Int = 10) -> Session {
        Session(start: date(day, hour), minutes: minutes, effort: effort,
                recordedAt: date(recordedDay ?? day, recordedHour))
    }

    // MARK: - Rate by effort

    func test_ouncesPerMinute_bandsByRoundedEffort() {
        XCTAssertEqual(HydrationRules.ouncesPerMinute(effort: 1), 0.2)
        XCTAssertEqual(HydrationRules.ouncesPerMinute(effort: 3), 0.2)
        XCTAssertEqual(HydrationRules.ouncesPerMinute(effort: 3.4), 0.2)
        XCTAssertEqual(HydrationRules.ouncesPerMinute(effort: 3.5), 0.35, "3.5 reads as 4")
        XCTAssertEqual(HydrationRules.ouncesPerMinute(effort: 6), 0.35)
        XCTAssertEqual(HydrationRules.ouncesPerMinute(effort: 6.5), 0.5, "6.5 reads as 7")
        XCTAssertEqual(HydrationRules.ouncesPerMinute(effort: 10), 0.5)
    }

    func test_ouncesPerMinute_unknownEffortUsesLowestRate() {
        XCTAssertEqual(HydrationRules.ouncesPerMinute(effort: nil), 0.2)
        XCTAssertEqual(HydrationRules.ouncesPerMinute(effort: .nan), 0.2)
    }

    // MARK: - Adjustment

    func test_trainingAdjustment_minutesTimesRateRounded() {
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([session(minutes: 60, effort: 5)]), 21)
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([session(minutes: 45, effort: 8)]), 23, "22.5 rounds up")
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([session(minutes: 30, effort: 2)]), 6)
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([session(minutes: 40, effort: 5),
                                                            session(hour: 18, minutes: 30, effort: 8)]), 29)
    }

    func test_trainingAdjustment_capsAt48() {
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([session(minutes: 120, effort: 9)]), 48)
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([session(minutes: 96, effort: 7)]), 48)
    }

    func test_trainingAdjustment_ignoresUnusableLengths() {
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([]), 0)
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([session(minutes: 0, effort: 9)]), 0)
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([session(minutes: -10, effort: 9)]), 0)
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz([session(minutes: .infinity, effort: 9)]), 0)
    }

    func test_dayAdjustment_countsOnlyWorkoutsKnownBeforeTheDayEnded() {
        let sessions = [
            session(day: 14, minutes: 60, effort: 5),                                // 21 on the 14th
            session(day: 14, hour: 18, minutes: 30, effort: 8, recordedDay: 15, recordedHour: 0),
            session(day: 13, hour: 23, minutes: 60, effort: 7, recordedDay: 14, recordedHour: 1),
            session(day: 12, hour: 8, minutes: 60, effort: 7)                         // 30 on the 12th
        ]
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz(for: date(14, 20), sessions: sessions, calendar: calendar), 21)
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz(for: date(13, 12), sessions: sessions, calendar: calendar), 0,
                       "Imported after the day ended: the past target does not move")
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz(for: date(12, 12), sessions: sessions, calendar: calendar), 30)

        let daily = HydrationRules.dailyTrainingAdjustments(sessions, calendar: calendar)
        XCTAssertEqual(daily, [date(14): 21, date(12): 30])
    }

    func test_dayAdjustment_recordedAtMidnightIsTooLate() {
        let late = [Session(start: date(14, 9), minutes: 60, effort: 5, recordedAt: date(15))]
        XCTAssertEqual(HydrationRules.trainingAdjustmentOz(for: date(14, 9), sessions: late, calendar: calendar), 0)
        XCTAssertTrue(HydrationRules.dailyTrainingAdjustments(late, calendar: calendar).isEmpty)
    }

    // MARK: - Target

    func test_targetMin_zeroAdjustmentKeepsWeekdayTarget() {
        XCTAssertEqual(HydrationRules.targetMin(tableMin: 140, restMin: 110, trainingAdjustmentOz: 0), 140)
        XCTAssertEqual(HydrationRules.targetMin(tableMin: 100, restMin: 110, trainingAdjustmentOz: 0), 100,
                       "Even a table value below the rest minimum is untouched without training")
        XCTAssertEqual(HydrationRules.targetMin(tableMin: 140, restMin: 110, trainingAdjustmentOz: -4), 140)
        XCTAssertEqual(HydrationRules.targetMin(tableMin: 140, restMin: 110, trainingAdjustmentOz: .nan), 140)
    }

    func test_targetMin_onlyRaises() {
        XCTAssertEqual(HydrationRules.targetMin(tableMin: 110, restMin: 110, trainingAdjustmentOz: 24), 134)
        XCTAssertEqual(HydrationRules.targetMin(tableMin: 140, restMin: 110, trainingAdjustmentOz: 24), 140,
                       "A lift day target already covers 24 oz of training")
        XCTAssertEqual(HydrationRules.targetMin(tableMin: 140, restMin: 110, trainingAdjustmentOz: 40), 150)
        XCTAssertEqual(HydrationRules.targetMin(tableMin: 160, restMin: 110, trainingAdjustmentOz: 48), 160)
    }

    func test_targetRange_keepsWidthAboveRaisedFloor() {
        XCTAssertEqual(HydrationRules.targetRange(table: 140...160, restMin: 110, trainingAdjustmentOz: 0), 140...160)
        XCTAssertEqual(HydrationRules.targetRange(table: 110...130, restMin: 110, trainingAdjustmentOz: 24), 134...154)
        XCTAssertEqual(HydrationRules.targetRange(table: 140...160, restMin: 110, trainingAdjustmentOz: 40), 150...170)
        XCTAssertEqual(HydrationRules.targetRange(table: 160...190, restMin: 110, trainingAdjustmentOz: 24), 160...190)
    }

    func test_protocolRules_zeroAdjustmentMatchesWeekdayTableEveryDay() {
        let targets = HydrationTargetsOz(
            rest: HydrationTarget(min: 110, max: 130, appliesTo: [3, 7]),
            lift: HydrationTarget(min: 140, max: 160, appliesTo: [1, 5]),
            basketball: HydrationTarget(min: 160, max: 190, appliesTo: [2, 4]),
            swim: HydrationTarget(min: 120, max: 140, appliesTo: [3])
        )
        for day in 7...13 {
            let when = date(day, 12)
            XCTAssertEqual(ProtocolRules.hydrationTargetMin(for: when, targets: targets, calendar: calendar,
                                                            trainingAdjustmentOz: 0),
                           ProtocolRules.hydrationTargetMin(for: when, targets: targets, calendar: calendar))
        }
        XCTAssertEqual(ProtocolRules.hydrationTargetMin(for: date(13, 12), targets: nil, calendar: calendar,
                                                        trainingAdjustmentOz: 0), 64)
        XCTAssertEqual(ProtocolRules.hydrationTargetMin(for: date(13, 12), targets: nil, calendar: calendar,
                                                        trainingAdjustmentOz: 20), 84)
    }

    func test_trainingNote_plainCopy() {
        XCTAssertNil(HydrationRules.trainingNote(adjustmentOz: 0, raisedTarget: false))
        XCTAssertNil(HydrationRules.trainingNote(adjustmentOz: 0.4, raisedTarget: true))
        XCTAssertEqual(HydrationRules.trainingNote(adjustmentOz: 24, raisedTarget: true), "+24 oz for today's training")
        XCTAssertEqual(HydrationRules.trainingNote(adjustmentOz: 24, raisedTarget: false),
                       "+24 oz for today's training, covered by today's target")
    }

    // MARK: - Day totals

    func test_reconciled_dayWithoutEntriesIsNeverRewritten() {
        XCTAssertNil(HydrationRules.reconciledWaterOz(stored: 40, entryEffectiveOz: [], isToday: true))
        XCTAssertNil(HydrationRules.reconciledWaterOz(stored: 40, entryEffectiveOz: [], isToday: false))
    }

    func test_reconciled_todayFollowsEntrySumBothWays() {
        XCTAssertEqual(HydrationRules.reconciledWaterOz(stored: 16, entryEffectiveOz: [16, 8], isToday: true), 24,
                       "An overwritten counter gets its lost ounces back")
        XCTAssertEqual(HydrationRules.reconciledWaterOz(stored: 40, entryEffectiveOz: [16, 8], isToday: true), 24,
                       "A deleted drink resurrected by a stale counter goes away")
        XCTAssertNil(HydrationRules.reconciledWaterOz(stored: 24, entryEffectiveOz: [16, 8], isToday: true))
        XCTAssertNil(HydrationRules.reconciledWaterOz(stored: 24.000_000_1, entryEffectiveOz: [16, 8], isToday: true))
    }

    func test_reconciled_olderDayOnlyRaised() {
        XCTAssertEqual(HydrationRules.reconciledWaterOz(stored: 16, entryEffectiveOz: [16, 8], isToday: false), 24)
        XCTAssertNil(HydrationRules.reconciledWaterOz(stored: 40, entryEffectiveOz: [16, 8], isToday: false),
                     "Never lowered: an older counter can hold water from before entries existed")
        XCTAssertEqual(HydrationRules.reconciledWaterOz(stored: .nan, entryEffectiveOz: [16, 8], isToday: false), 24)
    }

    func test_merged_noEntriesAddsRows_entriesNeverDoubleCount() {
        XCTAssertEqual(HydrationRules.mergedWaterOz(rowTotals: [16, 8], entryEffectiveOz: []), 24)
        XCTAssertEqual(HydrationRules.mergedWaterOz(rowTotals: [24, 24], entryEffectiveOz: [16, 8]), 24)
        XCTAssertEqual(HydrationRules.mergedWaterOz(rowTotals: [16, 8], entryEffectiveOz: [16, 8]), 24)
        XCTAssertEqual(HydrationRules.mergedWaterOz(rowTotals: [50, 10], entryEffectiveOz: [10]), 50,
                       "A row with older counter water keeps it")
    }
}
