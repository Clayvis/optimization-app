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

    /// Four downgrade days in a row do not hide the normal session before
    /// them: lightened sessions are left out before the newest 4 are kept.
    func test_aRunOfLightenedSessionsKeepsTheNormalBaseline() throws {
        let lightDays: [ExerciseSession] = (1...4).map { daysAgo in
            var lightDay = session(daysAgo: daysAgo * 2, [(140, 12, 3), (140, 12, 3)], planned: 2)
            lightDay.lightened = true
            return lightDay
        }
        let normal = session(daysAgo: 12, [(200, 12, 2), (200, 12, 2), (200, 12, 2)])
        let target = try XCTUnwrap(ProgressionEngine.nextTarget(history: lightDays + [normal], muscleGroup: .quads))
        XCTAssertEqual(target.weightLbs, 205, "Not 145 from the 70% days")
        XCTAssertEqual(target.decision, .increase(5))
    }

    /// At most the newest 4 baseline sessions are read: an older, heavier
    /// session is not the decline reference.
    func test_onlyTheNewestFourBaselineSessionsAreRead() throws {
        let history = [session(daysAgo: 0, [(90, 9, nil), (90, 9, nil), (90, 9, nil)]),
                       session(daysAgo: 3, [(90, 10, nil)]),
                       session(daysAgo: 6, [(90, 10, nil)]),
                       session(daysAgo: 9, [(90, 10, nil)]),
                       session(daysAgo: 12, [(120, 10, nil)])]
        let target = try XCTUnwrap(ProgressionEngine.nextTarget(history: history, muscleGroup: .quads))
        XCTAssertEqual(target.decision, .repeatLast, "The 120 lb session is the fifth, so no dip is read")
        XCTAssertEqual(target.weightLbs, 90)
    }

    func test_derivedRangeFollowsTheLoggedReps() {
        func sets(_ reps: Int) -> [LoggedSet] { [LoggedSet(weightLbs: 225, reps: reps, order: 0)] }
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(5), below: 10), 4...6)
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(6), below: 10), 4...6)
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(7), below: 10), 7...9)
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(8), below: 10), 7...9)
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: sets(1), below: 10), 1...3)
        XCTAssertNil(ProgressionEngine.derivedRange(fromSets: sets(10), below: 10), "The stored range already fits")
        XCTAssertNil(ProgressionEngine.derivedRange(fromSets: [], below: 10))
    }

    /// A lighter warm-up or back-off set of 10 reps does not decide; the top
    /// set does.
    func test_derivedRangeIgnoresLighterHighRepSets() {
        let warmUp = [LoggedSet(weightLbs: 135, reps: 10, order: 0)]
            + (1...3).map { LoggedSet(weightLbs: 225, reps: 5, order: $0) }
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: warmUp, below: 10), 4...6)
        let backOff = (0..<3).map { LoggedSet(weightLbs: 225, reps: 5, order: $0) }
            + [LoggedSet(weightLbs: 185, reps: 10, order: 3)]
        XCTAssertEqual(ProgressionEngine.derivedRange(fromSets: backOff, below: 10), 4...6)
    }

    /// The default stays unchosen until a row chooses a range: any other
    /// range, or the default on a row not added by name whose top set
    /// reached 10. The choice copies forward.
    func test_unchosenDefaultRangesFollowTheChainOfCopies() {
        func unchosen(_ rows: [(Bool, ClosedRange<Int>, Int?)], fromPlan: Set<Int> = []) -> [Bool] {
            ProgressionEngine.unchosenDefaultRanges(
                rows.enumerated().map { (addedByName: $1.0, fromPlan: fromPlan.contains($0), range: $1.1, topReps: $1.2) },
                defaultRange: 10...15)
        }
        XCTAssertEqual(unchosen([(true, 10...15, 5), (true, 10...15, 12)]), [true, true], "Added by name never chooses")
        XCTAssertEqual(unchosen([(false, 10...15, 12), (true, 10...15, 9)]), [false, false],
                       "A plan's 10-15 trained in, then copied")
        XCTAssertEqual(unchosen([(false, 10...15, 10)]), [false], "The bottom of the range counts as trained in it")
        XCTAssertEqual(unchosen([(false, 10...15, 5), (true, 10...15, 5)]), [true, true],
                       "A migrated or restored row trained at 5 chose nothing")
        XCTAssertEqual(unchosen([(false, 10...15, 9), (false, 10...15, 12), (true, 10...15, 5)]), [true, false, false],
                       "The first row trained in the range chooses it")
        XCTAssertEqual(unchosen([(false, 10...15, nil), (true, 10...15, 5)]), [true, true], "No sets, no evidence")
        XCTAssertEqual(unchosen([(true, 10...15, 5), (true, 8...12, 8), (true, 10...15, 12)]), [true, false, false],
                       "Set back to 10-15 by hand")
        XCTAssertEqual(unchosen([(true, 10...15, 5), (false, 4...6, 5), (true, 4...6, 5)]), [true, false, false])
        XCTAssertEqual(unchosen([]), [])
        XCTAssertEqual(unchosen([(false, 10...15, 9), (true, 10...15, 9)], fromPlan: [0]), [false, false],
                       "A plan's 10-15 is a choice even when its first session missed the bottom")
        XCTAssertEqual(unchosen([(true, 10...15, 9)], fromPlan: [0]), [true],
                       "Added by name inside a plan's workout still chose nothing")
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

    /// A 10-rep warm-up before 3 x 5 does not keep the 10-15 default: the
    /// working sets decide, as they do for the target.
    func test_warmUpSetDoesNotKeepTheDefaultRange() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Back squat", daysAgo: 3,
                     sets: [(135, 10, nil), (225, 5, nil), (225, 5, nil), (225, 5, nil)], lower: 10, upper: 15)
        let today = try service.startFreestyleSession(name: "Legs", at: day)
        let squat = try service.addCustomExercise(in: today, name: "Back squat")
        let draft = try service.suggestedSet(for: squat, before: day)
        XCTAssertEqual(draft.weightLbs, 225)
        XCTAssertEqual(draft.reps, 5, "Not 10 reps at the 5-rep load")
        XCTAssertEqual(draft.source, "Previous workout")
    }

    /// Starts `plan` `daysAgo` days before `day`, logs `sets` on its first
    /// exercise and finishes it.
    private func finishedPlan(_ service: LiftService, context: ModelContext, _ plan: LiftTemplate, daysAgo: Int,
                              prescription: PrescribedWorkout? = nil, sets: [(Double, Int)]) throws {
        let session = try service.startSession(template: plan, at: day.addingTimeInterval(TimeInterval(-daysAgo * 86_400)),
                                               prescription: prescription)
        let exercise = try XCTUnwrap(session.exercises?.first)
        for set in sets {
            try service.logSet(in: session, exercise: exercise, weightLbs: set.0, reps: set.1, restSeconds: 60)
        }
        session.durationMinutes = 30
        try context.save()
    }

    /// A plan's 10-15 that an exercise added by name copied is a chosen
    /// range: missing its bottom holds the load, on the prefill and in the
    /// planner's history, instead of reading 7-9 and adding weight.
    func test_planRangeCopiedByNameStillHoldsMissedReps() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        let plan = LiftTemplate(name: "Arms", focus: "", exercises: [
            LiftTemplateExercise(name: "Dumbbell curl", orderIndex: 0, targetSets: 3, targetReps: 10, targetRepsMax: 15)
        ])
        try finishedPlan(service, context: context, plan, daysAgo: 14, sets: Array(repeating: (30, 12), count: 3))
        let freestyle = try service.startFreestyleSession(name: "Arms", at: day.addingTimeInterval(-7 * 86_400))
        let added = try service.addCustomExercise(in: freestyle, name: "dumbbell curl")
        XCTAssertTrue(added.isCustom)
        XCTAssertEqual(added.progressionLowerReps...added.progressionUpperReps, 10...15, "Copied from the plan")
        for _ in 0..<3 { try service.logSet(in: freestyle, exercise: added, weightLbs: 35, reps: 9, restSeconds: 60) }
        freestyle.durationMinutes = 30
        try context.save()

        let today = try service.startFreestyleSession(name: "Arms", at: day)
        let next = try service.addCustomExercise(in: today, name: "Dumbbell curl")
        let draft = try service.suggestedSet(for: next, before: day)
        XCTAssertEqual(draft.weightLbs, 35, "Not 37.5 from a 7-9 range")
        XCTAssertEqual(draft.reps, 10)
        XCTAssertEqual(draft.source, "Hold: missed reps last time")

        let history = WorkoutPlanningContext.liftHistory(modelContext: context, asOf: day, calendar: Calendar.current)
        let curl = try XCTUnwrap(history.first?.exercises.first)
        XCTAssertEqual(curl.repsMin, 10, "The planner reads the chosen range too")
        XCTAssertEqual(curl.repsMax, 15)
    }

    /// A coach or planner plan's 10-15 missed on the exercise's very first
    /// session (the user picked a weight that was too heavy) is still the
    /// plan's choice: the next prefill and the planner hold the load at 10
    /// reps instead of reading 7-9 and adding weight.
    func test_planRangeMissedOnItsFirstSessionStaysChosen() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        let curls = LiftTemplate(name: "Arms", focus: "", exercises: [
            LiftTemplateExercise(name: "Dumbbell curl", orderIndex: 0, targetSets: 3, targetReps: 10, targetRepsMax: 15)
        ])
        let started = day.addingTimeInterval(-7 * 86_400)
        let prescription = PrescribedWorkout(generatedAt: started, forDate: started, workoutType: .liftA,
                                             modelUsed: "local-rules")
        context.insert(prescription)
        try finishedPlan(service, context: context, curls, daysAgo: 7, prescription: prescription,
                         sets: Array(repeating: (35, 9), count: 3))
        let planned = try XCTUnwrap(context.fetch(FetchDescriptor<LiftExercise>()).first)
        XCTAssertFalse(planned.isCustom)
        XCTAssertEqual(LiftService.planSessionIDs(modelContext: context), Set([planned.session?.sessionID].compactMap { $0 }))

        let today = try service.startFreestyleSession(name: "Arms", at: day)
        let next = try service.addCustomExercise(in: today, name: "Dumbbell curl")
        let draft = try service.suggestedSet(for: next, before: day)
        XCTAssertEqual(draft.weightLbs, 35, "Not 37.5 from a 7-9 range")
        XCTAssertEqual(draft.reps, 10)
        XCTAssertEqual(draft.source, "Hold: missed reps last time")

        let history = WorkoutPlanningContext.liftHistory(modelContext: context, asOf: day, calendar: Calendar.current)
        let curl = try XCTUnwrap(history.first { !$0.exercises.isEmpty }?.exercises.first)
        XCTAssertEqual(curl.repsMin, 10, "The planner keeps the plan's range")
        XCTAssertEqual(curl.repsMax, 15)
    }

    /// A Repeat of a workout done at 12 reps keeps 10-15 on a row not added
    /// by name. Trained at 12, it chose the range, so a later miss by name
    /// holds the load at 10 reps instead of reading 7-9.
    func test_repeatTrainedInTheRangeChoosesIt() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Dumbbell curl", daysAgo: 20,
                     sets: Array(repeating: (30.0, 12, Int?.none), count: 3), lower: 10, upper: 15)
        let first = try XCTUnwrap(try context.fetch(FetchDescriptor<LiftSession>()).first)
        let plan = try XCTUnwrap(LiftService.template(repeating: first))
        try finishedPlan(service, context: context, plan, daysAgo: 13, sets: Array(repeating: (32.5, 12), count: 3))
        let repeated = try context.fetch(FetchDescriptor<LiftExercise>()).filter { !$0.isCustom }
        XCTAssertEqual(repeated.map { $0.progressionLowerReps...$0.progressionUpperReps }, [10...15],
                       "12 falls inside the exercise's own 10-15")
        try finished(service, context: context, name: "Dumbbell curl", daysAgo: 6,
                     sets: Array(repeating: (35.0, 9, Int?.none), count: 3), lower: 10, upper: 15)

        let today = try service.startFreestyleSession(name: "Arms", at: day)
        let curl = try service.addCustomExercise(in: today, name: "Dumbbell curl")
        let draft = try service.suggestedSet(for: curl, before: day)
        XCTAssertEqual(draft.weightLbs, 35, "Not 37.5 from a 7-9 range")
        XCTAssertEqual(draft.reps, 10)
        XCTAssertEqual(draft.source, "Hold: missed reps last time")
        let history = WorkoutPlanningContext.liftHistory(modelContext: context, asOf: day, calendar: Calendar.current)
        let planned = try XCTUnwrap(history.first?.exercises.first)
        XCTAssertEqual(planned.repsMin, 10)
        XCTAssertEqual(planned.repsMax, 15)
    }

    /// The planner's history reads a range from the logged reps for an
    /// exercise only ever added by name with the default.
    func test_plannerHistoryDerivesTheRangeForANeverChosenDefault() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Back squat", daysAgo: 3,
                     sets: Array(repeating: (225.0, 5, Int?.none), count: 5), lower: 10, upper: 15)
        let history = WorkoutPlanningContext.liftHistory(modelContext: context, asOf: day, calendar: Calendar.current)
        let squat = try XCTUnwrap(history.first?.exercises.first)
        XCTAssertEqual(squat.repsMin, 4)
        XCTAssertEqual(squat.repsMax, 6)
    }

    /// A "Lift A" row from before SchemaV12, written as the migration left
    /// it: not added by name, 10-15 from the migration, trained at 4 x 5.
    /// It chose nothing, so neither it nor the exercise added by name after
    /// it (which copies 10-15) holds at 10 reps; both read 4-6 from the
    /// logged reps, on the prefill and in the planner's history.
    func test_migratedTemplateRowDoesNotChooseTheDefault() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        let liftA = LiftSession(date: day.addingTimeInterval(-90 * 86_400), template: "Lift A")
        liftA.sessionID = nil
        context.insert(liftA)
        let legacy = LiftExercise(name: "Back Squat", orderIndex: 0)
        context.insert(legacy)
        legacy.session = liftA
        liftA.exercises = [legacy]
        var sets: [LiftSet] = []
        for index in 0..<4 {
            let set = LiftSet(weightLbs: 205, reps: 5, orderIndex: index)
            context.insert(set)
            set.exercise = legacy
            sets.append(set)
        }
        legacy.sets = sets
        liftA.durationMinutes = 50
        try context.save()
        XCTAssertFalse(legacy.isCustom)
        XCTAssertEqual(legacy.progressionLowerReps...legacy.progressionUpperReps, 10...15)

        let lastWeekDate = day.addingTimeInterval(-7 * 86_400)
        let lastWeek = try service.startFreestyleSession(name: "Legs", at: lastWeekDate)
        let added = try service.addCustomExercise(in: lastWeek, name: "back squat")
        XCTAssertEqual(added.progressionLowerReps...added.progressionUpperReps, 10...15, "Copied from the Lift A row")
        let fromLegacy = try service.suggestedSet(for: added, before: lastWeekDate)
        XCTAssertEqual(fromLegacy.weightLbs, 205)
        XCTAssertEqual(fromLegacy.reps, 5, "Not 10 reps at the 5-rep load")
        XCTAssertEqual(fromLegacy.source, "Previous workout")
        for _ in 0..<5 { try service.logSet(in: lastWeek, exercise: added, weightLbs: 225, reps: 5, restSeconds: 120) }
        lastWeek.durationMinutes = 45
        try context.save()

        let today = try service.startFreestyleSession(name: "Legs", at: day)
        let squat = try service.addCustomExercise(in: today, name: "Back Squat")
        let draft = try service.suggestedSet(for: squat, before: day)
        XCTAssertEqual(draft.weightLbs, 225)
        XCTAssertEqual(draft.reps, 5, "Not 225 x 10, held for missed reps")
        XCTAssertEqual(draft.source, "Previous workout")

        let history = WorkoutPlanningContext.liftHistory(modelContext: context, asOf: day, calendar: Calendar.current)
        let planned = try XCTUnwrap(history.first?.exercises.first)
        XCTAssertEqual(planned.repsMin, 4)
        XCTAssertEqual(planned.repsMax, 6)
    }

    /// A JSON backup written before 2026-12-17 has no `isCustom`, so its
    /// restore drops it: 5 x 5 rows added by name come back not added by
    /// name, with 10-15. Trained below the range, they chose nothing, so the
    /// prefill and the planner still read 4-6, and an exercise added by name
    /// after the restore still progresses. Current exports carry the flag
    /// (test_currentExportKeepsIsCustom); this test strips it.
    func test_restoredRowsDoNotChooseTheDefault() throws {
        let source = try InMemoryContainer.make()
        let fiveByFive = Array(repeating: (225.0, 5, Int?.none), count: 5)
        try finished(liftService(source.mainContext), context: source.mainContext, name: "Back squat", daysAgo: 10,
                     sets: fiveByFive, lower: 10, upper: 15)
        let restored = try InMemoryContainer.make()
        let olderBackup = try Self.removingExerciseIsCustom(
            from: try JSONExportService.export(modelContext: source.mainContext))
        try JSONImportService.restore(data: olderBackup, modelContext: restored.mainContext)
        let rows = try restored.mainContext.fetch(FetchDescriptor<LiftExercise>())
        XCTAssertEqual(rows.map(\.isCustom), [false], "A backup without isCustom restores it as false")
        XCTAssertEqual(rows.first.map { $0.progressionLowerReps...$0.progressionUpperReps }, 10...15)

        let service = liftService(restored.mainContext)
        let today = try service.startFreestyleSession(name: "Legs", at: day)
        let squat = try service.addCustomExercise(in: today, name: "Back squat")
        let draft = try service.suggestedSet(for: squat, before: day)
        XCTAssertEqual(draft.weightLbs, 225)
        XCTAssertEqual(draft.reps, 5, "Not 225 x 10, held for missed reps")
        XCTAssertEqual(draft.source, "Previous workout")
        let history = WorkoutPlanningContext.liftHistory(modelContext: restored.mainContext, asOf: day,
                                                         calendar: Calendar.current)
        let planned = try XCTUnwrap(history.first?.exercises.first)
        XCTAssertEqual(planned.repsMin, 4)
        XCTAssertEqual(planned.repsMax, 6)

        try finished(service, context: restored.mainContext, name: "Back squat", daysAgo: 3,
                     sets: Array(repeating: (225.0, 6, Int?.none), count: 5), lower: 10, upper: 15)
        let next = try service.suggestedSet(for: squat, before: day)
        XCTAssertEqual(next.weightLbs, 230)
        XCTAssertEqual(next.reps, 4)
        XCTAssertEqual(next.source, "Progression: +5 lb")
    }

    func test_currentExportKeepsIsCustom() throws {
        let source = try InMemoryContainer.make()
        try finished(liftService(source.mainContext), context: source.mainContext, name: "Back squat", daysAgo: 10,
                     sets: Array(repeating: (225.0, 5, Int?.none), count: 5), lower: 10, upper: 15)
        let restored = try InMemoryContainer.make()
        try JSONImportService.restore(data: try JSONExportService.export(modelContext: source.mainContext),
                                      modelContext: restored.mainContext)
        let rows = try restored.mainContext.fetch(FetchDescriptor<LiftExercise>())
        XCTAssertEqual(rows.map(\.isCustom), [true], "The export carries isCustom")
    }

    /// The export with every exercise's `isCustom` key removed, the shape of
    /// a backup written before the key existed.
    private static func removingExerciseIsCustom(from data: Data) throws -> Data {
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let sessions = try XCTUnwrap(json["liftSessions"] as? [[String: Any]])
        json["liftSessions"] = sessions.map { session -> [String: Any] in
            var session = session
            let exercises = session["exercises"] as? [[String: Any]] ?? []
            session["exercises"] = exercises.map { exercise -> [String: Any] in
                var exercise = exercise
                exercise.removeValue(forKey: "isCustom")
                return exercise
            }
            return session
        }
        return try JSONSerialization.data(withJSONObject: json)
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
        XCTAssertTrue(LiftService.lightenedSessionIDs(modelContext: context, since: day.addingTimeInterval(86_400)).isEmpty,
                      "Plans for days before `since` are not read")

        let today = try service.startFreestyleSession(name: "Legs", at: day)
        let next = try service.addCustomExercise(in: today, name: "Leg press")
        let draft = try service.suggestedSet(for: next, before: day)
        XCTAssertEqual(draft.weightLbs, 205, "Not 147.5 from the 70% day")
    }

    /// Four downgrade-day workouts in a row: the prefill and the planner's
    /// history still progress from the normal session before them.
    func test_suggestedSetFindsTheNormalSessionBeforeFourLightDays() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let service = liftService(context)
        try finished(service, context: context, name: "Leg press", daysAgo: 12, sets: [(200, 12, 2), (200, 12, 2), (200, 12, 2)])
        let lighter = LiftTemplate(name: "Legs", focus: "", exercises: [
            LiftTemplateExercise(name: "Leg press", orderIndex: 0, targetSets: 2, targetReps: 8,
                                 suggestedWeightLbs: 140, targetRepsMax: 12)
        ])
        for daysAgo in [8, 6, 4, 2] {
            let date = day.addingTimeInterval(TimeInterval(-daysAgo * 86_400))
            let plan = PrescribedWorkout(generatedAt: date, forDate: date, workoutType: .liftA,
                                         template: try WorkoutPlan.Template(
                                            generatedWith: WorkoutPlan.Fingerprint(recovery: "downgrade", minutes: 30))
                                            .jsonString())
            context.insert(plan)
            try finishedPlan(service, context: context, lighter, daysAgo: daysAgo, prescription: plan,
                             sets: [(140, 12), (140, 12)])
        }
        XCTAssertEqual(LiftService.lightenedSessionIDs(modelContext: context).count, 4)

        let today = try service.startFreestyleSession(name: "Legs", at: day)
        let next = try service.addCustomExercise(in: today, name: "Leg press")
        let draft = try service.suggestedSet(for: next, before: day)
        XCTAssertEqual(draft.weightLbs, 205, "Not 145 from the 70% days")
        XCTAssertEqual(draft.source, "Progression: +5 lb")

        let history = WorkoutPlanningContext.liftHistory(modelContext: context, asOf: day, calendar: Calendar.current)
        XCTAssertEqual(history.map(\.lightened), [true, true, true, true, false])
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
