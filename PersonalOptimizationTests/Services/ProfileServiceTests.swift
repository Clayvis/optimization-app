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
