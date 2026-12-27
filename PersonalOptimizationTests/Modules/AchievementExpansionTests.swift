import XCTest
import SwiftData
@testable import PersonalOptimization

/// The December 2026 achievement expansion: catalog shape, pirate wording,
/// goal math, the run helpers and end-to-end unlocks from stored data.
@MainActor
final class AchievementExpansionTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var service: AchievementService!
    private let calendar = UserCalendar.deviceCalendar()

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

    /// Noon `daysAgo` days before today, in the user calendar.
    private func day(_ daysAgo: Int) -> Date {
        let today = calendar.startOfDay(for: Date())
        let start = calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
        return calendar.date(byAdding: .hour, value: 12, to: start) ?? start
    }

    private func unlockedIDs() throws -> Set<String> {
        try service.evaluate()
        return Set(try context.fetch(FetchDescriptor<Achievement>()).map(\.identifier))
    }

    private func setStreak(_ domain: StreakDomain, current: Int, longest: Int) {
        let counter = StreakCounter(domain: domain)
        counter.currentStreak = current
        counter.longestStreak = longest
        context.insert(counter)
    }

    // MARK: - Catalog

    func test_catalog_hasManyMoreAchievements() {
        XCTAssertEqual(AchievementRegistry.coreAchievements.count, 24, "The original catalog stays as it was")
        XCTAssertGreaterThanOrEqual(AchievementRegistry.expandedAchievements.count, 60)
        XCTAssertEqual(AchievementRegistry.allAchievements.count,
                       AchievementRegistry.coreAchievements.count + AchievementRegistry.expandedAchievements.count)
    }

    func test_catalog_idsAndNamesAreUnique() {
        let all = AchievementRegistry.allAchievements
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(Set(all.map(\.name)).count, all.count, "Two achievements share a standard name")
        let pirateNames = all.map { $0.displayName(pirate: true) }
        XCTAssertEqual(Set(pirateNames).count, all.count, "Two achievements share a pirate name")
    }

    func test_catalog_everyExpandedAchievementHasAGoal_coreKeepsTheOldRules() {
        for def in AchievementRegistry.expandedAchievements {
            XCTAssertNotNil(def.goal, "\(def.id) has no goal, so it could never unlock")
        }
        for def in AchievementRegistry.coreAchievements {
            XCTAssertNil(def.goal, "\(def.id) moved off its original rule")
        }
    }

    func test_catalog_everyCategoryHasAchievements() {
        for group in AchievementRegistry.groupedByCategory {
            XCTAssertFalse(group.items.isEmpty, "\(group.category.rawValue) is an empty section")
        }
    }

    func test_catalog_waterWarriorIsFiveDaysOfWater() throws {
        let def = try XCTUnwrap(AchievementRegistry.definition(forID: "water_streak_5"))
        XCTAssertEqual(def.name, "Water Warrior")
        XCTAssertEqual(def.goal, AchievementGoal.reach(.hydrationStreakBest, 5))
    }

    // MARK: - Wording

    func test_pirateCopy_coversEveryAchievementAndNothingElse() {
        let ids = Set(AchievementRegistry.allAchievements.map(\.id))
        XCTAssertEqual(Set(AchievementPirateCopy.lines.keys), ids)
    }

    func test_skinOff_showsTheStandardWordingExactly() {
        for def in AchievementRegistry.allAchievements {
            XCTAssertEqual(def.displayName(pirate: false), def.name)
            XCTAssertEqual(def.displayDescription(pirate: false), def.description)
        }
        for category in AchievementCategory.allCases {
            XCTAssertEqual(category.title(pirate: false), category.displayName)
        }
        XCTAssertFalse(GrandLineSkin.isActive, "Unit tests run with the standard look")
        let firstLift = AchievementRegistry.definition(forID: "first_lift")
        XCTAssertEqual(firstLift?.displayName(), "First Lift")
    }

    func test_skinOn_showsPirateWording() throws {
        let def = try XCTUnwrap(AchievementRegistry.definition(forID: "water_streak_5"))
        XCTAssertEqual(def.displayName(pirate: true), "Fish-Man Island Warrior")
        XCTAssertNotEqual(def.displayDescription(pirate: true), def.description)
        XCTAssertEqual(AchievementCategory.training.title(pirate: true), "Armament Haki")
        for def in AchievementRegistry.allAchievements {
            XCTAssertNotEqual(def.displayName(pirate: true), def.name, "\(def.id) has no pirate name of its own")
        }
    }

    func test_copy_hasNoEmDashesOrEmptyText() {
        var texts: [String] = []
        for def in AchievementRegistry.allAchievements {
            texts += [def.name, def.description, def.displayName(pirate: true), def.displayDescription(pirate: true)]
        }
        texts += AchievementCategory.allCases.flatMap { [$0.displayName, $0.pirateName] }
        for text in texts {
            XCTAssertFalse(text.contains("\u{2014}"), "Em dash in: \(text)")
            XCTAssertFalse(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    // MARK: - Goal math

    func test_goal_reachAndProgress() {
        let goal = AchievementGoal.reach(.waterLoggedDays, 5)
        var values = AchievementMetricValues()
        values[.waterLoggedDays] = 2
        XCTAssertFalse(goal.isMet(values))
        XCTAssertEqual(goal.progress(values), 0.4, accuracy: 0.0001)
        XCTAssertEqual(goal.progressText(values), "2 of 5 days")
        values[.waterLoggedDays] = 9
        XCTAssertTrue(goal.isMet(values))
        XCTAssertEqual(goal.progress(values), 1)
        XCTAssertEqual(goal.progressText(values), "5 of 5 days", "Progress text caps at the target")
    }

    func test_goal_progressTextGroupsLargeNumbers() {
        var values = AchievementMetricValues()
        values[.waterTotalOz] = 1234.7
        let text = AchievementGoal.reach(.waterTotalOz, 10_000).progressText(values)
        XCTAssertEqual(text, "\(1234.formatted(.number)) of \(10_000.formatted(.number)) oz")
    }

    func test_goal_allNeedsEveryRequirement_progressIsTheWeakest() {
        let goal = AchievementGoal.all([(.workoutStreakCurrent, 10), (.hydrationStreakCurrent, 10)])
        var values = AchievementMetricValues()
        values[.workoutStreakCurrent] = 10
        values[.hydrationStreakCurrent] = 3
        XCTAssertFalse(goal.isMet(values))
        XCTAssertEqual(goal.progress(values), 0.3, accuracy: 0.0001)
        XCTAssertNil(goal.progressText(values))
        values[.hydrationStreakCurrent] = 12
        XCTAssertTrue(goal.isMet(values))
    }

    func test_metricUnits_areNeverEmpty() {
        for metric in AchievementMetric.allCases {
            XCTAssertFalse(metric.unit.isEmpty, "\(metric.rawValue) has no unit")
        }
    }

    // MARK: - Run helpers

    func test_longestRun_countsConsecutiveDaysOnly() {
        let days: Set<Date> = [day(10), day(9), day(8), day(5), day(4), day(1)]
        XCTAssertEqual(AchievementMetricsBuilder.longestRun(of: days, calendar: calendar), 3)
        XCTAssertEqual(AchievementMetricsBuilder.longestRun(of: [], calendar: calendar), 0)
    }

    func test_longestRun_treatsTwoTimesOnOneDayAsOneDay() {
        let morning = calendar.date(byAdding: .hour, value: -4, to: day(2)) ?? day(2)
        let days: Set<Date> = [morning, day(2), day(1)]
        XCTAssertEqual(AchievementMetricsBuilder.longestRun(of: days, calendar: calendar), 2)
    }

    func test_longestWeekRun_needsEnoughPerWeek() throws {
        let anchor = try XCTUnwrap(calendar.dateInterval(of: .weekOfYear, for: day(0))?.start)
        func inWeek(_ weeksAgo: Int, dayOffset: Int) -> Date {
            let week = calendar.date(byAdding: .weekOfYear, value: -weeksAgo, to: anchor) ?? anchor
            return calendar.date(byAdding: .hour, value: 12 + 24 * dayOffset, to: week) ?? week
        }
        var dates: [Date] = []
        for weeksAgo in 1...3 {
            dates += [inWeek(weeksAgo, dayOffset: 0), inWeek(weeksAgo, dayOffset: 2), inWeek(weeksAgo, dayOffset: 4)]
        }
        dates += [inWeek(5, dayOffset: 0), inWeek(5, dayOffset: 1)]   // only 2: does not count
        XCTAssertEqual(AchievementMetricsBuilder.longestWeekRun(eventDates: dates, perWeek: 3, calendar: calendar), 3)
    }

    func test_comebackCount_needsSevenDaysAway() {
        XCTAssertEqual(AchievementMetricsBuilder.comebackCount(days: [day(20), day(12)], minimumGapDays: 7,
                                                               calendar: calendar), 1, "7 days off between")
        XCTAssertEqual(AchievementMetricsBuilder.comebackCount(days: [day(20), day(13)], minimumGapDays: 7,
                                                               calendar: calendar), 0, "Only 6 days off")
        XCTAssertEqual(AchievementMetricsBuilder.comebackCount(days: [day(5)], minimumGapDays: 7,
                                                               calendar: calendar), 0, "A first workout is no comeback")
    }

    // MARK: - Unlocks from stored data

    func test_emptyStore_unlocksNothingNew() throws {
        XCTAssertTrue(try unlockedIDs().isEmpty)
    }

    func test_waterStreakOfFive_unlocksWaterWarriorButNotFourteen() throws {
        setStreak(.hydration, current: 0, longest: 5)
        try context.save()
        let ids = try unlockedIDs()
        XCTAssertTrue(ids.contains("water_streak_3"))
        XCTAssertTrue(ids.contains("water_streak_5"))
        XCTAssertFalse(ids.contains("water_streak_14"))
    }

    func test_waterStreakOfFour_doesNotUnlockWaterWarrior() throws {
        setStreak(.hydration, current: 4, longest: 4)
        try context.save()
        XCTAssertFalse(try unlockedIDs().contains("water_streak_5"))
        XCTAssertEqual(service.currentMetricValues()[.hydrationStreakBest], 4)
    }

    func test_combo_needsCurrentStreaksNotOldBests() throws {
        for domain in [StreakDomain.workout, .fasting, .hydration, .learning] {
            setStreak(domain, current: 2, longest: 40)
        }
        try context.save()
        var ids = try unlockedIDs()
        XCTAssertFalse(ids.contains("four_streaks_7"))
        XCTAssertTrue(ids.contains("workout_streak_30"), "Single-domain streaks count the best run")

        for counter in try context.fetch(FetchDescriptor<StreakCounter>()) { counter.currentStreak = 8 }
        try context.save()
        ids = try unlockedIDs()
        XCTAssertTrue(ids.contains("four_streaks_7"))
    }

    func test_drinksAndFood_unlockLoggingAchievements() throws {
        let food = FoodItem(name: "Rice", calories: 200, protein: 4, carbs: 44, fat: 0.5)
        context.insert(food)
        for daysAgo in 0..<7 {
            let morning = calendar.date(byAdding: .hour, value: -4, to: day(daysAgo)) ?? day(daysAgo)
            context.insert(HydrationEntry(date: morning, amountOz: 16))
            context.insert(FoodEntry(date: calendar.startOfDay(for: day(daysAgo)), loggedAt: day(daysAgo),
                                     meal: .lunch, food: food, servings: 1))
        }
        try context.save()
        let ids = try unlockedIDs()
        XCTAssertTrue(ids.contains("morning_water_7"), "Drinks at 8 AM count as morning")
        XCTAssertTrue(ids.contains("food_first"))
        XCTAssertTrue(ids.contains("food_streak_7"))
        XCTAssertTrue(ids.contains("active_days_7"))
        XCTAssertFalse(ids.contains("active_run_14"))
        XCTAssertFalse(ids.contains("water_logged_30_days"))
    }

    func test_sleepAndSteps_fromDailyLogs() throws {
        for daysAgo in 1...7 {
            let log = DailyLog(date: day(daysAgo), calendar: calendar)
            log.sleepHours = daysAgo == 4 ? 6.5 : 7.5
            log.stepCount = 11_000
            context.insert(log)
        }
        try context.save()
        let ids = try unlockedIDs()
        XCTAssertTrue(ids.contains("sleep_first"))
        XCTAssertTrue(ids.contains("sleep_7h_3"))
        XCTAssertFalse(ids.contains("sleep_7h_7"), "A 6.5-hour night breaks the run")
        XCTAssertTrue(ids.contains("steps_10k_first"))
        XCTAssertTrue(ids.contains("steps_10k_7"))
        XCTAssertFalse(ids.contains("active_days_7"), "Health syncs alone are not using the app")
    }

    func test_fastLength_andSupersededLogsIgnored() throws {
        let log = DailyLog(date: day(1), calendar: calendar)
        let end = day(1)
        log.fastEnd = end
        log.fastStart = end.addingTimeInterval(-17 * 3600)
        context.insert(log)

        let tombstone = DailyLog(date: day(1), calendar: calendar)
        tombstone.supersededAt = Date()
        tombstone.waterOz = 5_000
        context.insert(tombstone)
        try context.save()

        let values = service.currentMetricValues()
        XCTAssertEqual(values[.fasts16h], 1)
        XCTAssertEqual(values[.fasts18h], 0)
        XCTAssertEqual(values[.waterTotalOz], 0, "A superseded duplicate never counts")
        XCTAssertTrue(try unlockedIDs().contains("fast_16h"))
    }

    func test_workouts_comebackCrossTrainerAndWeekends() throws {
        context.insert(LiftSession(date: day(30), template: "Lift A"))
        context.insert(SwimSession(date: day(20)))
        context.insert(BasketballSession(date: day(2), startTime: day(2), endTime: day(2).addingTimeInterval(3600)))
        let sessions: [(Int, WorkoutEventSource)] = [(30, .lift), (20, .swim), (2, .basketball)]
        for (daysAgo, source) in sessions {
            context.insert(WorkoutEvent(date: calendar.startOfDay(for: day(daysAgo)), completed: true, source: source))
        }
        // A freeze is not a real session: it never makes a comeback or a weekend day.
        context.insert(WorkoutEvent(date: calendar.startOfDay(for: day(10)), completed: true, source: .freeze))
        try context.save()

        let values = service.currentMetricValues()
        XCTAssertEqual(values[.workoutTypesUsed], 3)
        XCTAssertEqual(values[.comebacks], 2, "Day 30 to 20 and day 20 to 2, the freeze ignored")
        let ids = try unlockedIDs()
        XCTAssertTrue(ids.contains("cross_trainer"))
        XCTAssertTrue(ids.contains("comeback"))
    }

    func test_evaluate_isIdempotentForExpandedAchievements() throws {
        setStreak(.hydration, current: 6, longest: 6)
        try context.save()
        let first = try service.evaluate()
        XCTAssertFalse(first.isEmpty)
        XCTAssertTrue(try service.evaluate().isEmpty)
    }
}
