import XCTest
import SwiftData
@testable import PersonalOptimization

/// Double progression (ProgressionEngine), the whole-word muscle classifier,
/// and LiftService using both: history prefill, case-insensitive matching
/// and plan names normalized to history spelling.
@MainActor
final class ProgressionEngineTests: XCTestCase {
    private typealias LoggedSet = ProgressionEngine.LoggedSet
    private typealias ExerciseSession = ProgressionEngine.ExerciseSession

    private let day = Date(timeIntervalSince1970: 1_765_670_400)

    private func session(daysAgo: Int = 0, _ sets: [(Double, Int, Int?)], planned: Int = 3,
                         repsMin: Int = 8, repsMax: Int = 12) -> ExerciseSession {
        ExerciseSession(date: day.addingTimeInterval(TimeInterval(-daysAgo * 86_400)),
                        sets: sets.enumerated().map { index, set in
                            LoggedSet(weightLbs: set.0, reps: set.1, rir: set.2, order: index, restSeconds: 90)
                        },
                        plannedSets: planned, repsMin: repsMin, repsMax: repsMax)
    }

    // MARK: - Engine

    func test_noHistoryGivesNoTarget() {
        XCTAssertNil(ProgressionEngine.nextTarget(history: [], muscleGroup: .quads))
        XCTAssertNil(ProgressionEngine.nextTarget(history: [session([])], muscleGroup: .quads))
    }

    func test_allSetsAtTopOfRangeAddFiveLowerAndTwoAndAHalfUpper() throws {
        let lower = try XCTUnwrap(ProgressionEngine.nextTarget(
            history: [session([(100, 12, 2), (100, 12, 2), (100, 12, 3)])], muscleGroup: .quads))
        XCTAssertEqual(lower.decision, .increase(5))
        XCTAssertEqual(lower.weightLbs, 105)
        XCTAssertEqual(lower.reps, 8, "After a load increase the range starts again at the bottom")
        XCTAssertEqual(lower.sourceText, "Progression: +5 lb")

        let upper = try XCTUnwrap(ProgressionEngine.nextTarget(
            history: [session([(50, 12, nil), (50, 13, nil), (50, 12, nil)])], muscleGroup: .chest))
        XCTAssertEqual(upper.weightLbs, 52.5)
        XCTAssertEqual(upper.sourceText, "Progression: +2.5 lb")
        let forearms = try XCTUnwrap(ProgressionEngine.nextTarget(
            history: [session([(30, 12, 1), (30, 12, 1), (30, 12, 1)])], muscleGroup: .forearms))
        XCTAssertEqual(forearms.weightLbs, 32.5)
    }

    func test_missedRepsHoldTheLoad() throws {
        let target = try XCTUnwrap(ProgressionEngine.nextTarget(
            history: [session([(100, 10, 2), (100, 9, 2), (100, 7, 2)])], muscleGroup: .quads))
        XCTAssertEqual(target.decision, .holdMissedReps)
        XCTAssertEqual(target.weightLbs, 100)
        XCTAssertEqual(target.reps, 8)
        XCTAssertEqual(target.sourceText, "Hold: missed reps last time")
    }

    func test_unfinishedSetsRepeatLastTimeAndEasySetsProgress() throws {
        let short = try XCTUnwrap(ProgressionEngine.nextTarget(
            history: [session([(100, 12, 2), (100, 12, 2)])], muscleGroup: .quads))
        XCTAssertEqual(short.decision, .repeatLast)
        XCTAssertEqual(short.sourceText, "Previous workout")
        let easy = try XCTUnwrap(ProgressionEngine.nextTarget(
            history: [session([(100, 12, 5), (100, 12, 5), (100, 12, 5)])], muscleGroup: .quads))
        XCTAssertEqual(easy.decision, .increase(5), "Reps in reserve at the top of the range mean the load is light")
        XCTAssertEqual(easy.weightLbs, 105)
    }

    /// A downgrade day's plan runs at 70%. That session is not the next
    /// baseline (no "+5 lb" from the light load) and not a decline.
    func test_lightenedSessionIsNotTheBaseline() throws {
        func light(_ reps: Int) -> ExerciseSession {
            var lightDay = session(daysAgo: 2, [(142.5, reps, 3), (142.5, reps, 3)], planned: 2)
            lightDay.lightened = true
            return lightDay
        }
        let normal = session(daysAgo: 5, [(200, 12, 2), (200, 12, 2), (200, 12, 2)])
        let afterLightDay = try XCTUnwrap(ProgressionEngine.nextTarget(history: [light(12), normal], muscleGroup: .quads))
        XCTAssertEqual(afterLightDay.weightLbs, 205, "Progression continues from the last normal session")
        XCTAssertEqual(afterLightDay.decision, .increase(5))

        let missedOnLightDay = try XCTUnwrap(ProgressionEngine.nextTarget(history: [light(10), normal], muscleGroup: .quads))
        XCTAssertEqual(missedOnLightDay.weightLbs, 205, "The planned lightening is not read as a decline")

        let onlyLight = try XCTUnwrap(ProgressionEngine.nextTarget(history: [light(12)], muscleGroup: .quads))
        XCTAssertEqual(onlyLight.lastTopSet.weightLbs, 142.5, "With nothing else, the light session still counts")

        var fullLoad = session(daysAgo: 2, [(205, 12, 2), (205, 12, 2), (205, 12, 2)])
        fullLoad.lightened = true
        let ignoredPlan = try XCTUnwrap(ProgressionEngine.nextTarget(history: [fullLoad, normal], muscleGroup: .quads))
        XCTAssertEqual(ignoredPlan.weightLbs, 210, "A downgrade-day session done at full load still counts")
    }

    func test_derivedRangeFollowsTheLoggedReps() {
        func sets(_ reps: Int) -> [LoggedSet] { [LoggedSet(weightLbs: 225, reps: reps, order: 0)] }
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(5)), 4...6)
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(6)), 4...6)
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(7)), 7...9)
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(8)), 7...9)
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(1)), 1...3)
        XCTAssertNil(ProgressionEngine.derivedRange(fromSets: []))
    }

    func test_downgradeDayHoldsAnIncrease() throws {
        let target = try XCTUnwrap(ProgressionEngine.nextTarget(
            history: [session([(100, 12, 2), (100, 12, 2), (100, 12, 2)])], muscleGroup: .quads, readiness: .downgrade))
        XCTAssertEqual(target.decision, .holdRecovery)
        XCTAssertEqual(target.weightLbs, 100)
        XCTAssertEqual(target.sourceText, "Hold: recovery is low today")
    }

    func test_decliningSessionsTakeFivePercentOff() throws {
        let history = [session(daysAgo: 0, [(90, 9, nil), (90, 9, nil), (90, 9, nil)]),
                       session(daysAgo: 4, [(100, 10, nil)]),
                       session(daysAgo: 7, [(100, 10, nil), (100, 10, nil), (100, 10, nil)])]
        let target = try XCTUnwrap(ProgressionEngine.nextTarget(history: history, muscleGroup: .quads))
        XCTAssertEqual(target.decision, .reduceDeclining)
        XCTAssertEqual(target.weightLbs, 85, "90 x 0.95 = 85.5, to the nearest 2.5 lb")
    }

    func test_topSetIsUsedNotTheLastBackOffSet() throws {
        let target = try XCTUnwrap(ProgressionEngine.nextTarget(
            history: [session([(135, 8, nil), (135, 8, nil), (95, 12, nil)])], muscleGroup: .back))
        XCTAssertEqual(target.weightLbs, 135)
        XCTAssertEqual(target.lastTopSet.weightLbs, 135)
    }

    func test_bodyweightWorkAddsARep() throws {
        let target = try XCTUnwrap(ProgressionEngine.nextTarget(
            history: [session([(0, 12, nil), (0, 12, nil), (0, 12, nil)])], muscleGroup: .back))
        XCTAssertEqual(target.decision, .addRep)
        XCTAssertEqual(target.weightLbs, 0)
        XCTAssertEqual(target.reps, 13)
    }

    func test_roundingAndText() {
        XCTAssertEqual(ProgressionEngine.roundToPlate(91.3), 92.5)
        XCTAssertEqual(ProgressionEngine.roundToPlate(-1), 0)
        XCTAssertEqual(ProgressionEngine.poundsText(132.5), "132.5")
        XCTAssertEqual(ProgressionEngine.poundsText(5), "5")
    }

    // MARK: - Classifier

    func test_classifierMatchesWholeWords() {
        let cases: [(String, MuscleGroup?)] = [
            ("Narrow-grip bench press", .chest), ("Back Squat", .quads), ("Pull-ups", .back), ("Chin-up", .back),
            ("Upright row", .shoulders), ("Face pull", .shoulders), ("Hammer curl", .forearms),
            ("Dumbbell curl", .biceps), ("Leg curl", .hamstrings), ("Romanian deadlift", .hamstrings),
            ("Seated Calf Raises", .calves), ("Leg press calf raise", .calves), ("Leg press", .quads),
            ("Hip thrust", .glutes), ("Cable pushdown", .triceps), ("Dips", .triceps), ("Chest dip", .chest),
            ("Hanging knee raise", .core), ("Box jump", nil), ("", nil)
        ]
        for (name, group) in cases {
            XCTAssertEqual(MuscleGroup.classify(name), group, name)
        }
    }

    func test_hypertrophyGroupsKeepTheirLabelsWithoutTheNarrowGripBug() {
        XCTAssertNil(HypertrophyRules.group(for: "Narrow-grip bench press"), "Was counted as Pulling (\"row\" in narrow)")
        XCTAssertEqual(HypertrophyRules.group(for: "Cable row"), "Pulling")
        XCTAssertEqual(HypertrophyRules.group(for: "Hammer curl"), "Forearms")
        XCTAssertEqual(HypertrophyRules.group(for: "Standing calf raise"), "Calves")
        XCTAssertEqual(HypertrophyRules.group(for: "Leg extension"), "Thighs")
        XCTAssertNil(HypertrophyRules.group(for: "Bench press"))
    }

    // MARK: - LiftService

    private func liftService(_ context: ModelContext) -> LiftService {
        LiftService(modelContext: context, templatesFile: LiftTemplatesFile(version: 1, templates: []))
    }

    private func finished(_ service: LiftService, context: ModelContext, name: String, daysAgo: Int,
                          sets: [(Double, Int, Int?)], lower: Int = 8, upper: Int = 12) throws {
        let session = try service.startFreestyleSession(name: "Legs", at: day.addingTimeInterval(TimeInterval(-daysAgo * 86_400)))
        let exercise = try service.addCustomExercise(in: session, name: name)
        exercise.progressionSets = sets.count
        exercise.progressionLowerReps = lower
        exercise.progressionUpperReps = upper
        for set in sets {
            try service.logSet(in: session, exercise: exercise, weightLbs: set.0, reps: set.1, restSeconds: 120,
                               repsInReserve: set.2)
        }
        session.durationMinutes = 45
        try context.save()
    }

    func test_suggestedSetProgressesFromHistoryMatchedWithoutCase() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Back Squat", daysAgo: 3, sets: [(185, 12, 2), (185, 12, 2), (185, 12, 2)])
        let plan = LiftTemplate(name: "Legs", focus: "", exercises: [
            LiftTemplateExercise(name: "back squat", orderIndex: 0, targetSets: 3, targetReps: 8, targetRepsMax: 12)
        ])
        let today = try service.startSession(template: plan, at: day)
        let squat = try XCTUnwrap(today.exercises?.first)
        XCTAssertEqual(squat.name, "Back Squat", "The plan's spelling is normalized to history")
        XCTAssertEqual(squat.progressionLowerReps, 8)
        XCTAssertEqual(squat.progressionUpperReps, 12, "A range in the plan is kept, not collapsed to one target")
        let draft = try service.suggestedSet(for: squat, before: day)
        XCTAssertEqual(draft.weightLbs, 190)
        XCTAssertEqual(draft.reps, 8)
        XCTAssertEqual(draft.source, "Progression: +5 lb")
        XCTAssertEqual(draft.restSeconds, 120)
    }

    func test_planLoadLeadsHistoryForTheFirstSet() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Leg press", daysAgo: 3, sets: [(300, 12, 2), (300, 12, 2), (300, 12, 2)])
        let lighter = LiftTemplateExercise(name: "Leg press", orderIndex: 0, targetSets: 2, targetReps: 8,
                                           suggestedWeightLbs: 212.5, restSeconds: 120, targetRIR: 3, targetRepsMax: 12,
                                           note: "Lighter today: 70% of the planned load")
        let session = try service.startSession(template: LiftTemplate(name: "Legs", focus: "", exercises: [lighter]), at: day)
        let press = try XCTUnwrap(session.exercises?.first)
        let draft = try service.suggestedSet(for: press, target: lighter, before: day)
        XCTAssertEqual(draft.weightLbs, 212.5, "A downgrade day's plan load is not replaced by the +5 lb progression")
        XCTAssertEqual(draft.reps, 8)
        XCTAssertNil(draft.repsInReserve, "A target RIR is not measured effort")
        XCTAssertEqual(draft.source, "Lighter today: 70% of the planned load")
        XCTAssertEqual(try service.suggestedSet(for: press, before: day).weightLbs, 305, "Without a plan load, history leads")
    }

    func test_suggestedSetHoldsAfterMissedReps() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Lat pulldown", daysAgo: 2, sets: [(140, 10, 1), (140, 7, 0)])
        let session = try service.startFreestyleSession(name: "Pull", at: day)
        let exercise = try service.addCustomExercise(in: session, name: "LAT PULLDOWN")
        let draft = try service.suggestedSet(for: exercise, before: day)
        XCTAssertEqual(draft.weightLbs, 140)
        XCTAssertEqual(draft.source, "Hold: missed reps last time")
    }

    func test_repeatPlanKeepsTheHistoryRepRange() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Goblet squat", daysAgo: 2, sets: [(50, 12, nil)], lower: 10, upper: 15)
        let plan = LiftTemplate(name: "Legs", focus: "", exercises: [
            LiftTemplateExercise(name: "Goblet squat", orderIndex: 0, targetSets: 3, targetReps: 12),
            LiftTemplateExercise(name: "Sissy squat", orderIndex: 1, targetSets: 2, targetReps: 20)
        ])
        let session = try service.startSession(template: plan, at: day)
        let exercises = (session.exercises ?? []).sorted { $0.orderIndex < $1.orderIndex }
        XCTAssertEqual(exercises[0].progressionLowerReps, 10)
        XCTAssertEqual(exercises[0].progressionUpperReps, 15, "12 falls inside the exercise's own 10-15 range")
        XCTAssertEqual(exercises[0].progressionSets, 3, "Sets follow today's plan")
        XCTAssertEqual(exercises[1].progressionLowerReps, 20)
        XCTAssertEqual(exercises[1].progressionUpperReps, 20, "No history: the plan's single target")
    }

    /// An exercise added by name keeps the 10-15 default. A user who trains
    /// it at 5 x 5 gets their own 5-rep load back (4-6 range), not 10 reps at
    /// that load held forever, and progresses once every set reaches 6.
    func test_freestyleDefaultRangeFollowsTheLoggedReps() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        let fiveByFive = Array(repeating: (225.0, 5, Int?.none), count: 5)
        try finished(service, context: context, name: "Back squat", daysAgo: 6, sets: fiveByFive, lower: 10, upper: 15)
        let today = try service.startFreestyleSession(name: "Legs", at: day)
        let squat = try service.addCustomExercise(in: today, name: "Back squat")
        XCTAssertEqual(squat.progressionLowerReps, 10, "The stored default is unchanged")
        let draft = try service.suggestedSet(for: squat, before: day)
        XCTAssertEqual(draft.weightLbs, 225)
        XCTAssertEqual(draft.reps, 5, "Not 10 reps at the 5-rep load")
        XCTAssertEqual(draft.source, "Previous workout")

        let sixes = Array(repeating: (225.0, 6, Int?.none), count: 5)
        try finished(service, context: context, name: "Back squat", daysAgo: 3, sets: sixes, lower: 10, upper: 15)
        let next = try service.suggestedSet(for: squat, before: day)
        XCTAssertEqual(next.weightLbs, 230)
        XCTAssertEqual(next.reps, 4)
        XCTAssertEqual(next.source, "Progression: +5 lb")
    }

    func test_downgradeDayHoldsTheHistoryPrefill() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Leg press", daysAgo: 3, sets: [(200, 12, 2), (200, 12, 2), (200, 12, 2)])
        let session = try service.startFreestyleSession(name: "Legs", at: day)
        let press = try service.addCustomExercise(in: session, name: "Leg press")
        XCTAssertEqual(try service.suggestedSet(for: press, before: day).weightLbs, 205)
        let held = try service.suggestedSet(for: press, before: day, readiness: .downgrade)
        XCTAssertEqual(held.weightLbs, 200)
        XCTAssertEqual(held.source, "Hold: recovery is low today")
    }

    /// A workout started from a downgrade-day plan is marked lightened, so
    /// the next prefill progresses from the last normal session.
    func test_suggestedSetSkipsALightenedSession() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Leg press", daysAgo: 5, sets: [(200, 12, 2), (200, 12, 2), (200, 12, 2)])
        let lighter = LiftTemplate(name: "Legs", focus: "", exercises: [
            LiftTemplateExercise(name: "Leg press", orderIndex: 0, targetSets: 2, targetReps: 8,
                                 suggestedWeightLbs: 142.5, targetRepsMax: 12)
        ])
        let plan = PrescribedWorkout(generatedAt: day, forDate: day, workoutType: .liftA,
                                     template: try WorkoutPlan.Template(
                                        generatedWith: WorkoutPlan.Fingerprint(recovery: "downgrade", minutes: 30))
                                        .jsonString())
        context.insert(plan)
        let lightDay = try service.startSession(template: lighter, at: day.addingTimeInterval(-2 * 86_400), prescription: plan)
        let press = try XCTUnwrap(lightDay.exercises?.first)
        for _ in 0..<2 { try service.logSet(in: lightDay, exercise: press, weightLbs: 142.5, reps: 12, restSeconds: 120) }
        lightDay.durationMinutes = 30
        try context.save()
        XCTAssertEqual(LiftService.lightenedSessionIDs(modelContext: context), Set([lightDay.sessionID].compactMap { $0 }))

        let today = try service.startFreestyleSession(name: "Legs", at: day)
        let next = try service.addCustomExercise(in: today, name: "Leg press")
        let draft = try service.suggestedSet(for: next, before: day)
        XCTAssertEqual(draft.weightLbs, 205, "Not 147.5 from the 70% day")
    }

    func test_planWithAnInvertedRangeCannotStart() throws {
        let container = try InMemoryContainer.make()
        let service = liftService(container.mainContext)
        let plan = LiftTemplate(name: "Bad", focus: "", exercises: [
            LiftTemplateExercise(name: "Leg press", orderIndex: 0, targetSets: 3, targetReps: 12, targetRepsMax: 8)
        ])
        XCTAssertThrowsError(try service.startSession(template: plan, at: day))
    }
}
