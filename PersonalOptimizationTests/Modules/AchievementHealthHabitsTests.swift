import XCTest
import SwiftData
@testable import PersonalOptimization

/// The Dec 2026 health and habit expansion: catalog shape, pirate wording,
/// run helpers and unlocks from stored data.
@MainActor
final class AchievementHealthHabitsTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var service: AchievementService!
    private var calendar: Calendar!
    private var logs: DailyLogStore!

    override func setUp() async throws {
        try await super.setUp()
        container = try InMemoryContainer.make()
        context = container.mainContext
        service = AchievementService(modelContext: context)
        calendar = UserCalendar.current(modelContext: context)
        logs = DailyLogStore(modelContext: context, calendar: calendar)
    }

    override func tearDown() async throws {
        logs = nil
        calendar = nil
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

    private func evaluate() throws -> (totals: [AchievementMetric: Int], ids: Set<String>) {
        let result = try service.evaluateProgress(asOf: Date())
        let rows = try context.fetch(FetchDescriptor<Achievement>())
        return (result.progress.totals, Set(rows.map(\.identifier)))
    }

    private func setStreak(_ domain: StreakDomain, current: Int, longest: Int) {
        let counter = StreakCounter(domain: domain)
        counter.currentStreak = current
        counter.longestStreak = longest
        context.insert(counter)
    }

    // MARK: - Catalog

    func test_catalog_addsFiftyOneNewAchievements() {
        let added = AchievementRegistry.healthAndHabits
        XCTAssertEqual(added.count, 51)
        XCTAssertTrue(added.allSatisfy { $0.target > 0 })
        let all = AchievementRegistry.allAchievements
        XCTAssertEqual(Set(all.map(\.name)).count, all.count, "Two achievements share a name")
    }

    func test_catalog_waterWarriorIsFiveWaterDaysInARow() throws {
        let def = try XCTUnwrap(AchievementRegistry.definition(forID: "water_streak_5"))
        XCTAssertEqual(def.name, "Water Warrior")
        XCTAssertEqual(def.metric, .waterRun)
        XCTAssertEqual(def.target, 5)
    }

    func test_catalog_everyNewCategoryHasAchievements() {
        for category in [AchievementCategory.recovery, .body] {
            XCTAssertFalse(AchievementRegistry.allAchievements.filter { $0.category == category }.isEmpty)
        }
    }

    // MARK: - Wording

    func test_pirateCopy_coversTheFirstCatalogAndTheExpansion() {
        let ids = Set((AchievementRegistry.originalAchievements + AchievementRegistry.healthAndHabits).map(\.id))
        XCTAssertEqual(Set(AchievementPirateCopy.lines.keys), ids)
        let names = AchievementPirateCopy.lines.values.map(\.name)
        XCTAssertEqual(Set(names).count, names.count, "Two achievements share a pirate name")
        for def in AchievementRegistry.allAchievements {
            guard let line = AchievementPirateCopy.line(for: def.id) else { continue }
            XCTAssertNotEqual(line.name, def.name, "\(def.id) has no pirate name of its own")
            XCTAssertFalse(line.name.contains("\u{2014}") || line.description.contains("\u{2014}"))
        }
    }

    func test_skinOff_showsTheStandardWording() {
        XCTAssertFalse(GrandLineSkin.isActive, "Unit tests run with the standard look")
        for def in AchievementRegistry.allAchievements {
            XCTAssertEqual(def.title, def.name)
            XCTAssertEqual(def.detail, def.description)
        }
        let standard: [AchievementCategory: String] = [
            .firsts: "Firsts", .cumulative: "Cumulative", .combo: "Combos", .mastery: "Mastery",
            .consistency: "Consistency", .activity: "Active days", .practice: "Learning"
        ]
        for (category, text) in standard {
            XCTAssertEqual(category.displayName, text)
            XCTAssertEqual(category.title(pirate: false), text)
        }
        XCTAssertEqual(AchievementCategory.activity.title(pirate: true), "Voyage", "The Voyage name stays")
        XCTAssertEqual(AchievementCategory.recovery.title(pirate: true), "Below Deck")
    }

    func test_counterText_forNewMetrics() {
        XCTAssertEqual(AchievementMetric.restedRun.counter(2, target: 7), "2 / 7 nights")
        XCTAssertEqual(AchievementMetric.waterRun.counter(9, target: 5), "5 / 5 days")
        XCTAssertEqual(AchievementMetric.mindful.counter(40, target: 100), "40 / 100 min")
        XCTAssertEqual(AchievementMetric.steps.counter(1_234, target: 1_000_000),
                       "\(1_234.formatted()) / \(1_000_000.formatted()) steps")
    }

    // MARK: - Helpers

    func test_longestRun_countsConsecutiveDaysOnly() {
        let days = Set([10, 9, 8, 5, 4, 1].map { calendar.startOfDay(for: day($0)) })
        XCTAssertEqual(AchievementProgress.longestRun(days, calendar: calendar), 3)
        XCTAssertEqual(AchievementProgress.longestRun([], calendar: calendar), 0)
    }

    func test_comebackCount_needsSevenDaysAway() {
        XCTAssertEqual(AchievementProgress.comebackCount([day(20), day(12)], minimumGapDays: 7, calendar: calendar), 1)
        XCTAssertEqual(AchievementProgress.comebackCount([day(20), day(13)], minimumGapDays: 7, calendar: calendar), 0)
        XCTAssertEqual(AchievementProgress.comebackCount([day(5)], minimumGapDays: 7, calendar: calendar), 0)
    }

    // MARK: - Unlocks from stored data

    func test_emptyStore_unlocksNothing() throws {
        XCTAssertTrue(try evaluate().ids.isEmpty)
    }

    func test_fiveWaterDaysInARow_unlockWaterWarriorButNotFourteen() throws {
        for daysAgo in 1...5 { logs.upsert(for: day(daysAgo)).waterOz = 200 }
        logs.upsert(for: day(7)).waterOz = 200   // a gap on day 6 starts a new run
        try context.save()
        let result = try evaluate()
        XCTAssertEqual(result.totals[.waterRun], 5)
        XCTAssertTrue(result.ids.contains("water_streak_3"))
        XCTAssertTrue(result.ids.contains("water_streak_5"))
        XCTAssertFalse(result.ids.contains("water_streak_14"))
    }

    func test_fourWaterDays_doNotUnlockWaterWarrior() throws {
        for daysAgo in 1...4 { logs.upsert(for: day(daysAgo)).waterOz = 200 }
        try context.save()
        XCTAssertFalse(try evaluate().ids.contains("water_streak_5"))
    }

    func test_streakCounters_bestForSingleStreaks_currentForCombos() throws {
        for domain in [StreakDomain.workout, .fasting, .hydration, .learning] {
            setStreak(domain, current: 2, longest: 40)
        }
        try context.save()
        var result = try evaluate()
        XCTAssertTrue(result.ids.contains("workout_streak_30"))
        XCTAssertTrue(result.ids.contains("fasting_streak_30"))
        XCTAssertFalse(result.ids.contains("four_streaks_7"), "Old bests do not make a combo")

        for counter in try context.fetch(FetchDescriptor<StreakCounter>()) { counter.currentStreak = 8 }
        try context.save()
        result = try evaluate()
        XCTAssertTrue(result.ids.contains("four_streaks_7"))
        XCTAssertFalse(result.ids.contains("water_workout_30"))
    }

    func test_morningDrinksAndActiveRun() throws {
        for daysAgo in 1...7 {
            let morning = calendar.date(byAdding: .hour, value: -4, to: day(daysAgo)) ?? day(daysAgo)
            context.insert(HydrationEntry(date: morning, amountOz: 16))
            logs.upsert(for: day(daysAgo)).waterOz = 16
        }
        try context.save()
        let result = try evaluate()
        XCTAssertEqual(result.totals[.morningWater], 7, "Drinks at 8 AM count as morning")
        XCTAssertEqual(result.totals[.activeRun], 7)
        XCTAssertTrue(result.ids.contains("morning_water_7"))
        XCTAssertFalse(result.ids.contains("active_run_14"))
    }

    func test_sleepAndSteps_fromDailyLogs() throws {
        for daysAgo in 1...7 {
            let log = logs.upsert(for: day(daysAgo))
            log.sleepHours = daysAgo == 4 ? 6.5 : 7.5
            log.stepCount = 11_000
        }
        try context.save()
        let result = try evaluate()
        XCTAssertEqual(result.totals[.restedRun], 3, "A 6.5-hour night breaks the run")
        XCTAssertEqual(result.totals[.steps], 77_000)
        XCTAssertTrue(result.ids.isSuperset(of: ["sleep_first", "sleep_7h_3", "steps_10k_first", "steps_10k_7"]))
        XCTAssertFalse(result.ids.contains("sleep_7h_7"))
        XCTAssertEqual(result.totals[.activeRun], 0, "Health syncs alone are not logging")
    }

    func test_fastLength_andSupersededLogsIgnored() throws {
        let log = logs.upsert(for: day(1))
        log.fastEnd = day(1)
        log.fastStart = day(1).addingTimeInterval(-17 * 3600)
        let tombstone = logs.upsert(for: day(3))
        tombstone.fastEnd = day(3)
        tombstone.fastStart = day(3).addingTimeInterval(-20 * 3600)
        tombstone.supersededAt = Date()
        try context.save()
        let result = try evaluate()
        XCTAssertEqual(result.totals[.longFasts], 1)
        XCTAssertEqual(result.totals[.extraLongFasts], 0, "A superseded duplicate never counts")
        XCTAssertTrue(result.ids.contains("fast_16h"))
    }

    func test_workouts_comebackIgnoresFreezes() throws {
        let sessions: [(Int, WorkoutEventSource)] = [(30, .lift), (20, .swim), (2, .basketball)]
        for (daysAgo, source) in sessions {
            context.insert(WorkoutEvent(date: calendar.startOfDay(for: day(daysAgo)), completed: true, source: source))
        }
        context.insert(WorkoutEvent(date: calendar.startOfDay(for: day(10)), completed: true, source: .freeze))
        try context.save()
        let result = try evaluate()
        XCTAssertEqual(result.totals[.comebacks], 2, "Day 30 to 20 and day 20 to 2, the freeze ignored")
        XCTAssertTrue(result.ids.contains("comeback"))
        XCTAssertFalse(result.ids.contains("comeback_3"))
    }

    func test_evaluate_isIdempotentForNewAchievements() throws {
        setStreak(.workout, current: 4, longest: 4)
        try context.save()
        XCTAssertFalse(try service.evaluate(asOf: Date()).isEmpty)
        XCTAssertTrue(try service.evaluate(asOf: Date()).isEmpty)
    }
}
