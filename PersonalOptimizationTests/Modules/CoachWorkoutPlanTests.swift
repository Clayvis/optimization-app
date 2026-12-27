import XCTest
import SwiftData
@testable import PersonalOptimization

/// CoachService's workout of the day with a stubbed API: the local plan
/// without a key or when the coach fails, validation and PrescriptionGuard
/// on coach plans, the planning context in the prompt, rebuilding a plan
/// nobody started, and the Sunday weekly-program week.
@MainActor
final class CoachWorkoutPlanTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var profile: UserProfile!
    private let tokyo = TimeZone(identifier: "Asia/Tokyo") ?? .gmt
    /// Monday, December 14, 2026, 08:00 in Tokyo (set in setUp).
    private var clock = Date.distantPast

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tokyo
        return calendar
    }

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
        profile = UserProfile(name: "Test")
        profile.setMetadata("dailyWorkout.goalMinutes", value: 30)
        context.insert(profile)
        try context.save()
        clock = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 8)))
    }

    override func tearDown() async throws {
        profile = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    private func service(_ api: PlanStubAPI) -> CoachService {
        CoachService(modelContext: context, timezone: tokyo, api: api, now: { [unowned self] in self.clock })
    }

    private func template(_ prescription: PrescribedWorkout) -> WorkoutPlan.Template {
        WorkoutPlan.Template.read(prescription.template)
    }

    private func todayLog(sleep: Double? = nil, achillesPain: Int? = nil) throws {
        let log = DailyLog(date: clock, calendar: calendar)
        log.sleepHours = sleep
        log.achillesPain = achillesPain
        context.insert(log)
        try context.save()
    }

    private static let validLift = """
    Here is today's plan:
    {"creativeTitle":"Leg Focus","workoutType":"lift_a","rationale":"Legs are rested.",
     "reasons":["Legs last trained 5 days ago","Fits your 30 min"],"estimatedMinutes":28,
     "template":{"exercises":[{"name":"Goblet squat","muscleGroup":"quads","sets":3,"repsMin":8,"repsMax":12,
     "rir":2,"weightLbs":null,"restSec":120}]}}
    Enjoy.
    """

    // MARK: - Local plan

    func test_withoutAPIKey_savesTheLocalPlan() async throws {
        let api = PlanStubAPI(error: ClaudeAPIError.missingAPIKey)
        let plan = try await awaitPlan(service(api))
        XCTAssertEqual(plan.modelUsed, "local-rules")
        XCTAssertEqual(plan.status, .suggested)
        XCTAssertEqual(plan.workoutType, .liftA, "No schedule and no training this week: a lift")
        XCTAssertNoThrow(try SuggestedLiftPlan.read(plan), "The local lift starts like a coach plan")
        XCTAssertNil(template(plan).note, "No key is not an outage")
        XCTAssertFalse(template(plan).reasons?.isEmpty ?? true)
        XCTAssertEqual(template(plan).generatedWith, WorkoutPlan.Fingerprint(recovery: "normal", minutes: 30))
        XCTAssertLessThanOrEqual(template(plan).estimatedMinutes ?? 99, 30)
    }

    func test_withoutAIConsent_savesTheLocalPlanWithoutTheOfflineNote() async throws {
        let api = PlanStubAPI(error: ClaudeAPIError.consentRequired)
        let plan = try await awaitPlan(service(api))
        XCTAssertEqual(plan.modelUsed, "local-rules")
        XCTAssertEqual(plan.status, .suggested)
        XCTAssertNil(template(plan).note, "Sharing turned off is a choice, not an outage")
    }

    /// Daily AI use set to Off, or the day's allowance used up.
    func test_withoutAIAllowance_savesTheLocalPlanWithoutTheOfflineNote() async throws {
        for dailyBudget in [0, 25_000] {
            let api = PlanStubAPI(error: ClaudeAPIError.budgetExceeded(spentToday: dailyBudget, dailyBudget: dailyBudget,
                                                                       estimated: 5_000))
            let plan = try await awaitPlan(service(api))
            XCTAssertEqual(plan.modelUsed, "local-rules")
            XCTAssertNil(template(plan).note, "The person's own allowance is a choice, not an outage")
        }
    }

    func test_coachFailure_savesTheLocalPlanWithTheOfflineNote() async throws {
        let api = PlanStubAPI(error: ClaudeAPIError.http(500, "overloaded"))
        let plan = try await awaitPlan(service(api))
        XCTAssertEqual(plan.modelUsed, "local-rules")
        XCTAssertNotEqual(plan.workoutType, .rest, "Never a silent rest day")
        XCTAssertEqual(template(plan).note, "Coach offline, built from your history")
        XCTAssertTrue(plan.rationale.hasPrefix("Coach offline, built from your history."))
    }

    func test_unusableReplies_fallBackToTheLocalPlan() async throws {
        let replies = [
            "this is not json",
            #"{"workoutType":"lift_a","rationale":"Cut off","template":{"exercises":[{"name":"Squat","sets":3,"#,
            #"{"workoutType":"yoga_flow","rationale":"Unknown type","template":{}}"#,
            #"{"workoutType":"lift_a","rationale":"Ranges as text","template":{"exercises":[{"name":"Squat","sets":3,"reps":"8-10","weightLbs":"135-155"}]}}"#,
            #"{"workoutType":"lift_b","rationale":"No exercises","template":{}}"#
        ]
        let api = PlanStubAPI(text: "")
        let coach = service(api)
        for reply in replies {
            api.text = reply
            clock += 60
            let plan = try await awaitPlan(coach, force: true)
            XCTAssertEqual(plan.modelUsed, "local-rules", reply)
            XCTAssertEqual(template(plan).note, CoachService.offlineNote, reply)
            XCTAssertNotEqual(plan.workoutType, .rest, reply)
            XCTAssertNoThrow(try SuggestedLiftPlan.read(plan), reply)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PrescribedWorkout>()), 1, "Each rebuild updates today's row")
    }

    // MARK: - Coach plan

    func test_coachReplyWithSurroundingText_isParsedValidatedAndSaved() async throws {
        let api = PlanStubAPI(text: Self.validLift)
        let plan = try await awaitPlan(service(api))
        XCTAssertEqual(plan.modelUsed, profile.anthropicModel)
        XCTAssertEqual(plan.creativeTitle, "Leg Focus")
        let lift = try SuggestedLiftPlan.read(plan)
        XCTAssertEqual(lift.exercises.first?.name, "Goblet squat")
        XCTAssertEqual(lift.exercises.first?.reps, 8)
        XCTAssertEqual(lift.exercises.first?.repsMax, 12)
        XCTAssertEqual(lift.reasons, ["Legs last trained 5 days ago", "Fits your 30 min"])
        XCTAssertEqual(template(plan).estimatedMinutes, 28)
        XCTAssertNil(template(plan).note)
        XCTAssertEqual(api.maxTokens, 2000)
    }

    func test_promptCarriesWeekdayScheduleBudgetHistoryAndExerciseNames() async throws {
        context.insert(ScheduleBlock(dayOfWeek: 1, startTime: "09:30", endTime: "11:00", activity: "Lift A",
                                     type: .training, module: "lift_a"))
        let lifts = LiftService(modelContext: context, templatesFile: LiftTemplatesFile(version: 1, templates: []))
        let session = try lifts.startFreestyleSession(name: "Pull day", at: clock.addingTimeInterval(-2 * 86_400))
        let pulldown = try lifts.addCustomExercise(in: session, name: "Lat pulldown")
        try lifts.logSet(in: session, exercise: pulldown, weightLbs: 140, reps: 12, repsInReserve: 2)
        session.durationMinutes = 50
        try context.save()

        let api = PlanStubAPI(text: Self.validLift)
        _ = try await awaitPlan(service(api))
        let prompt = api.userPrompt
        XCTAssertTrue(prompt.contains("Today is Monday, December 14."), prompt)
        XCTAssertTrue(prompt.contains("Scheduled training today: Lift A (lift_a), 09:30-11:00."), prompt)
        XCTAssertTrue(prompt.contains("Workout time budget: 30 min"), prompt)
        XCTAssertTrue(prompt.contains("=== Recent training (last 14 days) ==="), prompt)
        XCTAssertTrue(prompt.contains("Pull day, 50 min: Lat pulldown top 140x12 @RIR 2, 1 set"), prompt)
        XCTAssertTrue(prompt.contains("Exercise names the user logs (reuse verbatim): Lat pulldown."), prompt)
        XCTAssertTrue(api.systemPrompt.contains("repsMin"), "The output schema matches SuggestedLiftPlan")
        XCTAssertFalse(api.systemPrompt.contains("\"weightLbs\": 225"), "No invented example load")
    }

    func test_coachPlanIsGuardedForRecoveryAndAchilles() async throws {
        try todayLog(sleep: 5.0, achillesPain: 6)
        let api = PlanStubAPI(text: """
        {"creativeTitle":"Leg Blast","workoutType":"lift_a","rationale":"Go.","template":{"exercises":[
        {"name":"Back squat","sets":3,"repsMin":6,"repsMax":10,"rir":2,"weightLbs":200,"restSec":120},
        {"name":"Standing calf raise","sets":4,"reps":12,"rir":0,"weightLbs":150,"restSec":60},
        {"name":"Box jump","sets":3,"reps":5}]}}
        """)
        let plan = try await awaitPlan(service(api))
        let lift = try SuggestedLiftPlan.read(plan)
        XCTAssertEqual(lift.exercises.map(\.name), ["Back squat", "Seated calf raise", "Leg press"])
        XCTAssertEqual(lift.exercises.map(\.sets), [2, 3, 2])
        XCTAssertEqual(lift.exercises.first?.weightLbs, 140)
        XCTAssertEqual(lift.exercises.map(\.rir), [3, 3, 3])
        XCTAssertEqual(lift.reasons.first, "Lighter today: Sleep last night was 5h 0m")
        XCTAssertEqual(template(plan).generatedWith?.recovery, "downgrade")
    }

    func test_restVerdictSavesARestDayWithoutAskingTheCoach() async throws {
        try todayLog(sleep: 4.0)
        let api = PlanStubAPI(text: Self.validLift)
        let plan = try await awaitPlan(service(api))
        XCTAssertEqual(plan.workoutType, .rest)
        XCTAssertEqual(plan.creativeTitle, "Recovery Day")
        XCTAssertTrue(template(plan).reasons?.first?.hasPrefix("Sleep last night was 4h 0m") == true)
        XCTAssertEqual(api.callCount, 0, "A rest verdict always ends as rest, so no paid call")
        XCTAssertEqual(plan.modelUsed, LocalWorkoutPlanner.source)
        XCTAssertEqual(template(plan).generatedWith?.recovery, "rest")
    }

    // MARK: - One request at a time

    private var sharedResults: [PrescribedWorkout] = []

    /// Today's hero and the plan card ask at the same moment; one coach call
    /// serves both and both get the same row.
    func test_concurrentRequestsShareOneCoachCall() async throws {
        let api = PlanStubAPI(text: Self.validLift)
        api.delayNanoseconds = 50_000_000
        let hero = service(api)
        let card = service(api)
        let first = Task { @MainActor in self.sharedResults.append(try await hero.prescribeTodaysWorkout(profile: self.profile)) }
        let second = Task { @MainActor in self.sharedResults.append(try await card.prescribeTodaysWorkout(profile: self.profile)) }
        try await first.value
        try await second.value
        XCTAssertEqual(api.callCount, 1)
        XCTAssertEqual(sharedResults.count, 2)
        XCTAssertTrue(sharedResults[0] === sharedResults[1])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<PrescribedWorkout>()), 1)
    }

    // MARK: - Rebuilding

    func test_suggestedPlanIsRebuiltWhenTheBudgetOrRecoveryChanges() async throws {
        let api = PlanStubAPI(error: ClaudeAPIError.missingAPIKey)
        let coach = service(api)
        let first = try await awaitPlan(coach)
        let firstCount = try SuggestedLiftPlan.read(first).exercises.count
        clock += 60
        let again = try await awaitPlan(coach)
        XCTAssertTrue(again === first)
        XCTAssertEqual(api.callCount, 1, "Nothing changed: the saved plan is returned")

        profile.setMetadata("dailyWorkout.goalMinutes", value: 60)
        try context.save()
        let longer = try await awaitPlan(coach)
        XCTAssertEqual(api.callCount, 2)
        XCTAssertEqual(template(longer).generatedWith?.minutes, 60)
        XCTAssertGreaterThan(try SuggestedLiftPlan.read(longer).exercises.count, firstCount)

        try todayLog(sleep: 5.0)
        clock += 60
        let easier = try await awaitPlan(coach)
        XCTAssertEqual(api.callCount, 3)
        XCTAssertEqual(template(easier).generatedWith?.recovery, "downgrade")

        easier.sessionUUID = UUID()
        easier.status = .accepted
        try context.save()
        profile.setMetadata("dailyWorkout.goalMinutes", value: 20)
        try context.save()
        let kept = try await awaitPlan(coach)
        XCTAssertTrue(kept === easier, "A started plan is never rebuilt")
        XCTAssertEqual(api.callCount, 3)
    }

    /// The Achilles score is logged after a basketball game, so today's row
    /// has none before the game. The plan reads the newest score from the
    /// last three days.
    func test_achillesPainFromTheLastDaysReachesThePlan() throws {
        let twoDaysAgo = DailyLog(date: try XCTUnwrap(calendar.date(byAdding: .day, value: -2, to: clock)), calendar: calendar)
        twoDaysAgo.achillesPain = 8
        let older = DailyLog(date: try XCTUnwrap(calendar.date(byAdding: .day, value: -4, to: clock)), calendar: calendar)
        older.achillesPain = 3
        context.insert(twoDaysAgo)
        context.insert(older)
        try context.save()
        let planning = WorkoutPlanningContext.make(modelContext: context, profile: profile, asOf: clock, calendar: calendar)
        XCTAssertEqual(planning.input.achillesPain, 8)
        XCTAssertEqual(planning.fingerprint.achillesPain, 7)
        XCTAssertTrue(planning.guardContext.achillesPainful)

        twoDaysAgo.achillesPain = nil
        try context.save()
        let later = WorkoutPlanningContext.make(modelContext: context, profile: profile, asOf: clock, calendar: calendar)
        XCTAssertNil(later.input.achillesPain, "A score from four days ago is too old")
        XCTAssertEqual(later.fingerprint, WorkoutPlan.Fingerprint(recovery: "normal", minutes: 30))
    }

    func test_addingAnAchillesRestrictionRebuildsASuggestedPlan() async throws {
        let api = PlanStubAPI(error: ClaudeAPIError.missingAPIKey)
        let coach = service(api)
        _ = try await awaitPlan(coach)
        XCTAssertEqual(api.callCount, 1)
        profile.restrictionsCSV = "Achilles tendonosis"
        try context.save()
        let rebuilt = try await awaitPlan(coach)
        XCTAssertEqual(api.callCount, 2)
        XCTAssertEqual(template(rebuilt).generatedWith?.achillesRestricted, true)
    }

    func test_olderPlansWithoutAFingerprintAreKept() async throws {
        let day = calendar.startOfDay(for: clock)
        let legacy = PrescribedWorkout(generatedAt: clock, forDate: day, workoutType: .liftA,
                                       template: #"{"exercises":[{"name":"Goblet squat","sets":3,"reps":10}]}"#)
        context.insert(legacy)
        try context.save()
        let api = PlanStubAPI(error: ClaudeAPIError.missingAPIKey)
        let kept = try await awaitPlan(service(api))
        XCTAssertTrue(kept === legacy)
        XCTAssertEqual(api.callCount, 0)
    }

    // MARK: - Weekly program week

    func test_weeklyProgramOnSundayCoversTheComingWeek() async throws {
        let sunday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 13, hour: 18)))
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 14)))
        let wednesday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 7)))
        XCTAssertEqual(CoachService.programWeekStart(for: sunday, calendar: calendar), monday)
        XCTAssertEqual(CoachService.programWeekStart(for: monday.addingTimeInterval(3_600), calendar: calendar), monday)
        XCTAssertEqual(CoachService.programWeekStart(for: wednesday, calendar: calendar), monday)

        clock = sunday
        let api = PlanStubAPI(text: #"{"narrative":"Build.","days":{"mon":{"workoutType":"lift_a"}}}"#)
        let program = try await service(api).generateWeeklyProgrammingPass()
        XCTAssertEqual(program.weekStartDate, monday, "Sunday plans the week that starts tomorrow")
        XCTAssertTrue(service(api).activeWeeklyProgram() === program)
    }

    // MARK: - Helpers

    private func awaitPlan(_ coach: CoachService, force: Bool = false) async throws -> PrescribedWorkout {
        try await coach.prescribeTodaysWorkout(profile: profile, forceRefresh: force)
    }
}

@MainActor
private final class PlanStubAPI: CoachAPIInvoking {
    nonisolated(unsafe) var text: String
    nonisolated(unsafe) var error: Error?
    nonisolated(unsafe) var callCount = 0
    nonisolated(unsafe) var userPrompt = ""
    nonisolated(unsafe) var systemPrompt = ""
    nonisolated(unsafe) var maxTokens = 0
    /// How long a call takes, so a second caller can arrive meanwhile.
    nonisolated(unsafe) var delayNanoseconds: UInt64 = 0

    init(text: String = "{}", error: Error? = nil) {
        self.text = text
        self.error = error
    }

    nonisolated func complete(model: String,
                              systemPrompt: String,
                              userPrompt: String,
                              maxTokens: Int) async throws -> ClaudeAPIClient.Response {
        callCount += 1
        self.systemPrompt = systemPrompt
        self.userPrompt = userPrompt
        self.maxTokens = maxTokens
        if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
        if let error { throw error }
        return ClaudeAPIClient.Response(text: text, inputTokens: 100, outputTokens: 50, modelUsed: .sonnet46)
    }
}
