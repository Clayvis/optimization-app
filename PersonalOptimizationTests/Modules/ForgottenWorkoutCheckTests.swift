import XCTest
@testable import PersonalOptimization

final class ForgottenWorkoutCheckTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let resting = 60.0
    private let maxHR = 189.0

    private func at(_ minutes: Double) -> Date {
        start.addingTimeInterval(minutes * 60)
    }

    /// Readings every 10 seconds from `from` to `to` minutes, at `bpm`.
    private func readings(from: Double, to: Double, bpm: (Double) -> Double) -> [TrainingLoad.HeartRateSample] {
        stride(from: from * 60, through: to * 60, by: 10).map {
            TrainingLoad.HeartRateSample(date: start.addingTimeInterval($0), bpm: bpm($0 / 60))
        }
    }

    private func inputs(now: Double,
                        heartRates: [TrainingLoad.HeartRateSample] = [],
                        lastHeartRate: Double? = nil,
                        pausedAt: Double? = nil,
                        kcal: Double? = nil,
                        calm: Bool = false,
                        planned: Int? = nil,
                        lastPrompt: Double? = nil,
                        prompts: Int = 0) -> ForgottenWorkoutCheck.Inputs {
        ForgottenWorkoutCheck.Inputs(now: at(now), start: start, plannedMinutes: planned, isCalmActivity: calm,
                                     pausedSince: pausedAt.map(at), heartRates: heartRates,
                                     lastHeartRateAt: (lastHeartRate ?? heartRates.last.map { $0.date.timeIntervalSince(start) / 60 }).map(at),
                                     recentKcal: kcal, restingHR: resting, maxHR: maxHR,
                                     lastPromptAt: lastPrompt.map(at), promptCount: prompts)
    }

    // MARK: - Time

    func test_nothingBeforeTwentyMinutes() {
        let hr = readings(from: 0, to: 19, bpm: { _ in 70 })
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 19, heartRates: hr, kcal: 1)))
    }

    func test_twoHoursAsksEvenDuringAHardWorkout() {
        let hr = readings(from: 100, to: 120, bpm: { _ in 160 })
        XCTAssertEqual(ForgottenWorkoutCheck.evaluate(inputs(now: 120, heartRates: hr, kcal: 150)), .longRunning)
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 119, heartRates: hr, kcal: 150)))
    }

    func test_aLongPlannedWorkoutIsAskedAboutLater() {
        XCTAssertEqual(ForgottenWorkoutCheck.longRunningLimit(plannedMinutes: 180), 270)
        XCTAssertEqual(ForgottenWorkoutCheck.longRunningLimit(plannedMinutes: 25), 120)
        XCTAssertEqual(ForgottenWorkoutCheck.longRunningLimit(plannedMinutes: nil), 120)
        let hr = readings(from: 125, to: 150, bpm: { _ in 140 })
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 150, heartRates: hr, kcal: 120, planned: 180)))
    }

    // MARK: - Watch data

    func test_heartRateBackNearRestingAsks() {
        // Ceiling for resting 60, max 189 is 60 + 0.2 * 129 = 85.8.
        XCTAssertEqual(ForgottenWorkoutCheck.settledCeiling(restingHR: resting, maxHR: maxHR), 85.8, accuracy: 0.01)
        let hr = readings(from: 0, to: 40, bpm: { $0 < 24 ? 150 : 72 })
        XCTAssertEqual(ForgottenWorkoutCheck.evaluate(inputs(now: 40, heartRates: hr, kcal: 6)), .settled)
    }

    func test_hiitRestIntervalsDoNotLookSettled() {
        // 40 s work at 165, 20 s rest down to 120, for 30 minutes.
        let hr = readings(from: 0, to: 30, bpm: { minute in
            minute.truncatingRemainder(dividingBy: 1) < 0.66 ? 165 : 120
        })
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 30, heartRates: hr, kcal: 140)))
    }

    func test_oneSpikeInTheWindowMeansNotSettled() {
        var hr = readings(from: 10, to: 40, bpm: { _ in 70 })
        hr.append(TrainingLoad.HeartRateSample(date: at(39), bpm: 120))
        hr.sort { $0.date < $1.date }
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 40, heartRates: hr, kcal: 5)))
    }

    func test_energyStillBurningMeansNotSettled() {
        let hr = readings(from: 10, to: 40, bpm: { _ in 80 })
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 40, heartRates: hr, kcal: 40)))
    }

    func test_tooFewReadingsInTheWindowMeansNotSettled() {
        let hr = readings(from: 30, to: 40, bpm: { _ in 70 })
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 40, heartRates: hr, lastHeartRate: 40, kcal: 2)))
    }

    func test_calmActivitiesSkipTheSettledSignal() {
        let hr = readings(from: 0, to: 40, bpm: { _ in 70 })
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 40, heartRates: hr, kcal: 3, calm: true)))
        XCTAssertTrue(ForgottenWorkoutCheck.isCalmActivity(named: "Yoga"))
        XCTAssertTrue(ForgottenWorkoutCheck.isCalmActivity(named: "Morning mobility"))
        XCTAssertFalse(ForgottenWorkoutCheck.isCalmActivity(named: "HIIT"))
    }

    func test_watchOffTheWristAsks() {
        let hr = readings(from: 0, to: 25, bpm: { _ in 150 })
        XCTAssertEqual(ForgottenWorkoutCheck.evaluate(inputs(now: 40, heartRates: hr)), .noHeartRate)
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 39, heartRates: hr)))
    }

    func test_noReadingsEverIsNotTheWatchComingOff() {
        // Started without Health: only the time rule applies.
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 60)))
        XCTAssertEqual(ForgottenWorkoutCheck.evaluate(inputs(now: 121)), .longRunning)
    }

    func test_longPauseAsks() {
        let hr = readings(from: 0, to: 30, bpm: { _ in 150 })
        XCTAssertEqual(ForgottenWorkoutCheck.evaluate(inputs(now: 51, heartRates: hr, pausedAt: 30)), .longPause)
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 45, heartRates: hr, pausedAt: 30)))
    }

    // MARK: - Not nagging

    func test_keepGoingBacksOffLongerEachTime() {
        XCTAssertEqual(ForgottenWorkoutCheck.backoffMinutes(afterPrompts: 0), 0)
        XCTAssertEqual(ForgottenWorkoutCheck.backoffMinutes(afterPrompts: 1), 30)
        XCTAssertEqual(ForgottenWorkoutCheck.backoffMinutes(afterPrompts: 2), 60)
        XCTAssertEqual(ForgottenWorkoutCheck.backoffMinutes(afterPrompts: 3), 120)
        XCTAssertEqual(ForgottenWorkoutCheck.backoffMinutes(afterPrompts: 4), 240)
        XCTAssertEqual(ForgottenWorkoutCheck.backoffMinutes(afterPrompts: 9), 240)
    }

    func test_promptWaitsOutItsBackoff() {
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 140, lastPrompt: 121, prompts: 1)))
        XCTAssertEqual(ForgottenWorkoutCheck.evaluate(inputs(now: 151, lastPrompt: 121, prompts: 1)), .longRunning)
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs(now: 200, lastPrompt: 151, prompts: 2)))
        XCTAssertEqual(ForgottenWorkoutCheck.evaluate(inputs(now: 212, lastPrompt: 151, prompts: 2)), .longRunning)
    }

    // MARK: - Signals buffer

    func test_signalsTrackHeartRateEnergyAndPauses() {
        var signals = ForgottenWorkoutCheck.Signals()
        for minute in stride(from: 0.0, through: 40, by: 0.5) {
            signals.addHeartRate(TrainingLoad.HeartRateSample(date: at(minute), bpm: minute < 20 ? 150 : 70))
            signals.addEnergyTotal(minute < 20 ? minute * 10 : 200 + (minute - 20) * 0.2, at: at(minute))
        }
        // Old readings are trimmed to a little more than the window.
        XCTAssertGreaterThanOrEqual(signals.heartRates.first?.date ?? .distantPast, at(20))
        XCTAssertEqual(signals.recentKcal(now: at(40)) ?? -1, 3, accuracy: 0.01)
        let settled = signals.inputs(now: at(40), start: start, plannedMinutes: nil, isCalmActivity: false,
                                     restingHR: resting, maxHR: maxHR)
        XCTAssertEqual(ForgottenWorkoutCheck.evaluate(settled), .settled)

        signals.prompted(at: at(40))
        let afterPrompt = signals.inputs(now: at(50), start: start, plannedMinutes: nil, isCalmActivity: false,
                                         restingHR: resting, maxHR: maxHR)
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(afterPrompt))
        XCTAssertEqual(signals.promptCount, 1)
    }

    func test_resumeRestartsTheHeartRateClock() {
        var signals = ForgottenWorkoutCheck.Signals()
        signals.addHeartRate(TrainingLoad.HeartRateSample(date: at(10), bpm: 140))
        signals.pause(at: at(10))
        signals.resume(at: at(28))
        let inputs = signals.inputs(now: at(35), start: start, plannedMinutes: nil, isCalmActivity: false,
                                    restingHR: resting, maxHR: maxHR)
        XCTAssertNil(ForgottenWorkoutCheck.evaluate(inputs), "7 minutes since the resume is not off the wrist")
    }

    // MARK: - Wording

    func test_wordingNamesTheWorkoutAndHowLong() {
        let plain = ForgottenWorkoutCheck.prompt(reason: .longRunning, workoutTitle: "HIIT", elapsedMinutes: 125, pirate: false)
        XCTAssertEqual(plain.title, "Still working out?")
        XCTAssertEqual(plain.body, "HIIT has run 2 hr 5 min. End it?")
        let pirate = ForgottenWorkoutCheck.prompt(reason: .settled, workoutTitle: "HIIT", elapsedMinutes: 45, pirate: true)
        XCTAssertEqual(pirate.title, "Still on deck?")
        XCTAssertTrue(pirate.body.contains("Drop anchor"), pirate.body)
        XCTAssertFalse(plain.body.contains("—"))
        XCTAssertFalse(pirate.body.contains("—"))
    }

    func test_elapsedText() {
        XCTAssertEqual(ForgottenWorkoutCheck.elapsedText(minutes: 45), "45 min")
        XCTAssertEqual(ForgottenWorkoutCheck.elapsedText(minutes: 120), "2 hr")
        XCTAssertEqual(ForgottenWorkoutCheck.elapsedText(minutes: 60 * 30), "over a day")
        XCTAssertEqual(ForgottenWorkoutCheck.elapsedText(minutes: 60 * 72), "over 3 days")
    }
}
