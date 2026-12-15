import XCTest
@testable import PersonalOptimization

/// Recovery and Achilles limits enforced on any plan, coach or local. Pure.
final class PrescriptionGuardTests: XCTestCase {
    private typealias Exercise = WorkoutPlan.Exercise

    private let squat = Exercise(name: "Back squat", muscleGroup: .quads, sets: 3, repsMin: 6, repsMax: 10, rir: 2,
                                 weightLbs: 200, restSec: 120)
    private let standingCalf = Exercise(name: "Standing calf raise", muscleGroup: .calves, sets: 4, repsMin: 10,
                                        repsMax: 15, rir: 0, weightLbs: 150, restSec: 60)
    private let boxJump = Exercise(name: "Box jumps", muscleGroup: nil, sets: 3, repsMin: 5, repsMax: 5, rir: nil,
                                   weightLbs: nil, restSec: 90)
    private let sprint = Exercise(name: "Treadmill sprint", muscleGroup: nil, sets: 5, repsMin: 1, repsMax: 1, rir: nil,
                                  weightLbs: nil, restSec: 60)
    private let curl = Exercise(name: "Dumbbell curl", muscleGroup: .biceps, sets: 3, repsMin: 10, repsMax: 15, rir: nil,
                                weightLbs: 25, restSec: 60)

    private func lift(_ exercises: [Exercise]) -> WorkoutPlan {
        WorkoutPlan(kind: .liftA, title: "Legs", rationale: "", template: .init(exercises: exercises, reasons: ["a", "b"]))
    }

    func test_normalDayWithoutRestrictionsChangesNothing() {
        let plan = lift([squat, standingCalf, boxJump, sprint, curl])
        XCTAssertEqual(PrescriptionGuard.apply(plan, context: .init(readiness: .normal)), plan)
    }

    func test_restVerdictTurnsAnyPlanIntoARestDay() {
        let rested = PrescriptionGuard.apply(lift([squat]), context: .init(readiness: .rest,
                                                                           readinessReason: "HRV is 35% below your 7-day baseline."))
        XCTAssertEqual(rested.kind, .rest)
        XCTAssertEqual(rested.title, "Recovery Day")
        XCTAssertNil(rested.template.exercises)
        XCTAssertEqual(rested.template.reason, "HRV is 35% below your 7-day baseline")
        XCTAssertEqual(rested.template.reasons?.first, "HRV is 35% below your 7-day baseline")
    }

    func test_downgradeScalesSetsAndLoadsAndAddsOneRIR() throws {
        let four = Exercise(name: "Leg press", muscleGroup: .quads, sets: 4, repsMin: 8, repsMax: 12, rir: 2,
                            weightLbs: nil, restSec: 120)
        let easier = PrescriptionGuard.apply(lift([squat, curl, four]),
                                             context: .init(readiness: .downgrade, readinessReason: "Sleep last night was 5h 0m."))
        let exercises = try XCTUnwrap(easier.template.exercises)
        XCTAssertEqual(exercises.map(\.sets), [2, 2, 3], "Sets x 0.7, rounded, at least 1")
        XCTAssertEqual(exercises.map(\.weightLbs), [140, 17.5, nil], "Loads x 0.7 to the nearest 2.5 lb")
        XCTAssertEqual(exercises.map(\.rir), [3, 3, 3], "One more rep in reserve (2 when none was set)")
        XCTAssertEqual(exercises.map(\.note), ["Lighter today: 70% of the planned load",
                                               "Lighter today: 70% of the planned load", nil])
        XCTAssertEqual(easier.template.reasons?.first, "Lighter today: Sleep last night was 5h 0m")
        XCTAssertEqual(easier.template.estimatedMinutes, WorkoutPlan.estimatedMinutes(for: exercises))
    }

    func test_achillesRemovesJumpingAndRunningAndSeatsCalfWork() throws {
        let guarded = PrescriptionGuard.apply(lift([squat, standingCalf, boxJump, sprint, curl]),
                                              context: .init(readiness: .normal, achillesRestricted: true))
        let exercises = try XCTUnwrap(guarded.template.exercises)
        XCTAssertEqual(exercises.map(\.name), ["Back squat", "Seated calf raise", "Leg press", "Dumbbell curl"],
                       "Jumping becomes a seated leg press; running is dropped")
        let calf = exercises[1]
        XCTAssertEqual(calf.rir, 2, "Calf work stays short of failure")
        XCTAssertNil(calf.weightLbs, "A different exercise gets no carried-over load")
        XCTAssertEqual(calf.sets, 4)
        XCTAssertEqual(guarded.template.reasons?.first, "Seated calf work, no jumping, for your Achilles")
    }

    func test_achillesKeepsSeatedCalfWorkShortOfFailureAndDropsItAtHighPain() throws {
        let seated = Exercise(name: "Seated calf raise", muscleGroup: .calves, sets: 3, repsMin: 12, repsMax: 20, rir: 0,
                              weightLbs: 90, restSec: 60)
        let kept = try XCTUnwrap(PrescriptionGuard.apply(lift([seated]),
                                                         context: .init(readiness: .normal, achillesRestricted: true))
            .template.exercises?.first)
        XCTAssertEqual(kept.rir, 2)
        XCTAssertEqual(kept.weightLbs, 90)
        let painful = PrescriptionGuard.apply(lift([squat, seated]), context: .init(readiness: .normal, achillesPain: 7))
        XCTAssertEqual(painful.template.exercises?.map(\.name), ["Back squat"])
    }

    func test_achillesPainSwapsBasketballAndRunning() {
        let basketball = WorkoutPlan(kind: .basketball, title: "Court", rationale: "",
                                     template: .init(intensityZone: "z3-z4", durationMin: 90, reasons: ["Scheduled"]))
        XCTAssertEqual(PrescriptionGuard.apply(basketball, context: .init(readiness: .normal, achillesRestricted: true)).kind,
                       .basketball, "A listed restriction alone keeps the user's scheduled basketball")
        let swim = PrescriptionGuard.apply(basketball, context: .init(readiness: .normal, achillesPain: 6))
        XCTAssertEqual(swim.kind, .swim)
        XCTAssertEqual(swim.template.durationMin, 45)
        XCTAssertEqual(swim.template.reasons?.first, "Achilles pain 6/10: swim instead of basketball")

        let running = WorkoutPlan(kind: .custom, title: "Run", rationale: "",
                                  template: .init(activityName: "Running", intensityZone: "z2", durationMin: 30))
        XCTAssertEqual(PrescriptionGuard.apply(running, context: .init(readiness: .normal, achillesRestricted: true))
            .template.activityName, "Cycling")
        XCTAssertEqual(PrescriptionGuard.apply(running, context: .init(readiness: .normal)).template.activityName, "Running")
    }

    func test_achillesCatchesRopeStridesAndCourtSports() {
        XCTAssertTrue(PrescriptionGuard.isImpact("Double unders"))
        XCTAssertTrue(PrescriptionGuard.isImpact("Strides"))
        XCTAssertTrue(PrescriptionGuard.isImpact("Pogo hops"))
        XCTAssertTrue(PrescriptionGuard.isImpact("Agility ladder"))
        XCTAssertFalse(PrescriptionGuard.isImpact("Underhand row"))
        XCTAssertFalse(PrescriptionGuard.isImpact("Battle ropes"))
        XCTAssertTrue(PrescriptionGuard.isImpactSport("Pickup basketball"))
        XCTAssertTrue(PrescriptionGuard.isLowImpactActivity("Easy Walk"))
        XCTAssertFalse(PrescriptionGuard.isLowImpactActivity("Pickleball"))

        let lift = WorkoutPlan(kind: .liftA, title: "Conditioning", rationale: "", template: .init(exercises: [
            Exercise(name: "Double unders", muscleGroup: nil, sets: 3, repsMin: 50, repsMax: 50, rir: nil,
                     weightLbs: nil, restSec: 60),
            Exercise(name: "Strides", muscleGroup: nil, sets: 4, repsMin: 1, repsMax: 1, rir: nil,
                     weightLbs: nil, restSec: 60),
            squat
        ]))
        let kept = PrescriptionGuard.apply(lift, context: .init(readiness: .normal, achillesPain: 6))
        XCTAssertFalse((kept.template.exercises ?? []).contains { $0.name == "Double unders" || $0.name == "Strides" })

        let hoops = WorkoutPlan(kind: .custom, title: "Pickup Hoops", rationale: "",
                                template: .init(activityName: "Pickup basketball", intensityZone: "z3", durationMin: 60))
        let swapped = PrescriptionGuard.apply(hoops, context: .init(readiness: .normal, achillesPain: 6))
        XCTAssertEqual(swapped.template.activityName, "Cycling")
        XCTAssertEqual(swapped.title, "Easy Cycling")
        XCTAssertEqual(PrescriptionGuard.apply(hoops, context: .init(readiness: .normal, achillesRestricted: true))
            .template.activityName, "Pickup basketball", "A listed restriction alone keeps sports the user plays")
        let walk = WorkoutPlan(kind: .custom, title: "Easy Walk", rationale: "",
                               template: .init(activityName: "Walking", intensityZone: "z1-z2", durationMin: 20))
        XCTAssertEqual(PrescriptionGuard.apply(walk, context: .init(readiness: .normal, achillesPain: 8)), walk,
                       "Low-impact activities stay")
    }

    func test_downgradeNeverLengthensAShortSession() {
        let walk = WorkoutPlan(kind: .custom, title: "Short Walk", rationale: "",
                               template: .init(activityName: "Walking", intensityZone: "z2", durationMin: 5))
        let easier = PrescriptionGuard.apply(walk, context: .init(readiness: .downgrade))
        XCTAssertEqual(easier.template.durationMin, 5, "A 5-minute budget stays 5 minutes")
        XCTAssertEqual(easier.template.estimatedMinutes, 5)
    }

    func test_downgradeShortensSessions() {
        let swim = WorkoutPlan(kind: .swim, title: "Pool", rationale: "", template: .init(intensityZone: "z2-z3", durationMin: 40))
        let easier = PrescriptionGuard.apply(swim, context: .init(readiness: .downgrade))
        XCTAssertEqual(easier.template.durationMin, 28)
        XCTAssertEqual(easier.template.intensityZone, "z1-z2")
        XCTAssertEqual(easier.template.reasons?.first, "Lighter today: 30% less volume and load")
    }

    func test_reasonsStayAtFour() {
        let plan = WorkoutPlan(kind: .liftA, title: "Legs", rationale: "",
                               template: .init(exercises: [squat, standingCalf], reasons: ["a", "b", "c", "d"]))
        let guarded = PrescriptionGuard.apply(plan, context: .init(readiness: .downgrade, achillesRestricted: true))
        XCTAssertEqual(guarded.template.reasons?.count, 4)
        XCTAssertEqual(guarded.template.reasons?.prefix(2).map { $0 },
                       ["Lighter today: 30% less volume and load", "Seated calf work, no jumping, for your Achilles"])
    }
}
