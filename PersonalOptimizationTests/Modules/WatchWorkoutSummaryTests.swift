import XCTest
@testable import PersonalOptimization

/// The watch's live effort capture as pure rules: zone time accumulated from
/// live heart-rate readings (same rule as TrainingLoad.zoneSeconds, pauses
/// never counted), the end-of-workout summary (Health's statistics first,
/// live readings as the fallback), the effort input it becomes, the
/// elapsed-time text for awake and Always On screens, and which screen may
/// act on the live workout (`LiveWorkoutOwnership`).
final class WatchWorkoutSummaryTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    /// Reserve 130 bpm: Z1 < 138, Z2 < 151, Z3 < 164, Z4 < 177, Z5 from 177.
    private let profile = TrainingLoad.HeartRateProfile(maxHR: 190, restingHR: 60,
                                                        maxSource: .observed, restingSource: .dailyLogs)

    private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }
    private func reading(_ seconds: Double, _ bpm: Double) -> TrainingLoad.HeartRateSample {
        TrainingLoad.HeartRateSample(date: at(seconds), bpm: bpm)
    }

    // MARK: - Zone accumulation

    func test_accumulator_countsEachReadingUntilTheNextInItsZone() {
        var accumulator = LiveZoneAccumulator(profile: profile)
        let samples = [reading(0, 120), reading(10, 145), reading(20, 160), reading(30, 170), reading(40, 180)]
        samples.forEach { accumulator.add($0) }
        let zones = accumulator.finish(at: at(50))

        XCTAssertEqual(zones, [10, 10, 10, 10, 10])
        XCTAssertEqual(zones, TrainingLoad.zoneSeconds(samples: samples, start: at(0), end: at(50), profile: profile),
                       "Live accumulation matches the batch rule used for phone and imported workouts")
        XCTAssertEqual(accumulator.readingCount, 5)
        XCTAssertEqual(accumulator.averageBPM ?? 0, 155, accuracy: 1e-9)
        XCTAssertEqual(accumulator.maxBPM, 180)
        XCTAssertEqual(accumulator.finish(at: at(90)), zones, "Finishing twice never counts time twice")
    }

    func test_accumulator_capsLongGapsAt120Seconds() {
        var accumulator = LiveZoneAccumulator(profile: profile)
        accumulator.add(reading(0, 120))
        accumulator.add(reading(600, 120))
        XCTAssertEqual(accumulator.zoneSeconds[0], 120)
        accumulator.finish(at: at(700))
        XCTAssertEqual(accumulator.zoneSeconds[0], 220)
    }

    func test_accumulator_dropsImplausibleDuplicateAndOlderReadings() {
        var accumulator = LiveZoneAccumulator(profile: profile)
        accumulator.add(reading(0, 120))
        accumulator.add(reading(5, 400))
        accumulator.add(reading(6, .nan))
        accumulator.add(reading(0, 150))
        accumulator.add(reading(-5, 150))
        accumulator.add(reading(10, 150))
        XCTAssertEqual(accumulator.readingCount, 2)
        XCTAssertEqual(accumulator.zoneSeconds, [10, 0, 0, 0, 0])
        XCTAssertEqual(accumulator.maxBPM, 150)
    }

    func test_accumulator_neverCountsPausedTime() {
        var accumulator = LiveZoneAccumulator(profile: profile)
        accumulator.add(reading(0, 145))
        accumulator.pause(at: at(30))
        XCTAssertTrue(accumulator.isPaused)
        accumulator.add(reading(40, 180))          // while paused: ignored
        accumulator.resume(at: at(100))
        accumulator.add(reading(110, 120))
        accumulator.finish(at: at(130))

        XCTAssertEqual(accumulator.zoneSeconds[1], 30, "Up to the pause")
        XCTAssertEqual(accumulator.zoneSeconds[4], 0, "The paused reading counts nothing")
        XCTAssertEqual(accumulator.zoneSeconds[0], 20, "From the first reading after resume")
        XCTAssertEqual(accumulator.readingCount, 2)
    }

    func test_accumulator_finishWhilePausedAddsNothingAndEmptyIsZero() {
        var accumulator = LiveZoneAccumulator(profile: profile)
        accumulator.add(reading(0, 145))
        accumulator.pause(at: at(10))
        XCTAssertEqual(accumulator.finish(at: at(1_000)), [0, 10, 0, 0, 0])

        var empty = LiveZoneAccumulator(profile: profile)
        XCTAssertEqual(empty.finish(at: at(10)), [0, 0, 0, 0, 0])
        XCTAssertNil(empty.averageBPM)
        XCTAssertNil(empty.maxBPM)
    }

    func test_accumulator_defaultProfileUses185And60() {
        var accumulator = LiveZoneAccumulator()
        accumulator.add(reading(0, 180))
        XCTAssertEqual(accumulator.finish(at: at(10))[4], 10, "180 of 185 max with 60 resting is zone 5")
    }

    // MARK: - Summary

    func test_summary_prefersHealthStatisticsAndKeepsLiveZones() {
        var accumulator = LiveZoneAccumulator(profile: profile)
        accumulator.add(reading(0, 120))
        accumulator.add(reading(60, 160))
        accumulator.finish(at: at(120))
        let workoutID = UUID()

        let summary = LiveSessionSummary.make(start: at(0), end: at(1_800), activeSeconds: 1_500,
                                              statisticsAverageHR: 141.4, statisticsMaxHR: 172.6,
                                              accumulator: accumulator, activeKcal: 250.4, distanceMeters: 0,
                                              hkWorkoutUUID: workoutID)

        XCTAssertEqual(summary.activeSeconds, 1_500, "Paused time is left out")
        XCTAssertEqual(summary.durationMinutes, 25)
        XCTAssertEqual(summary.averageBPM, 141, "The average, not the last reading")
        XCTAssertEqual(summary.maxBPM, 173)
        XCTAssertEqual(summary.activeKcal, 250.4)
        XCTAssertNil(summary.distanceMeters)
        XCTAssertEqual(summary.zoneSeconds, [60, 0, 60, 0, 0])
        XCTAssertEqual(summary.zoneMinutes, ["zone1": 1, "zone3": 1])
        XCTAssertEqual(summary.hkWorkoutUUID, workoutID)
        XCTAssertTrue(summary.hasHeartRate)
    }

    func test_summary_fallsBackToLiveReadingsAndWindow() {
        var accumulator = LiveZoneAccumulator(profile: profile)
        accumulator.add(reading(0, 100))
        accumulator.add(reading(10, 140))
        accumulator.finish(at: at(20))

        let summary = LiveSessionSummary.make(start: at(0), end: at(600), activeSeconds: nil,
                                              statisticsAverageHR: nil, statisticsMaxHR: 90,
                                              accumulator: accumulator, activeKcal: 0.5, distanceMeters: 1_234.4,
                                              hkWorkoutUUID: nil)

        XCTAssertEqual(summary.averageHR, 120)
        XCTAssertEqual(summary.maxHR, 120, "A max below the average is raised to it")
        XCTAssertEqual(summary.activeSeconds, 600)
        XCTAssertEqual(summary.durationMinutes, 10)
        XCTAssertNil(summary.activeKcal, "Under 1 kcal is not a measurement")
        XCTAssertEqual(summary.distanceMeters, 1_234.4)
    }

    func test_summary_ignoresImplausibleValuesAndCapsActiveTime() {
        let summary = LiveSessionSummary.make(start: at(0), end: at(60), activeSeconds: 9_999,
                                              statisticsAverageHR: 500, statisticsMaxHR: .infinity,
                                              accumulator: LiveZoneAccumulator(profile: profile),
                                              activeKcal: .nan, distanceMeters: -5, hkWorkoutUUID: nil)
        XCTAssertNil(summary.averageHR)
        XCTAssertNil(summary.maxHR)
        XCTAssertEqual(summary.activeSeconds, 60)
        XCTAssertEqual(summary.durationMinutes, 1)
        XCTAssertNil(summary.activeKcal)
        XCTAssertNil(summary.distanceMeters)
        XCTAssertFalse(summary.hasHeartRate)
        XCTAssertEqual(summary.zoneSeconds.count, 5)
    }

    func test_summary_explicitZonesAreCleanedAndWallClockHasNoHeartRate() {
        let recovered = LiveSessionSummary.make(start: at(0), end: at(60), activeSeconds: 30,
                                                statisticsAverageHR: nil, statisticsMaxHR: nil,
                                                accumulator: LiveZoneAccumulator(profile: profile),
                                                zoneSeconds: [5, -1, .nan], activeKcal: nil, distanceMeters: nil,
                                                hkWorkoutUUID: nil)
        XCTAssertEqual(recovered.zoneSeconds, [5, 0, 0, 0, 0])
        XCTAssertEqual(recovered.durationMinutes, 1)

        let wallClock = LiveSessionSummary.wallClock(start: at(0), end: at(90 * 60 + 29))
        XCTAssertEqual(wallClock.durationMinutes, 90)
        XCTAssertNil(wallClock.averageBPM)
        XCTAssertFalse(wallClock.hasHeartRate)
        XCTAssertEqual(LiveSessionSummary.wallClock(start: at(10), end: at(0)).durationMinutes, 1)
    }

    /// The watch keeps an ended workout's summary in UserDefaults until its
    /// session saves, so a relaunch can still save it; the round trip keeps
    /// every measured value and the HKWorkout UUID.
    func test_summary_roundTripsThroughJSONForARelaunch() throws {
        let uuid = UUID()
        let summary = LiveSessionSummary(start: at(0), end: at(3_000), activeSeconds: 2_700, averageHR: 141.5,
                                         maxHR: 172, activeKcal: 412, distanceMeters: 1_250,
                                         zoneSeconds: [60, 600, 1_200, 700, 140], hkWorkoutUUID: uuid)
        let decoded = try JSONDecoder().decode(LiveSessionSummary.self, from: JSONEncoder().encode(summary))
        XCTAssertEqual(decoded, summary)
        XCTAssertEqual(decoded.hkWorkoutUUID, uuid)
        let wallClock = LiveSessionSummary.wallClock(start: at(0), end: at(600))
        XCTAssertEqual(try JSONDecoder().decode(LiveSessionSummary.self, from: JSONEncoder().encode(wallClock)), wallClock)
    }

    func test_watchEffortInput_carriesMeasuredHeartRateAndWorkout() throws {
        let workoutID = UUID()
        let eventID = UUID()
        let summary = LiveSessionSummary(start: at(0), end: at(2_700), activeSeconds: 2_700,
                                         averageHR: 142, maxHR: 171, activeKcal: 300,
                                         zoneSeconds: [600, 900, 900, 300, 0], hkWorkoutUUID: workoutID)
        let input = SessionEffortInput.watch(summary, eventSourceID: eventID)

        XCTAssertEqual(input.origin, .watch)
        XCTAssertNil(input.userEffort, "The rating comes from the effort screen")
        XCTAssertEqual(input.measuredKcal, 300)
        XCTAssertEqual(input.hkWorkoutUUID, workoutID)
        XCTAssertEqual(input.eventSourceID, eventID)
        let heartRate = try XCTUnwrap(input.measuredHeartRate)
        XCTAssertEqual(heartRate.averageBPM, 142)
        XCTAssertEqual(heartRate.maxBPM, 171)
        XCTAssertEqual(heartRate.zoneSeconds, [600, 900, 900, 300, 0])

        let unmeasured = SessionEffortInput.watch(.wallClock(start: at(0), end: at(600)))
        XCTAssertNil(unmeasured.measuredHeartRate)
        XCTAssertNil(unmeasured.hkWorkoutUUID)
    }

    // MARK: - Clock once the workout ended

    /// A result restored after a relaunch (or one watchOS stopped while the
    /// screen was open) keeps the clock at its measured active time, the
    /// value End saves, however much later the reopened screen shows it.
    func test_clock_freezesAtTheRestoredResultsActiveTime() throws {
        let stored = LiveSessionSummary(start: at(0), end: at(3_000), activeSeconds: 2_700, averageHR: 140,
                                        hkWorkoutUUID: UUID())
        let restored = try JSONDecoder().decode(LiveSessionSummary.self, from: JSONEncoder().encode(stored))
        for shownAt in [3_000.0, 3_600, 86_400] {
            XCTAssertEqual(LiveSessionSummary.clockSeconds(ended: restored, sessionStart: at(5), at: at(shownAt)), 2_700,
                           "Frozen at the end, not wall clock from the session start")
        }
        XCTAssertEqual(restored.durationMinutes, 45, "End writes the same 45 minutes the clock shows")
    }

    func test_clock_runsFromTheSessionStartUntilTheWorkoutEnds() {
        XCTAssertEqual(LiveSessionSummary.clockSeconds(ended: nil, sessionStart: at(0), at: at(125)), 125)
        XCTAssertEqual(LiveSessionSummary.clockSeconds(ended: nil, sessionStart: at(10), at: at(0)), 0, "Never negative")
        let wallClock = LiveSessionSummary.wallClock(start: at(0), end: at(600))
        XCTAssertEqual(LiveSessionSummary.clockSeconds(ended: wallClock, sessionStart: at(0), at: at(9_000)), 600,
                       "A workout without Health stays at its End time after a failed save")
    }

    // MARK: - Live workout ownership

    /// The user opened a workout while watchOS was handing back one that
    /// still records (or whose result waits for End). Starting, or retrying
    /// the start, keeps that workout's recovery marker so its own screen
    /// reopens once this one closes. A marker with nothing left to reopen is
    /// cleared, so Cancel does not reopen the screen and start it again.
    func test_start_keepsTheRecoveryMarkerOnlyWhileAWorkoutCanBeReopened() {
        XCTAssertFalse(LiveWorkoutOwnership.startClearsRecoveryMarker(hasAttachableWorkout: true))
        XCTAssertTrue(LiveWorkoutOwnership.startClearsRecoveryMarker(hasAttachableWorkout: false))
    }

    /// End or Discard on a screen started without Health leaves a recovered
    /// workout's context, marker and waiting result alone; a screen that ran
    /// the live workout with Health, or one with nothing live left, clears them.
    func test_endOrDiscard_withoutHealthLeavesTheRecoveredWorkoutAlone() {
        XCTAssertFalse(LiveWorkoutOwnership.screenReleasesLiveWorkout(usesHealth: false, hasAttachableWorkout: true))
        XCTAssertTrue(LiveWorkoutOwnership.screenReleasesLiveWorkout(usesHealth: true, hasAttachableWorkout: true))
        XCTAssertTrue(LiveWorkoutOwnership.screenReleasesLiveWorkout(usesHealth: true, hasAttachableWorkout: false))
        XCTAssertTrue(LiveWorkoutOwnership.screenReleasesLiveWorkout(usesHealth: false, hasAttachableWorkout: false))
    }

    func test_discard_withheldOnceHealthHoldsOrIsSavingTheWorkout() {
        func canDiscard(saved: Bool = false, health: Bool = true, ending: Bool = false, pending: Bool = false) -> Bool {
            LiveWorkoutOwnership.canDiscard(savedToHealth: saved, usesHealth: health,
                                            liveEnding: ending, pendingResultInHealth: pending)
        }
        XCTAssertTrue(canDiscard(), "A running Health workout can be discarded")
        XCTAssertFalse(canDiscard(saved: true), "End saved it to Health")
        XCTAssertFalse(canDiscard(pending: true), "watchOS stopped it and Health saved it (also a restored result)")
        XCTAssertFalse(canDiscard(ending: true), "watchOS stopped it and Health is saving it now")
        XCTAssertTrue(canDiscard(health: false, ending: true, pending: true),
                      "A workout without Health ignores another workout's state")
        XCTAssertFalse(canDiscard(saved: true, health: false))
    }

    /// A waiting result its screen can still save refuses a new Health
    /// start. One no screen can reach (End or Discard cleared its context
    /// while watchOS's stop was being saved) is dropped instead, so it does
    /// not refuse every start until the app restarts.
    func test_start_refusesAReachableResultAndDropsAnUnreachableOne() {
        XCTAssertEqual(LiveWorkoutOwnership.heldResultAtStart(hasResult: false, hasContext: false), .noResult)
        XCTAssertEqual(LiveWorkoutOwnership.heldResultAtStart(hasResult: false, hasContext: true), .noResult)
        XCTAssertEqual(LiveWorkoutOwnership.heldResultAtStart(hasResult: true, hasContext: true), .refuseStart)
        XCTAssertEqual(LiveWorkoutOwnership.heldResultAtStart(hasResult: true, hasContext: false), .drop)
    }

    // MARK: - Elapsed text

    func test_clockText_secondsAwakeMinutesWhenDimmed() {
        XCTAssertEqual(WorkoutClockText.elapsed(65, showSeconds: true), "1:05")
        XCTAssertEqual(WorkoutClockText.elapsed(3_725, showSeconds: true), "1:02:05")
        XCTAssertEqual(WorkoutClockText.elapsed(725, showSeconds: false), "12 min")
        XCTAssertEqual(WorkoutClockText.elapsed(3_725, showSeconds: false), "1 h 2 min")
        XCTAssertEqual(WorkoutClockText.elapsed(-5, showSeconds: true), "0:00")
        XCTAssertEqual(WorkoutClockText.elapsed(.nan, showSeconds: false), "0 min")
        XCTAssertEqual(WorkoutClockText.countdown(90), "1:30")
        XCTAssertEqual(WorkoutClockText.countdown(-1), "0:00")
    }
}
