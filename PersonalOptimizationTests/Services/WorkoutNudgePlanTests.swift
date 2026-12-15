import XCTest
@testable import PersonalOptimization

final class WorkoutNudgePlanTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func live(recent: Double = 14,
                      latest: Double = 6,
                      enabled: Bool = true,
                      openInApp: Bool = false,
                      healthWorkoutEnded: Bool = false,
                      lastNudge: Date? = nil) -> WorkoutNudgePlan.InProgressInputs {
        WorkoutNudgePlan.InProgressInputs(now: now, enabled: enabled,
                                          recentExerciseMinutes: recent, latestExerciseMinutes: latest,
                                          workoutOpenInApp: openInApp,
                                          healthWorkoutEndedInWindow: healthWorkoutEnded,
                                          lastInProgressNudge: lastNudge)
    }

    private func workout(endedMinutesAgo: Double, lengthMinutes: Double = 45,
                         fromThisApp: Bool = false, id: UUID = UUID()) -> WorkoutNudgePlan.LandedWorkout {
        let end = now.addingTimeInterval(-endedMinutesAgo * 60)
        return WorkoutNudgePlan.LandedWorkout(id: id, title: "Running",
                                              start: end.addingTimeInterval(-lengthMinutes * 60),
                                              end: end, fromThisApp: fromThisApp)
    }

    func test_workoutUnderWayAlertsAndOpensTrain() {
        let nudge = WorkoutNudgePlan.inProgress(live())
        XCTAssertEqual(nudge?.route, "train")
        XCTAssertTrue(nudge?.body.contains("14 exercise minutes") ?? false, nudge?.body ?? "")
        XCTAssertTrue(nudge?.identifier.hasPrefix(WorkoutNudgePlan.identifierPrefix) ?? false)
    }

    func test_tooFewMinutesOrStoppedGivesNothing() {
        XCTAssertNil(WorkoutNudgePlan.inProgress(live(recent: 9)))
        XCTAssertNil(WorkoutNudgePlan.inProgress(live(latest: 2)))
    }

    func test_switchOffOrWorkoutOpenInAppGivesNothing() {
        XCTAssertNil(WorkoutNudgePlan.inProgress(live(enabled: false)))
        XCTAssertNil(WorkoutNudgePlan.inProgress(live(openInApp: true)))
    }

    func test_minutesFromAWorkoutThatJustEndedGiveNothing() {
        XCTAssertNil(WorkoutNudgePlan.inProgress(live(healthWorkoutEnded: true)))
    }

    func test_oneAlertPerQuietPeriod() {
        XCTAssertNil(WorkoutNudgePlan.inProgress(live(lastNudge: now.addingTimeInterval(-2 * 3600))))
        XCTAssertNotNil(WorkoutNudgePlan.inProgress(live(lastNudge: now.addingTimeInterval(-3 * 3600))))
    }

    func test_landedWorkoutAlertsOnceWithItsLength() {
        let id = UUID()
        let nudges = WorkoutNudgePlan.landed([workout(endedMinutesAgo: 5, id: id)], now: now,
                                             enabled: true, announced: [])
        XCTAssertEqual(nudges.count, 1)
        XCTAssertEqual(nudges.first?.workoutID, id)
        XCTAssertEqual(nudges.first?.route, "train")
        XCTAssertTrue(nudges.first?.title.contains("Running") ?? false)
        XCTAssertTrue(nudges.first?.body.contains("45 min") ?? false, nudges.first?.body ?? "")
        XCTAssertTrue(WorkoutNudgePlan.landed([workout(endedMinutesAgo: 5, id: id)], now: now,
                                              enabled: true, announced: [id]).isEmpty)
    }

    func test_landedSkipsThisAppsOldAndSwitchedOff() {
        XCTAssertTrue(WorkoutNudgePlan.landed([workout(endedMinutesAgo: 5, fromThisApp: true)], now: now,
                                              enabled: true, announced: []).isEmpty)
        XCTAssertTrue(WorkoutNudgePlan.landed([workout(endedMinutesAgo: 121)], now: now,
                                              enabled: true, announced: []).isEmpty)
        XCTAssertTrue(WorkoutNudgePlan.landed([workout(endedMinutesAgo: 5)], now: now,
                                              enabled: false, announced: []).isEmpty)
    }

    func test_landedNewestFirstAndCapped() {
        let workouts = [10.0, 2, 30, 20].map { workout(endedMinutesAgo: $0) }
        let nudges = WorkoutNudgePlan.landed(workouts, now: now, enabled: true, announced: [])
        XCTAssertEqual(nudges.count, WorkoutNudgePlan.landedMaxCount)
        XCTAssertEqual(nudges.map(\.workoutID), [workouts[1].id, workouts[0].id, workouts[3].id])
    }
}
