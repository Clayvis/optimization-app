import XCTest
@testable import PersonalOptimization

/// The tap-to-explain copy behind Today's watch readings card.
final class WatchMetricGuideTests: XCTestCase {
    private let fullDay = WatchDay(hrv: 40, restingHR: 58, sleepHours: 7, respiratoryRate: 15, oxygenPercent: 97,
                                   wristTemperatureC: 34.6, steps: 8_000, daylightMinutes: 30)
    private let week = [WatchDay(hrv: 50, restingHR: 56, sleepHours: 7.5, respiratoryRate: 14.5, oxygenPercent: 97,
                                 wristTemperatureC: 34.4, steps: 7_000, daylightMinutes: 25)]

    func test_everyReadingTheCardCanShow_hasAGuide() {
        let readings = WatchReadings.make(today: fullDay, history: week)

        XCTAssertEqual(readings.map(\.metric), WatchMetricGuide.allCases,
                       "A day with every reading shows one tile per guide, in the card's order")
        XCTAssertEqual(readings.map(\.label), WatchMetricGuide.allCases.map(\.cardLabel))
        XCTAssertEqual(Set(readings.map(\.id)).count, readings.count, "Tile ids stay unique for the sheet")
    }

    func test_everyGuide_isFilledIn_withThreeToFiveTips() {
        for guide in WatchMetricGuide.allCases {
            for text in [guide.cardLabel, guide.title, guide.meaning, guide.whyItMatters, guide.goodDirection,
                         guide.whatMovesIt, guide.unitNote] {
                XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(guide)")
            }
            XCTAssertGreaterThanOrEqual(guide.howToImprove.count, 3, "\(guide)")
            XCTAssertLessThanOrEqual(guide.howToImprove.count, 5, "\(guide)")
            for tip in guide.howToImprove {
                XCTAssertFalse(tip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(guide)")
            }
        }
    }

    func test_noCopyUsesAnEmDash() {
        var texts = [WatchMetricGuide.disclaimer]
        for guide in WatchMetricGuide.allCases {
            texts += [guide.cardLabel, guide.title, guide.meaning, guide.whyItMatters, guide.goodDirection,
                      guide.whatMovesIt, guide.unitNote]
            texts += guide.howToImprove
            texts += [WatchTrend.above, .below, .near].map(guide.todayVersusUsual)
        }
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"), "Em dash in: \(text)")
        }
    }

    func test_noTipSuggestsRunning() {
        // Achilles tendonosis: the advice stays low impact.
        for guide in WatchMetricGuide.allCases {
            for text in guide.howToImprove + [guide.whatMovesIt] {
                let lower = text.lowercased()
                XCTAssertFalse(lower.contains("running") || lower.contains("jog") || lower.contains("treadmill"),
                               "\(guide): \(text)")
            }
        }
    }

    func test_trend_usesEachReadingsNoiseBand() {
        XCTAssertEqual(WatchMetricGuide.hrv.trend(today: 32, average: 70), .below)
        XCTAssertEqual(WatchMetricGuide.hrv.trend(today: 66, average: 70), .near, "HRV swings 10% day to day")
        XCTAssertEqual(WatchMetricGuide.restingHeartRate.trend(today: 61, average: 56), .above)
        XCTAssertEqual(WatchMetricGuide.wristTemperature.trend(today: 34.6, average: 34.4), .near,
                       "0.2 °C is 0.36 °F, inside half a degree")
        XCTAssertEqual(WatchMetricGuide.wristTemperature.trend(today: 35.0, average: 34.4), .above)
    }

    func test_todayVersusUsual_followsWhichWayIsGood() {
        XCTAssertTrue(WatchMetricGuide.hrv.todayVersusUsual(.above).contains("good direction"))
        XCTAssertFalse(WatchMetricGuide.hrv.todayVersusUsual(.below).contains("good direction"))
        XCTAssertTrue(WatchMetricGuide.restingHeartRate.todayVersusUsual(.below).contains("good direction"))
        XCTAssertFalse(WatchMetricGuide.restingHeartRate.todayVersusUsual(.above).contains("good direction"))
        XCTAssertTrue(WatchMetricGuide.bloodOxygen.todayVersusUsual(.below).contains("Steady"))
        XCTAssertEqual(WatchMetricGuide.sleep.todayVersusUsual(.near), "Today is close to your 7-day average.")
    }

    func test_readingsCarryTheTrend_onlyWithAnAverage() {
        let readings = WatchReadings.make(today: fullDay, history: week)
        XCTAssertEqual(readings.first { $0.metric == .hrv }?.trend, .below)
        XCTAssertEqual(readings.first { $0.metric == .restingHeartRate }?.trend, .near, "58 against 56 is inside 5%")
        XCTAssertEqual(readings.first { $0.metric == .wristTemperature }?.trend, .near)

        let firstDay = WatchReadings.make(today: fullDay, history: [])
        XCTAssertTrue(firstDay.allSatisfy { $0.trend == nil })
    }
}
