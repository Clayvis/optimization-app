import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class AchievementServiceTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var service: AchievementService!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
        service = AchievementService(modelContext: context)
    }

    override func tearDown() async throws {
        service = nil
        context = nil
        container = nil
        try await super.tearDown()
    }

    // MARK: - Registry sanity

    func test_registry_hasAtLeastTwentyAchievements() {
        XCTAssertGreaterThanOrEqual(AchievementRegistry.allAchievements.count, 20)
    }

    func test_registry_idsAreUnique() {
        let ids = AchievementRegistry.allAchievements.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "Achievement identifiers must be unique")
    }

    func test_registry_groupsCoverAllCategories() {
        let groups = AchievementRegistry.groupedByCategory
        XCTAssertEqual(groups.count, AchievementCategory.allCases.count)
    }

    // MARK: - Evaluation

    func test_displayRefreshMatchesLocalProgressAndSeesLaterSaves() async throws {
        let now = Date()
        context.insert(LiftSession(date: now, template: "Lift A"))
        try context.save()
        let first = try await service.refreshForDisplay(asOf: now)
        let expected = try service.evaluateProgress(asOf: now).progress
        XCTAssertEqual(first.totals, expected.totals)
        XCTAssertEqual(first.daysThisWeek, expected.daysThisWeek)
        XCTAssertEqual(first.week, expected.week)
        XCTAssertEqual(first.voyage, expected.voyage)
        context.insert(LiftSession(date: now, template: "Lift B"))
        try context.save()
        let updated = try await service.refreshForDisplay(asOf: now)
        XCTAssertEqual(updated.totals[.lifts], 2)
    }

    func test_displayRefreshKeepsPendingEditsVisible() async throws {
        context.insert(LiftSession(date: Date(), template: "Lift A"))
        XCTAssertTrue(context.hasChanges)
        let progress = try await service.refreshForDisplay()
        XCTAssertEqual(progress.totals[.lifts], 1)
    }

    func test_overlappingRefreshesAwardEachWinOnce() async throws {
        context.insert(LiftSession(date: Date(), template: "Lift A"))
        try context.save()
        let checker = try XCTUnwrap(service)
        async let today = checker.refreshForDisplay()
        async let board = checker.refreshForDisplay()
        _ = try await (today, board)
        let rows = try context.fetch(FetchDescriptor<Achievement>())
        XCTAssertEqual(rows.filter { $0.identifier == "first_lift" }.count, 1)
        XCTAssertEqual(rows.count, Set(rows.map(\.identifier)).count)
    }

    func test_evaluate_emptyState_unlocksNothing() throws {
        let unlocked = try service.evaluate()
        XCTAssertTrue(unlocked.isEmpty)
    }

    func test_evaluate_singleLift_unlocksFirstLift() throws {
        let lift = LiftSession(date: Date(), template: "Lift A")
        context.insert(lift)
        try context.save()

        let unlocked = try service.evaluate()
        XCTAssertTrue(unlocked.contains { $0.identifier == "first_lift" })
    }

    func test_evaluate_isIdempotent() throws {
        let lift = LiftSession(date: Date(), template: "Lift A")
        context.insert(lift)
        try context.save()

        let firstRun = try service.evaluate()
        XCTAssertFalse(firstRun.isEmpty)
        let secondRun = try service.evaluate()
        XCTAssertTrue(secondRun.isEmpty, "Second evaluation must not re-unlock the same achievement")
    }

    func test_evaluate_tonnage25k_unlocksOnEnoughVolume() throws {
        for _ in 0..<3 {
            let lift = LiftSession(date: Date(), template: "Lift A")
            lift.totalVolumeLbs = 10_000
            context.insert(lift)
        }
        try context.save()
        let unlocked = try service.evaluate()
        XCTAssertTrue(unlocked.contains { $0.identifier == "tonnage_25k" })
    }

    func test_evaluate_belowThreshold_doesNotUnlock() throws {
        let lift = LiftSession(date: Date(), template: "Lift A")
        lift.totalVolumeLbs = 5_000
        context.insert(lift)
        try context.save()
        let unlocked = try service.evaluate()
        XCTAssertFalse(unlocked.contains { $0.identifier == "tonnage_25k" })
    }

    func test_unlockImperative_addsRow() throws {
        try service.unlockImperative("diagnostics_clean")
        let rows = try context.fetch(FetchDescriptor<Achievement>())
        XCTAssertTrue(rows.contains { $0.identifier == "diagnostics_clean" })
    }

    func test_unlockImperative_isIdempotent() throws {
        try service.unlockImperative("diagnostics_clean")
        try service.unlockImperative("diagnostics_clean")
        let rows = try context.fetch(FetchDescriptor<Achievement>())
        let dx = rows.filter { $0.identifier == "diagnostics_clean" }
        XCTAssertEqual(dx.count, 1)
    }

    func test_nextPendingCelebration_returnsUnshown() throws {
        let lift = LiftSession(date: Date(), template: "Lift A")
        context.insert(lift)
        try context.save()
        _ = try service.evaluate()

        let pending = service.nextPendingCelebration()
        XCTAssertNotNil(pending)
        service.markCelebrationShown(pending!)
        XCTAssertNil(service.nextPendingCelebration())
    }

    func test_unlockedByID_mapsAllUnlocked() throws {
        try service.unlockImperative("diagnostics_clean")
        let map = service.unlockedByID()
        XCTAssertNotNil(map["diagnostics_clean"])
    }

    // MARK: - Duplicate rows

    func test_unlockedByID_toleratesDuplicateRowsAndKeepsEarliest() throws {
        let early = Date(timeIntervalSince1970: 1_000_000)
        let late = Date(timeIntervalSince1970: 2_000_000)
        context.insert(Achievement(identifier: "diagnostics_clean", unlockedAt: late))
        context.insert(Achievement(identifier: "diagnostics_clean", unlockedAt: early))
        try context.save()

        let map = service.unlockedByID()
        XCTAssertEqual(map["diagnostics_clean"], early)
    }

    func test_earnedCount_countsDistinctKnownIdentifiers() {
        let rows = [
            Achievement(identifier: "diagnostics_clean"),
            Achievement(identifier: "diagnostics_clean"),
            Achievement(identifier: "not_in_registry")
        ]
        XCTAssertEqual(AchievementRegistry.earnedCount(rows), 1)
        XCTAssertEqual(AchievementRegistry.unlockDates(rows).count, 2)
    }

    // MARK: - Longer goals

    func test_progressionCatalogCoversTheFullVoyageAndKeepsDistinctTargets() {
        let items = AchievementRegistry.allAchievements
        XCTAssertEqual(items.count, 140)
        XCTAssertEqual(Set(items.map { "\($0.metric.rawValue):\($0.target)" }).count, items.count)
        XCTAssertTrue(items.allSatisfy { $0.target > 0 && !$0.description.isEmpty && !$0.title.isEmpty })
        let targets = Set(items.filter { $0.metric == .activeDays }.map(\.target))
        for port in GrandLineProgress.islands.dropFirst() { XCTAssertTrue(targets.contains(port.daysNeeded)) }
        XCTAssertTrue(targets.contains(730))
    }

    func test_weeklyProgressCountsDaysAndResetsMondayAcrossDST() throws {
        var cal = UserCalendar.deviceCalendar()
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let sunday = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 18)))
        let monday = try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: sunday))
        let logs = DailyLogStore(modelContext: context, calendar: cal)
        let log = logs.upsert(for: sunday)
        log.guitarMinutes = 10
        log.musicMinutes = 10
        context.insert(WorkoutEvent(date: sunday, completed: true, source: .swim))
        context.insert(WorkoutEvent(date: sunday, completed: true, source: .lift))
        context.insert(WorkoutEvent(date: monday, completed: true, source: .manualSkip))
        context.insert(WorkoutEvent(date: monday, completed: false, source: .custom))
        logs.upsert(for: monday).courseworkMinutes = 20
        try context.save()
        let checker = AchievementService(modelContext: context, timezone: cal.timeZone)
        let first = try checker.evaluateProgress(asOf: sunday)
        XCTAssertEqual(first.progress.daysThisWeek[.training], 1)
        XCTAssertEqual(first.progress.daysThisWeek[.multiStudy], 1)
        XCTAssertEqual(first.progress.daysThisWeek[.trainStudy], 1)
        XCTAssertEqual(first.progress.totals[.activities], 2)
        XCTAssertEqual(first.progress.totals[.minutes], 20)
        XCTAssertEqual(first.progress.voyage.workoutsCompleted, 2)
        XCTAssertTrue(first.newlyEarned.contains { $0.identifier == "trainStudy_1" })
        let next = try checker.evaluateProgress(asOf: monday)
        XCTAssertEqual(next.progress.week.first, cal.startOfDay(for: monday))
        XCTAssertEqual(next.progress.daysThisWeek[.training], 0)
        XCTAssertEqual(next.progress.daysThisWeek[.study], 1)
        XCTAssertEqual(next.progress.totals[.activeDays], 2)
        XCTAssertEqual(next.progress.totals[.trainStudy], 1)
        XCTAssertEqual(next.progress.totals[.minutes], 40)
        XCTAssertTrue(try checker.evaluate(asOf: monday).isEmpty)
    }

    func test_weeklyAndLifetimeTargetsUsePersonalWaterGoalAndRecordedTraining() throws {
        let cal = UserCalendar.current(modelContext: context)
        let today = cal.startOfDay(for: Date())
        let now = today.addingTimeInterval(12 * 3600)
        let profile = UserProfile(name: "Goal test")
        profile.setMetadata(HydrationGoal.customDailyOzKey, value: 80.0)
        profile.setMetadata(WeeklyWorkoutGoal.key, value: 4)
        context.insert(profile)
        let log = DailyLogStore.forUser(modelContext: context).upsert(for: today)
        log.waterOz = 80
        let end = today.addingTimeInterval(3600)
        let record = WorkoutEffortRecord(activity: .other, origin: .phone, startDate: today, endDate: end, createdAt: end)
        record.userEffort = 5
        context.insert(record)
        try context.save()
        let before = try service.evaluateProgress(asOf: now)
        XCTAssertEqual(before.progress.trainingGoal, 4)
        XCTAssertEqual(before.progress.totals[.waterDays], 0)
        XCTAssertFalse(before.newlyEarned.contains { $0.identifier == "waterDays_1" })
        log.waterOz = 101
        try context.save()
        let after = try service.evaluateProgress(asOf: now)
        XCTAssertEqual(after.progress.daysThisWeek[.water], 1)
        XCTAssertTrue(after.newlyEarned.contains { $0.identifier == "waterDays_1" })
        log.waterOz = 0
        try context.save()
        XCTAssertTrue(try service.evaluate(asOf: now).isEmpty)
        XCTAssertEqual(service.unlockedByID()["waterDays_1"], now, "An earned row survives later corrections")
    }

    func test_balancedWeeksAndPortMilestonesBackfillFromSeparateDays() throws {
        let cal = UserCalendar.current(modelContext: context)
        let monday = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 1, day: 5)))
        let logs = DailyLogStore(modelContext: context, calendar: cal)
        for offset in [0, 7, 14, 21] {
            let training = try XCTUnwrap(cal.date(byAdding: .day, value: offset, to: monday))
            context.insert(WorkoutEvent(date: training, completed: true, source: .swim))
            logs.upsert(for: try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: training))).waterOz = 180
            logs.upsert(for: try XCTUnwrap(cal.date(byAdding: .day, value: 2, to: training))).japaneseMinutes = 30
        }
        let end = try XCTUnwrap(cal.date(byAdding: .day, value: 26, to: monday))
        let replaced = logs.upsert(for: end)
        replaced.courseworkMinutes = 999
        replaced.supersededAt = end
        try context.save()
        let result = try service.evaluateProgress(asOf: end)
        let ids = Set(result.newlyEarned.map(\.identifier))
        XCTAssertEqual(result.progress.totals[.activeDays], 12)
        XCTAssertEqual(result.progress.totals[.minutes], 120)
        XCTAssertTrue(ids.isSuperset(of: ["activeDays_3", "activeDays_7", "activeDays_10", "balancedWeeks_4", "japanese_60"]))
        XCTAssertFalse(ids.contains("trainStudy_1"))
        XCTAssertFalse(ids.contains("activeDays_14"))
        XCTAssertTrue(try service.evaluate(asOf: end).isEmpty)
        let inputs = GrandLineSnapshot.inputs(modelContext: context, calendar: cal, asOf: end)
        XCTAssertEqual(inputs.daysAtSea, 12)
        XCTAssertEqual(inputs.achievementsEarned, ids.count)
    }

    func test_foodAwardsUseDistinctDaysAndIncludeOnlyLoggedFood() throws {
        let date = Date()
        let day = UserCalendar.current(modelContext: context).startOfDay(for: date)
        let food = FoodItem(name: "Oats", calories: 150, protein: 5, carbs: 26, fat: 3)
        context.insert(food)
        for meal in [MealSlot.breakfast, .lunch] {
            context.insert(FoodEntry(date: day, loggedAt: date, meal: meal, food: food, servings: 1))
        }
        try context.save()
        let result = try service.evaluateProgress(asOf: date)
        XCTAssertEqual(result.progress.daysThisWeek[.nutrition], 1)
        XCTAssertEqual(result.progress.totals[.foodDays], 1)
        XCTAssertTrue(result.newlyEarned.contains { $0.identifier == "foodDays_1" })
        XCTAssertEqual(result.progress.voyage.daysAtSea, 0, "Food does not change map rules")
    }

    func test_recommendationsRespectPinAndSkipEarnedAndDuplicateTracks() throws {
        var progress = AchievementProgress()
        progress.totals = [.workouts: 4, .waterDays: 4, .activeDays: 2]
        let earned: Set<String> = ["workouts_3", "waterDays_1"]
        let next = progress.next(earned: earned, pin: "lifts_35")
        XCTAssertEqual(next.first?.id, "lifts_35")
        XCTAssertEqual(Set(next.map(\.metric)).count, next.count)
        XCTAssertTrue(Set(next.map(\.id)).isDisjoint(with: earned))
        XCTAssertTrue(next.contains { $0.id == "waterDays_5" })
        XCTAssertTrue(next.contains { $0.id == "workouts_5" })
    }

    func test_preferencesSurviveRelaunchAndAlwaysKeepOneWeeklyGoal() throws {
        let suite = "AchievementTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let plan = ProgressPreferences(defaults: defaults)
        XCTAssertEqual(plan.selected, [.training, .water, .study])
        XCTAssertEqual(plan.target(.training, trainingDays: 4), 4)
        plan.set(.nutrition, days: 9)
        plan.set(.training, days: 0)
        plan.set(.water, days: 0)
        plan.set(.study, days: 0)
        plan.set(.nutrition, days: 0)
        plan.pin("waterDays_5")
        let restored = ProgressPreferences(defaults: defaults)
        XCTAssertEqual(restored.selected, [.nutrition])
        XCTAssertEqual(restored.target(.nutrition, trainingDays: 4), 7)
        XCTAssertEqual(restored.pinnedID, "waterDays_5")
        restored.pin(nil)
        XCTAssertNil(ProgressPreferences(defaults: defaults).pinnedID)
    }

    func test_nextRankMeasuresOnlyTheCurrentInterval() throws {
        let pirate = GrandLineProgress(inputs: GrandLineInputs(daysAtSea: 30))
        let next = try XCTUnwrap(pirate.nextRank)
        XCTAssertEqual(next.title, "Pirate Captain")
        XCTAssertEqual(next.remaining, 20_000_000)
        XCTAssertEqual(next.fraction, 0.5)
        XCTAssertNil(GrandLineProgress(inputs: GrandLineInputs(daysAtSea: 3_000)).nextRank)
    }

    func test_unlockSummaryGroupsBackfillAndIgnoresSeenDuplicates() throws {
        let rows = ["first_lift", "first_lift", "first_swim", "first_swim", "retired"].map {
            Achievement(identifier: $0)
        }
        rows[0].celebrationShown = true
        for row in rows { context.insert(row) }
        try context.save()
        XCTAssertEqual(AchievementRegistry.pendingIDs(rows), ["first_swim"])
        XCTAssertEqual(service.acknowledge(rows), ["first_swim"])
        XCTAssertTrue(service.acknowledge(rows).isEmpty)
        XCTAssertTrue(rows[2].celebrationShown && rows[3].celebrationShown)
        XCTAssertFalse(rows[4].celebrationShown)
        XCTAssertEqual(AchievementRegistry.earnedCount(rows), 2)
    }
}
