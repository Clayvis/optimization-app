import XCTest
@testable import PersonalOptimization

/// The on-device workout of the day: schedule, recovery, Achilles, time
/// budget, muscle rotation and focus priorities; plus the "Next in
/// rotation" pick, the coach's history block and the card summary. Pure.
final class LocalWorkoutPlannerTests: XCTestCase {
    private typealias Planner = LocalWorkoutPlanner
    private typealias LoggedSet = ProgressionEngine.LoggedSet

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
        return calendar
    }

    private func date(_ day: Int, hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)) ?? .distantPast
    }

    /// Monday, December 14, 2026, 08:00 in Tokyo.
    private var monday: Date { date(14, hour: 8) }

    /// A finished session on December `day`, 2026; each exercise is (name,
    /// weight, reps, number of sets) with a 3 x 8-12 target at 2 RIR.
    private func session(_ day: Int, _ title: String, _ exercises: [(String, Double, Int, Int)]) -> Planner.HistorySession {
        Planner.HistorySession(date: date(day), title: title, exercises: exercises.map { name, weight, reps, count in
            Planner.HistoryExercise(name: name, plannedSets: 3, repsMin: 8, repsMax: 12,
                                    sets: (0..<count).map { LoggedSet(weightLbs: weight, reps: reps, rir: 2, order: $0) })
        })
    }

    private func input(module: String? = "lift_a", minutes: Int = 45) -> Planner.Input {
        Planner.Input(date: monday, calendar: calendar,
                      scheduled: module.map { Planner.ScheduledBlock(module: $0, activity: "", minutes: 90) },
                      timeBudgetMinutes: minutes)
    }

    private func groups(_ plan: WorkoutPlan) -> [MuscleGroup] {
        (plan.template.exercises ?? []).compactMap { MuscleGroup(rawValue: $0.muscleGroup ?? "") }
    }

    // MARK: - Schedule

    func test_scheduledLiftDayBuildsALiftThatFitsTheBudget() throws {
        let plan = Planner.plan(input())
        XCTAssertEqual(plan.kind, .liftA)
        XCTAssertEqual(plan.template.source, "local-rules")
        XCTAssertEqual(plan.template.reasons?.first, "Monday is a lift day on your schedule")
        XCTAssertLessThanOrEqual(try XCTUnwrap(plan.template.estimatedMinutes), 45)
        XCTAssertTrue((2...4).contains(plan.template.reasons?.count ?? 0))
        XCTAssertTrue((plan.template.exercises ?? []).allSatisfy { $0.weightLbs == nil }, "No load without history")
        XCTAssertEqual(Planner.plan(input()), plan, "Deterministic")
        let json = try plan.template.jsonString()
        let readable = try SuggestedLiftPlan.decode(templateJSON: json)
        XCTAssertEqual(readable.exercises.count, plan.template.exercises?.count, "The lift flow can start it")
        XCTAssertEqual(readable.exercises.first?.repsMax, plan.template.exercises?.first?.repsMax)
    }

    func test_scheduledSportsAndCardioFollowTheSchedule() {
        XCTAssertEqual(Planner.plan(input(module: "lift_b")).kind, .liftB)
        let basketball = Planner.plan(input(module: "basketball"))
        XCTAssertEqual(basketball.kind, .basketball)
        XCTAssertEqual(basketball.template.durationMin, 45, "Capped by the time budget")
        XCTAssertEqual(Planner.plan(input(module: "swim")).kind, .swim)
        let cycling = Planner.plan(input(module: "cycling"))
        XCTAssertEqual(cycling.kind, .custom)
        XCTAssertEqual(cycling.template.activityName, "Cycling")
    }

    func test_unscheduledDayLiftsUntilTheWeekIsDoneThenWalks() {
        var day = input(module: nil)
        day.weeklyTargetDays = 4
        day.trainingDaysThisWeek = 1
        let lift = Planner.plan(day)
        XCTAssertEqual(lift.kind, .liftA)
        XCTAssertEqual(lift.template.reasons?.first, "1 of 4 training days done this week")
        day.trainingDaysThisWeek = 4
        let walk = Planner.plan(day)
        XCTAssertEqual(walk.kind, .custom)
        XCTAssertEqual(walk.template.activityName, "Walking")
        day.trainingDaysThisWeek = 0
        day.load = Planner.LoadFlags(spike: true)
        XCTAssertEqual(Planner.plan(day).template.activityName, "Walking", "A load spike gets an easy day")
    }

    // MARK: - Recovery

    func test_restVerdictGivesARestDayWithTheReason() {
        var day = input()
        day.readiness = .rest
        day.readinessReason = "Sleep last night was 4h 10m. Below the 4.5h floor."
        let plan = Planner.plan(day)
        XCTAssertEqual(plan.kind, .rest)
        XCTAssertNil(plan.template.exercises)
        XCTAssertEqual(plan.template.reasons?.first, "Sleep last night was 4h 10m. Below the 4.5h floor")
    }

    func test_downgradeScalesSetsAndLoadsAndAddsRIR() throws {
        var day = input()
        // December 13 is yesterday: legs (December 6) are the most rested.
        day.history = [session(13, "Pull", [("Lat pulldown", 140, 12, 3)]),
                       session(11, "Push", [("Bench press", 185, 8, 3)]),
                       session(6, "Legs", [("Leg press", 300, 12, 3)])]
        let normal = Planner.plan(day)
        XCTAssertEqual(normal.template.exercises?.first { $0.name == "Leg press" }?.weightLbs, 305)
        XCTAssertTrue(normal.template.reasons?.contains("Leg press: +5 lb from last time") == true)
        day.readiness = .downgrade
        day.readinessReason = "Sleep last night was 5h 0m."
        let easier = Planner.plan(day)
        let press = try XCTUnwrap(easier.template.exercises?.first { $0.name == "Leg press" })
        XCTAssertEqual(press.weightLbs, 210, "The increase is held on a downgrade day: 300 x 0.7")
        XCTAssertEqual(press.sets, 2)
        XCTAssertEqual(press.rir, 3)
        XCTAssertEqual(easier.template.reasons?.first, "Lighter today: Sleep last night was 5h 0m")
        XCTAssertFalse(easier.template.reasons?.contains { $0.contains("from last time") } == true,
                       "No \"+5 lb\" beside \"Lighter today\"")
    }

    /// The day after a downgrade day: the 70% session is not the baseline.
    func test_lightenedSessionIsNotTheNextBaseline() throws {
        var day = input()
        var light = session(10, "Legs", [("Leg press", 210, 12, 2)])
        light.lightened = true
        day.history = [session(13, "Pull", [("Lat pulldown", 140, 12, 3)]),
                       session(11, "Push", [("Bench press", 185, 8, 3)]),
                       light,
                       session(3, "Legs", [("Leg press", 300, 12, 3)])]
        let plan = Planner.plan(day)
        XCTAssertEqual(plan.title, "Leg Day")
        let press = try XCTUnwrap(plan.template.exercises?.first { $0.name == "Leg press" })
        XCTAssertEqual(press.weightLbs, 305, "Not 215 from the lightened day")
        let block = TrainingHistorySummary.text(sessions: day.history, otherWorkouts: [], asOf: monday, calendar: calendar)
        XCTAssertTrue(block.contains("Dec 10 Thu, Legs (lighter recovery day at 70% loads, not a baseline)"), block)
    }

    /// Four lightened leg days in a row do not hide the normal one before
    /// them: the planner passes the whole 6 weeks, not the newest 4.
    func test_aRunOfLightenedSessionsKeepsTheNormalBaseline() throws {
        var day = input()
        let lightDays: [Planner.HistorySession] = [10, 8, 6, 4].map { date in
            var light = session(date, "Legs", [("Leg press", 210, 12, 2)])
            light.lightened = true
            return light
        }
        day.history = [session(13, "Pull", [("Lat pulldown", 140, 12, 3)]),
                       session(11, "Push", [("Bench press", 185, 8, 3)])]
            + lightDays + [session(1, "Legs", [("Leg press", 300, 12, 3)])]
        let plan = Planner.plan(day)
        XCTAssertEqual(plan.title, "Leg Day")
        let press = try XCTUnwrap(plan.template.exercises?.first { $0.name == "Leg press" })
        XCTAssertEqual(press.weightLbs, 305, "Not the 210 lb lightened load")
    }

    // MARK: - Achilles

    func test_achillesRestrictionAvoidsJumpingAndStandingCalfWork() throws {
        var day = input()
        day.achillesRestricted = true
        day.history = [session(1, "Legs", [("Standing calf raise", 150, 15, 3), ("Box jump", 0, 5, 3), ("Leg press", 300, 12, 3)]),
                       session(12, "Pull", [("Lat pulldown", 140, 12, 3)]),
                       session(10, "Push", [("Bench press", 185, 8, 3)])]
        let plan = Planner.plan(day)
        let names = (plan.template.exercises ?? []).map(\.name)
        XCTAssertFalse(names.contains("Standing calf raise"))
        XCTAssertFalse(names.contains("Box jump"))
        XCTAssertTrue(names.contains("Seated calf raise"))
        XCTAssertTrue(plan.template.reasons?.contains("Seated calf work for your Achilles") == true)
        XCTAssertEqual(plan.template.exercises?.first { $0.name == "Leg press" }?.weightLbs, 305, "Progression still applies")

        day.achillesRestricted = false
        day.scheduled = Planner.ScheduledBlock(module: "running", minutes: 30)
        day.achillesPain = 5
        XCTAssertEqual(Planner.plan(day).template.activityName, "Cycling")
    }

    // MARK: - Time budget

    func test_timeBudgetSizesTheSession() throws {
        let short = Planner.plan(input(minutes: 20))
        let standard = Planner.plan(input(minutes: 45))
        let long = Planner.plan(input(minutes: 60))
        XCTAssertLessThanOrEqual(try XCTUnwrap(short.template.estimatedMinutes), 20)
        XCTAssertLessThanOrEqual(try XCTUnwrap(long.template.estimatedMinutes), 60)
        XCTAssertLessThan(short.template.exercises?.count ?? 0, standard.template.exercises?.count ?? 0)
        XCTAssertGreaterThan(long.template.exercises?.count ?? 0, standard.template.exercises?.count ?? 0)
        let tiny = Planner.plan(input(minutes: 10))
        XCTAssertEqual(tiny.template.exercises?.count, 1)
        XCTAssertLessThanOrEqual(try XCTUnwrap(tiny.template.estimatedMinutes), 10)
        let walk = Planner.plan(input(minutes: 5))
        XCTAssertEqual(walk.kind, .custom, "Five minutes (an older setting) is a short walk")
        XCTAssertEqual(walk.template.durationMin, 5)
    }

    // MARK: - Rotation and focus

    func test_rotationTrainsTheMostRestedRegionWithProgressedLoads() throws {
        var day = input()
        day.history = [session(13, "Legs", [("Back squat", 200, 10, 3), ("Romanian deadlift", 185, 10, 3)]),
                       session(11, "Push", [("Bench press", 185, 8, 3), ("Overhead press", 115, 8, 3)]),
                       session(9, "Pull", [("Lat pulldown", 140, 12, 3), ("Hammer curl", 35, 12, 3)])]
        // Dates are December days; Monday is the 14th, so legs were yesterday.
        let plan = Planner.plan(day)
        XCTAssertEqual(plan.title, "Pull Day")
        XCTAssertFalse(groups(plan).contains { $0.isLowerBody }, "Legs trained yesterday rest today")
        XCTAssertTrue(groups(plan).contains(.back))
        XCTAssertTrue(plan.template.reasons?.contains("Back and arms last trained 5 days ago") == true)
        let pulldown = try XCTUnwrap(plan.template.exercises?.first { $0.name == "Lat pulldown" })
        XCTAssertEqual(pulldown.weightLbs, 142.5)
        XCTAssertEqual(pulldown.note, "Progression: +2.5 lb")
    }

    func test_focusPrioritiesAddCalvesShortOfTheirWeeklySets() throws {
        var day = input()
        day.focusAreas = ["Thighs", "Calves", "Forearms"]
        day.history = [session(11, "Legs", [("Back squat", 200, 10, 3), ("Seated calf raise", 90, 15, 3)]),
                       session(13, "Push", [("Bench press", 185, 8, 3)]),
                       session(9, "Pull", [("Lat pulldown", 140, 12, 3)])]
        let plan = Planner.plan(day)
        XCTAssertEqual(plan.title, "Pull Day")
        let calves = try XCTUnwrap(plan.template.exercises?.first { $0.name == "Seated calf raise" },
                                   "A focus group short of its weekly sets joins the day")
        XCTAssertEqual(calves.sets, 4)
        XCTAssertTrue(plan.template.reasons?.contains("Calves at 3 of 12 weekly sets") == true)

        day.focusAreas = []
        XCTAssertFalse((Planner.plan(day).template.exercises ?? []).contains { $0.name == "Seated calf raise" })
    }

    // MARK: - Next in rotation

    func test_nextInRotationIsTheRoutineTrainedLongestAgo() {
        let routines = [RoutineRotation.Routine(date: date(13), exerciseNames: ["Back squat", "Lat pulldown"]),
                        RoutineRotation.Routine(date: date(11), exerciseNames: ["Bench press", "Overhead press"]),
                        RoutineRotation.Routine(date: date(9), exerciseNames: ["Barbell row", "Dumbbell curl"])]
        let trained = RoutineRotation.lastTrained(routines)
        XCTAssertEqual(RoutineRotation.nextIndex(routines: routines, lastTrained: trained), 1,
                       "The pull routine's back was trained 1 day ago, so push is next")
        XCTAssertEqual(RoutineRotation.nextIndex(routines: [routines[0]], lastTrained: trained), 0)
        XCTAssertNil(RoutineRotation.nextIndex(routines: [], lastTrained: [:]))
    }

    /// A plank on push and pull days must not make a push routine done 5
    /// days ago look as fresh as yesterday's pull.
    func test_nextInRotationIgnoresSharedAccessoryWork() {
        let routines = [RoutineRotation.Routine(date: date(13), exerciseNames: ["Barbell row", "Lat pulldown", "Plank"]),
                        RoutineRotation.Routine(date: date(12), exerciseNames: ["Back squat", "Romanian deadlift"]),
                        RoutineRotation.Routine(date: date(9), exerciseNames: ["Bench press", "Overhead press", "Plank"])]
        let trained = RoutineRotation.lastTrained(routines)
        XCTAssertEqual(RoutineRotation.nextIndex(routines: routines, lastTrained: trained), 2,
                       "Push, trained 5 days ago, comes before legs from 2 days ago")
        let coreOnly = RoutineRotation.Routine(date: date(8), exerciseNames: ["Plank", "Hanging knee raise"])
        XCTAssertEqual(coreOnly.mainGroups, [.core], "A routine of only accessory work keeps its groups")
    }

    // MARK: - Coach history and card summary

    func test_historyBlockListsTopSetsOtherWorkoutsAndRecency() {
        let text = TrainingHistorySummary.text(
            sessions: [session(13, "Pull day", [("Lat pulldown", 140, 10, 3)])],
            otherWorkouts: [.init(date: date(12), title: "Basketball", minutes: 95, effort: 7)],
            asOf: monday, calendar: calendar)
        XCTAssertTrue(text.contains("Dec 13 Sun, Pull day: Lat pulldown top 140x10 @RIR 2, 3 sets"), text)
        XCTAssertTrue(text.contains("Dec 12 Sat, Basketball, 95 min, effort 7/10"), text)
        XCTAssertTrue(text.contains("back 1"), text)
        XCTAssertEqual(TrainingHistorySummary.text(sessions: [], otherWorkouts: [], asOf: monday, calendar: calendar),
                       "No workouts logged in the last 14 days.")
    }

    func test_summaryReadsNewAndOlderRows() throws {
        let plan = Planner.plan(input())
        let summary = WorkoutPlanSummary(workoutTypeRaw: plan.kind.rawValue, title: plan.title,
                                         rationale: plan.rationale, template: try plan.template.jsonString(),
                                         modelUsed: "local-rules")
        XCTAssertEqual(summary.title, "Leg Day")
        XCTAssertEqual(summary.minutes, plan.template.estimatedMinutes)
        XCTAssertEqual(summary.reasons, Array((plan.template.reasons ?? []).prefix(3)))
        XCTAssertTrue(summary.isLocal)

        let legacy = WorkoutPlanSummary(workoutTypeRaw: "swim", title: "", rationale: "Pool day. Keep it smooth.",
                                        template: #"{"intensityZone":"z2-z3","durationMin":45}"#,
                                        modelUsed: "claude-sonnet-4-6")
        XCTAssertEqual(legacy.title, "Swim")
        XCTAssertEqual(legacy.minutes, 45)
        XCTAssertEqual(legacy.reasons, ["Pool day"])
        XCTAssertEqual(legacy.details, ["45 min", "Steady, zone 2-3"])
        XCTAssertFalse(legacy.isLocal)
    }
}
