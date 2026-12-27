import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class ProfileServiceTests: XCTestCase {

    func test_currentOrCreate_createsWhenAbsent() throws {
        let container = try InMemoryContainer.make()
        let ctx = container.mainContext
        XCTAssertTrue(try ctx.fetch(FetchDescriptor<UserProfile>()).isEmpty)

        let profile = ProfileService.currentOrCreate(modelContext: ctx)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<UserProfile>()).count, 1)
        XCTAssertEqual(profile.timezone, TimeZone.current.identifier, "Default timezone follows the device.")
    }

    func test_currentOrCreate_idempotentOnSecondCall() throws {
        let container = try InMemoryContainer.make()
        let ctx = container.mainContext
        let first = ProfileService.currentOrCreate(modelContext: ctx)
        let second = ProfileService.currentOrCreate(modelContext: ctx)
        XCTAssertTrue(first === second, "Second call must return the same instance.")
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<UserProfile>()).count, 1)
    }

    func test_currentOrCreate_preservesExistingFields() throws {
        let container = try InMemoryContainer.make()
        let ctx = container.mainContext
        let profile = ProfileService.currentOrCreate(modelContext: ctx)
        profile.name = "Clay"
        profile.dailyTokenBudget = 25_000
        profile.onboardingCompleted = true
        try ctx.save()

        let again = ProfileService.currentOrCreate(modelContext: ctx)
        XCTAssertEqual(again.name, "Clay")
        XCTAssertEqual(again.dailyTokenBudget, 25_000)
        XCTAssertTrue(again.onboardingCompleted)
    }

    func test_currentOrCreate_defaultsAreSane() throws {
        let container = try InMemoryContainer.make()
        let profile = ProfileService.currentOrCreate(modelContext: container.mainContext)
        XCTAssertEqual(profile.timezone, TimeZone.current.identifier)
        XCTAssertFalse(profile.travelModeFollowsDevice)
        XCTAssertEqual(profile.sex, QuickProfileDraft.unspecifiedSex)
        XCTAssertFalse(profile.achillesCheckInEnabled, "New installs do not get the owner's rehab check-in.")
        XCTAssertEqual(profile.kidDropoffHHMM, "", "New installs start with no school run.")
        XCTAssertEqual(profile.kidPickupHHMM, "")
        XCTAssertFalse(profile.hasSchoolRun)
        XCTAssertFalse(profile.usesMetric)
        XCTAssertEqual(profile.sleepWindowStartHHMM, "22:00")
        XCTAssertEqual(profile.sleepWindowEndHHMM, "07:00")
        XCTAssertEqual(profile.dailyTokenBudget, 50_000)
        XCTAssertEqual(profile.anthropicModel, ClaudeModel.standard.rawValue,
                       "A new profile starts on the current model")
        XCTAssertEqual(profile.mascotVariant, "ninja_male")
        XCTAssertTrue(profile.mascotEnabled)
        XCTAssertFalse(profile.onboardingCompleted)
    }

    private func quickDraft() -> QuickProfileDraft {
        var draft = QuickProfileDraft()
        draft.name = "  Alex  "
        draft.heightMajor = "5"
        draft.heightMinor = "4"
        draft.weight = "145"
        draft.goal = "Get stronger"
        draft.weeklyWorkouts = 4
        draft.dailyMinutes = 20
        draft.mascotVariant = "ninja_female"
        return draft
    }

    func test_quickSetupStartsWithNoAssumedMeasurements() {
        let draft = QuickProfileDraft()
        XCTAssertNil(draft.heightInches)
        XCTAssertNil(draft.weightLbs)
        XCTAssertThrowsError(try draft.validateBody())
    }

    func test_quickSetupSavesProfileAndActualDailyTargetsTogether() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = ProfileService.currentOrCreate(modelContext: context)
        let suite = "QuickProfileTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try ProfileService.completeQuickSetup(quickDraft(), profile: profile, modelContext: context, defaults: defaults)
        let saved = try ModelContext(container).fetch(FetchDescriptor<UserProfile>()).first!
        XCTAssertEqual(saved.name, "Alex")
        XCTAssertEqual(saved.heightInches, 64)
        XCTAssertEqual(saved.weightLbs, 145)
        XCTAssertEqual(saved.primaryGoal, "Get stronger")
        XCTAssertEqual(saved.weeklyTrainingTargetSessions, 4)
        XCTAssertEqual(saved.mascotVariant, "ninja_female")
        XCTAssertEqual(saved.timezone, TimeZone.current.identifier)
        XCTAssertTrue(saved.onboardingCompleted)
        XCTAssertEqual(saved.metadata("quickProfile.completed", as: Bool.self), true)
        XCTAssertEqual(defaults.integer(forKey: "dailyWorkout.goalMinutes"), 20)
        XCTAssertEqual(defaults.integer(forKey: "dailyWorkout.weeklyGoal"), 4)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutEvent>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ScheduleBlock>()), 0)
    }

    func test_quickSetupConvertsMetricAndKeepsUnitSwitchValues() throws {
        var draft = quickDraft()
        draft.changeUnits(toMetric: true)
        XCTAssertEqual(draft.heightInches ?? 0, 64, accuracy: 0.01)
        XCTAssertEqual(draft.weightLbs ?? 0, 145, accuracy: 0.02)
        try draft.validateBody()
        draft.changeUnits(toMetric: false)
        XCTAssertEqual(draft.heightInches ?? 0, 64, accuracy: 0.01)
        XCTAssertEqual(draft.weightLbs ?? 0, 145, accuracy: 0.03)
        draft.usesMetric = true
        draft.heightMajor = "180"
        draft.weight = "80"
        XCTAssertEqual(draft.heightInches ?? 0, 70.866, accuracy: 0.001)
        XCTAssertEqual(draft.weightLbs ?? 0, 176.370, accuracy: 0.001)
        draft.heightMajor = "182.87"
        draft.changeUnits(toMetric: false)
        XCTAssertEqual(draft.heightMajor, "6")
        XCTAssertEqual(draft.heightMinor, "0", "Rounding carries into feet instead of producing 12 inches")
        XCTAssertEqual(draft.heightInches ?? 0, 72, accuracy: 0.01)
        try draft.validateBody()
    }

    func test_invalidQuickSetupCannotOverwriteOrFinishProfile() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = ProfileService.currentOrCreate(modelContext: context)
        profile.name = "Original"
        try context.save()
        for value in ["", "nan", "inf", "-2", "100000000000000000000000"] {
            var draft = quickDraft()
            draft.weight = value
            XCTAssertThrowsError(try ProfileService.completeQuickSetup(draft, profile: profile, modelContext: context))
            XCTAssertFalse(profile.onboardingCompleted)
            XCTAssertEqual(profile.name, "Original")
            XCTAssertNil(profile.primaryGoal)
        }
        var draft = quickDraft()
        draft.heightMinor = "12"
        XCTAssertThrowsError(try draft.validateBody())
        draft = quickDraft()
        draft.weeklyWorkouts = 0
        XCTAssertThrowsError(try ProfileService.completeQuickSetup(draft, profile: profile, modelContext: context))
        XCTAssertFalse(profile.onboardingCompleted)
    }

    func test_repeatedQuickSetupPreservesReturningUsersSettings() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = ProfileService.currentOrCreate(modelContext: context)
        profile.name = "Existing"
        profile.weightLbs = 170
        profile.primaryGoal = "My own goal"
        profile.onboardingCompleted = true
        try context.save()
        try ProfileService.completeQuickSetup(quickDraft(), profile: profile, modelContext: context)
        XCTAssertEqual(profile.name, "Existing")
        XCTAssertEqual(profile.weightLbs, 170)
        XCTAssertEqual(profile.primaryGoal, "My own goal")
        XCTAssertNil(profile.metadata("quickProfile.completed", as: Bool.self))
    }

    // MARK: - Forgiving body input (any-user setup)

    func test_imperialHeightAcceptsEmptyInchesDecimalFeetAndTotalInches() {
        var draft = QuickProfileDraft()
        draft.heightMajor = "5"
        draft.heightMinor = ""
        XCTAssertEqual(draft.heightInches, 60, "Empty inches count as 0")
        draft.heightMinor = "  "
        XCTAssertEqual(draft.heightInches, 60)
        draft.heightMajor = "5.5"
        draft.heightMinor = ""
        XCTAssertEqual(draft.heightInches ?? 0, 66, accuracy: 0.001, "Decimal feet are accepted")
        draft.heightMajor = "64"
        XCTAssertEqual(draft.heightInches, 64, "A large feet value with no inches is a total in inches")
        draft.heightMinor = "3"
        XCTAssertNil(draft.heightInches, "Total inches plus extra inches is ambiguous")
        draft.heightMajor = "5"
        draft.heightMinor = "12"
        XCTAssertNil(draft.heightInches)
    }

    func test_metricHeightAcceptsCentimetresMetresAndCommaDecimal() {
        var draft = QuickProfileDraft()
        draft.usesMetric = true
        draft.heightMinor = "anything"
        draft.heightMajor = "165"
        XCTAssertEqual(draft.heightInches ?? 0, 64.961, accuracy: 0.001, "Metric ignores the inches field")
        draft.heightMajor = "1.65"
        XCTAssertEqual(draft.heightInches ?? 0, 64.961, accuracy: 0.001, "Metres are read as metres")
        draft.heightMajor = "1,65"
        XCTAssertEqual(draft.heightInches ?? 0, 64.961, accuracy: 0.001, "A comma decimal mark works")
        draft.weight = "60,5"
        XCTAssertEqual(draft.weightLbs ?? 0, 133.380, accuracy: 0.001)
    }

    func test_bodyIssueNamesTheFieldAndUnits() {
        var draft = QuickProfileDraft()
        draft.usesMetric = true
        XCTAssertEqual(draft.bodyIssue, .invalidHeight(metric: true))
        draft.heightMajor = "165"
        XCTAssertEqual(draft.bodyIssue, .invalidWeight(metric: true))
        draft.weight = "60"
        XCTAssertNil(draft.bodyIssue)
        XCTAssertNoThrow(try draft.validateBody())

        draft = QuickProfileDraft()
        draft.heightMajor = "5"
        XCTAssertEqual(draft.bodyIssue, .invalidWeight(metric: false))
        draft.heightMajor = "170"
        draft.weight = "150"
        XCTAssertEqual(draft.bodyIssue, .invalidHeight(metric: false), "Centimetres typed into feet are caught")
        let message = QuickProfileError.invalidHeight(metric: false).errorDescription ?? ""
        XCTAssertTrue(message.contains("Leave inches empty"), "The hint explains empty inches")
    }

    func test_quickSetupSavesOptionalSexBirthDateUnitsAndHydrationMode() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = ProfileService.currentOrCreate(modelContext: context)
        var draft = quickDraft()
        draft.changeUnits(toMetric: true)
        draft.sex = "female"
        let dob = Date(timeIntervalSince1970: 631_152_000)
        draft.dateOfBirth = dob
        try ProfileService.completeQuickSetup(draft, profile: profile, modelContext: context,
                                              defaults: UserDefaults(suiteName: "QuickProfileTests.\(UUID().uuidString)")!)
        XCTAssertEqual(profile.sex, "female")
        XCTAssertEqual(profile.dob, dob)
        XCTAssertTrue(profile.usesMetric)
        XCTAssertEqual(profile.metadata(HydrationGoal.modeKey, as: String.self), HydrationGoal.bodyWeightMode)
        XCTAssertNotNil(HydrationGoal.dailyOz(for: profile))
    }

    func test_quickSetupKeepsUnsetBirthDateAndPreferNotToSay() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = ProfileService.currentOrCreate(modelContext: context)
        let unsetDOB = profile.dob
        try ProfileService.completeQuickSetup(quickDraft(), profile: profile, modelContext: context,
                                              defaults: UserDefaults(suiteName: "QuickProfileTests.\(UUID().uuidString)")!)
        XCTAssertEqual(profile.sex, QuickProfileDraft.unspecifiedSex)
        XCTAssertEqual(profile.dob, unsetDOB)
        XCTAssertFalse(profile.usesMetric)
    }

    func test_quickSetupRejectsUnknownSex() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = ProfileService.currentOrCreate(modelContext: context)
        var draft = quickDraft()
        draft.sex = "other-value"
        XCTAssertThrowsError(try ProfileService.completeQuickSetup(draft, profile: profile, modelContext: context))
        XCTAssertFalse(profile.onboardingCompleted)
    }

    // MARK: - Run setup again

    /// A profile that is already set up, holding values setup does not
    /// offer: a goal typed in Settings, a 45-minute session, no companion,
    /// and the water goal of a profile from before quick setup (no mode).
    private func configuredProfile(in context: ModelContext) throws -> UserProfile {
        let profile = ProfileService.currentOrCreate(modelContext: context)
        profile.name = "Alex"
        profile.heightInches = 64
        profile.weightLbs = 180.456
        profile.sex = "female"
        profile.primaryGoal = "Run a 10k"
        profile.equipmentAccess = "gym"
        profile.mascotVariant = "ninja_female"
        profile.mascotEnabled = false
        profile.timezone = "Asia/Tokyo"
        profile.weeklyTrainingTargetSessions = 5
        profile.setMetadata(WeeklyWorkoutGoal.key, value: 5)
        profile.setMetadata(WorkoutPlanningContext.timeBudgetKey, value: 45)
        profile.onboardingCompleted = true
        try context.save()
        return profile
    }

    private func scratchDefaults() -> UserDefaults {
        UserDefaults(suiteName: "SetupAgainTests.\(UUID().uuidString)")!
    }

    func test_setupAgain_prefillsTheProfilesCurrentAnswers() throws {
        let container = try InMemoryContainer.make()
        let profile = try configuredProfile(in: container.mainContext)
        let draft = QuickProfileDraft(profile: profile, defaults: scratchDefaults())
        XCTAssertEqual(draft.name, "Alex")
        XCTAssertFalse(draft.usesMetric)
        XCTAssertNil(draft.bodyIssue)
        XCTAssertEqual(draft.heightInches ?? 0, 64, accuracy: 0.01)
        XCTAssertEqual(draft.weightLbs ?? 0, 180.456, accuracy: 0.01)
        XCTAssertEqual(draft.sex, "female")
        XCTAssertNil(draft.dateOfBirth, "An unset date of birth stays unset")
        XCTAssertEqual(draft.goal, "Run a 10k")
        XCTAssertEqual(draft.weeklyWorkouts, 5)
        XCTAssertEqual(draft.dailyMinutes, 45)
        XCTAssertEqual(draft.equipment, "gym")
        XCTAssertEqual(draft.mascotVariant, "ninja_female")
        XCTAssertEqual(QuickProfileDraft.minuteChoices(keeping: 45), [5, 10, 20, 45])
        XCTAssertEqual(QuickProfileDraft.minuteChoices(keeping: 10), [5, 10, 20])
    }

    func test_setupAgain_metricProfilePrefillsCentimetresAndKilograms() throws {
        let container = try InMemoryContainer.make()
        let profile = try configuredProfile(in: container.mainContext)
        profile.usesMetric = true
        profile.heightInches = 165 / 2.54
        profile.weightLbs = 65 * 2.2046226218
        let draft = QuickProfileDraft(profile: profile, defaults: scratchDefaults())
        XCTAssertTrue(draft.usesMetric)
        XCTAssertEqual(draft.heightMinor, "", "Metric has no inches field")
        XCTAssertEqual(QuickProfileDraft.number(draft.heightMajor) ?? 0, 165, accuracy: 0.01)
        XCTAssertEqual(QuickProfileDraft.number(draft.weight) ?? 0, 65, accuracy: 0.01)
        XCTAssertNil(draft.bodyIssue)
    }

    /// Going through every step and saving without touching anything leaves
    /// the profile exactly as it was, including the weight's stored decimals.
    func test_setupAgain_savingUntouchedAnswersChangesNothing() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = try configuredProfile(in: context)
        let dob = Date(timeIntervalSince1970: 631_152_000)
        profile.dob = dob
        let defaults = scratchDefaults()
        let baseline = QuickProfileDraft(profile: profile, defaults: defaults)
        try ProfileService.updateFromSetup(baseline, baseline: baseline, profile: profile, modelContext: context,
                                           defaults: defaults)
        XCTAssertEqual(profile.name, "Alex")
        XCTAssertEqual(profile.heightInches, 64)
        XCTAssertEqual(profile.weightLbs, 180.456)
        XCTAssertEqual(profile.dob, dob)
        XCTAssertEqual(profile.primaryGoal, "Run a 10k")
        XCTAssertEqual(profile.weeklyTrainingTargetSessions, 5)
        XCTAssertEqual(profile.metadata(WorkoutPlanningContext.timeBudgetKey, as: Int.self), 45)
        XCTAssertFalse(profile.mascotEnabled, "A second run does not turn the companion back on")
        XCTAssertEqual(profile.timezone, "Asia/Tokyo")
        XCTAssertNil(profile.metadata(HydrationGoal.modeKey, as: String.self),
                     "A second run does not switch how the water goal is worked out")
        XCTAssertTrue(profile.onboardingCompleted)
        XCTAssertNil(defaults.object(forKey: WorkoutPlanningContext.timeBudgetKey))
        XCTAssertNil(defaults.object(forKey: WeeklyWorkoutGoal.key))
    }

    func test_setupAgain_savesOnlyTheChangedAnswers() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = try configuredProfile(in: context)
        let defaults = scratchDefaults()
        let baseline = QuickProfileDraft(profile: profile, defaults: defaults)
        var draft = baseline
        draft.name = "  Sam  "
        draft.weight = "150"
        draft.goal = "Get stronger"
        draft.weeklyWorkouts = 3
        draft.dailyMinutes = 20
        try ProfileService.updateFromSetup(draft, baseline: baseline, profile: profile, modelContext: context,
                                           defaults: defaults)
        let saved = try XCTUnwrap(ModelContext(container).fetch(FetchDescriptor<UserProfile>()).first)
        XCTAssertEqual(saved.name, "Sam")
        XCTAssertEqual(saved.weightLbs, 150)
        XCTAssertEqual(saved.primaryGoal, "Get stronger")
        XCTAssertEqual(saved.weeklyTrainingTargetSessions, 3)
        XCTAssertEqual(WeeklyWorkoutGoal.current(profile: saved), 3)
        XCTAssertEqual(saved.metadata(WorkoutPlanningContext.timeBudgetKey, as: Int.self), 20)
        XCTAssertEqual(defaults.integer(forKey: WorkoutPlanningContext.timeBudgetKey), 20)
        XCTAssertEqual(defaults.integer(forKey: WeeklyWorkoutGoal.key), 3)
        // What was not changed.
        XCTAssertEqual(saved.heightInches, 64)
        XCTAssertEqual(saved.sex, "female")
        XCTAssertEqual(saved.equipmentAccess, "gym")
        XCTAssertEqual(saved.mascotVariant, "ninja_female")
        XCTAssertFalse(saved.mascotEnabled)
        XCTAssertEqual(saved.timezone, "Asia/Tokyo")
        XCTAssertNil(saved.metadata(HydrationGoal.modeKey, as: String.self))
    }

    /// Switching units converts the fields for display; the stored height
    /// and weight keep their exact values.
    func test_setupAgain_unitSwitchAloneKeepsTheStoredBody() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = try configuredProfile(in: context)
        let defaults = scratchDefaults()
        let baseline = QuickProfileDraft(profile: profile, defaults: defaults)
        var draft = baseline
        draft.changeUnits(toMetric: true)
        try ProfileService.updateFromSetup(draft, baseline: baseline, profile: profile, modelContext: context,
                                           defaults: defaults)
        XCTAssertTrue(profile.usesMetric)
        XCTAssertEqual(profile.heightInches, 64)
        XCTAssertEqual(profile.weightLbs, 180.456)
    }

    func test_setupAgain_turningBirthDateOffRemovesIt() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = try configuredProfile(in: context)
        profile.dob = Date(timeIntervalSince1970: 631_152_000)
        let defaults = scratchDefaults()
        let baseline = QuickProfileDraft(profile: profile, defaults: defaults)
        XCTAssertNotNil(baseline.dateOfBirth)
        var draft = baseline
        draft.dateOfBirth = nil
        try ProfileService.updateFromSetup(draft, baseline: baseline, profile: profile, modelContext: context,
                                           defaults: defaults)
        XCTAssertEqual(profile.dob, .distantPast)
    }

    func test_setupAgain_rejectsASessionLengthNobodyOffered() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        let profile = try configuredProfile(in: context)
        let defaults = scratchDefaults()
        let baseline = QuickProfileDraft(profile: profile, defaults: defaults)
        var draft = baseline
        draft.dailyMinutes = 7
        draft.goal = "Move more"
        XCTAssertThrowsError(try ProfileService.updateFromSetup(draft, baseline: baseline, profile: profile,
                                                                modelContext: context, defaults: defaults))
        XCTAssertEqual(profile.primaryGoal, "Run a 10k", "A refused save writes nothing")
        XCTAssertEqual(profile.metadata(WorkoutPlanningContext.timeBudgetKey, as: Int.self), 45)
    }

    // MARK: - Weekly workout goal

    func test_weeklyGoalSetWritesEveryStoreAndClamps() throws {
        let container = try InMemoryContainer.make()
        let profile = ProfileService.currentOrCreate(modelContext: container.mainContext)
        let suite = "WeeklyGoalTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(WeeklyWorkoutGoal.set(5, on: profile, defaults: defaults), 5)
        XCTAssertEqual(profile.weeklyTrainingTargetSessions, 5)
        XCTAssertEqual(profile.metadata(WeeklyWorkoutGoal.key, as: Int.self), 5)
        XCTAssertEqual(defaults.integer(forKey: WeeklyWorkoutGoal.key), 5)
        XCTAssertEqual(WeeklyWorkoutGoal.current(profile: profile), 5)

        XCTAssertEqual(WeeklyWorkoutGoal.set(0, on: profile, defaults: defaults), 1)
        XCTAssertEqual(profile.weeklyTrainingTargetSessions, 1)
        XCTAssertEqual(WeeklyWorkoutGoal.set(12, on: profile, defaults: defaults), 7)
        XCTAssertEqual(profile.metadata(WeeklyWorkoutGoal.key, as: Int.self), 7)
        XCTAssertEqual(defaults.integer(forKey: WeeklyWorkoutGoal.key), 7)
    }

    func test_weeklyGoalCurrentPrefersMetadataThenProfileField() throws {
        let container = try InMemoryContainer.make()
        let profile = ProfileService.currentOrCreate(modelContext: container.mainContext)
        profile.weeklyTrainingTargetSessions = 4
        XCTAssertEqual(WeeklyWorkoutGoal.current(profile: profile), 4, "Without the key the profile field counts")
        profile.setMetadata(WeeklyWorkoutGoal.key, value: 2)
        XCTAssertEqual(WeeklyWorkoutGoal.current(profile: profile), 2, "Today's key wins")
        profile.setMetadata(WeeklyWorkoutGoal.key, value: Int?.none)
        profile.weeklyTrainingTargetSessions = 14
        XCTAssertEqual(WeeklyWorkoutGoal.current(profile: profile), 7, "Old values past 7 read as 7")
    }

    func test_weeklyGoalWithoutProfileStillWritesTheLocalDefault() {
        let suite = "WeeklyGoalTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        WeeklyWorkoutGoal.set(3, on: nil, defaults: defaults)
        XCTAssertEqual(defaults.integer(forKey: WeeklyWorkoutGoal.key), 3)
    }
}
