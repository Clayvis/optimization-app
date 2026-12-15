import XCTest
import SwiftData
@testable import PersonalOptimization

@MainActor
final class SurpriseInsightServiceTests: XCTestCase {

    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        return c
    }()

    private var containers: [ModelContainer] = []

    private func makeContext() throws -> ModelContext {
        let container = try InMemoryContainer.make()
        containers.append(container)
        return container.mainContext
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "surprise-test-\(UUID().uuidString)")!
    }

    private func firstDay() -> Date {
        cal.date(from: DateComponents(year: 2026, month: 3, day: 1, hour: 8))!
    }

    private func day(_ offset: Int) -> Date {
        cal.date(byAdding: .day, value: offset, to: firstDay())!
    }

    private func service(_ ctx: ModelContext, defaults: UserDefaults) -> SurpriseInsightService {
        SurpriseInsightService(modelContext: ctx, calendar: cal, firstLaunch: firstDay(), hydrationTargets: nil, defaults: defaults)
    }

    private func seedStreak(_ ctx: ModelContext, longest: Int) {
        let c = StreakCounter(domain: .protocolAdherence)
        c.longestStreak = longest
        ctx.insert(c)
    }

    func test_surprise_whenEligibleAndRollLow() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let svc = service(ctx, defaults: freshDefaults())
        let s = svc.surpriseForToday(asOf: day(10), rollOverride: 0.10)
        XCTAssertNotNil(s)
        XCTAssertTrue(s?.body.contains("12 days") ?? false)
    }

    func test_noSurprise_whenRollAboveProbability() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let svc = service(ctx, defaults: freshDefaults())
        XCTAssertNil(svc.surpriseForToday(asOf: day(10), rollOverride: 0.90))
    }

    func test_noSurprise_beforeMinDataDays() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let svc = service(ctx, defaults: freshDefaults())
        XCTAssertNil(svc.surpriseForToday(asOf: day(3), rollOverride: 0.10), "Too early for surprises.")
    }

    func test_noSurprise_whenNothingNotable() throws {
        let ctx = try makeContext()
        // No streak counter, no patterns.
        let svc = service(ctx, defaults: freshDefaults())
        XCTAssertNil(svc.surpriseForToday(asOf: day(10), rollOverride: 0.10))
    }

    func test_cooldown_blocksWithinCooldownDays() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let defaults = freshDefaults()
        let svc = service(ctx, defaults: defaults)
        svc.markShown(asOf: day(9), body: "cached surprise")   // shown yesterday
        XCTAssertNil(svc.surpriseForToday(asOf: day(10), rollOverride: 0.10), "Within cooldown after a recent surprise.")
    }

    func test_cooldown_allowsAfterCooldown() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let defaults = freshDefaults()
        let svc = service(ctx, defaults: defaults)
        svc.markShown(asOf: day(5), body: "cached surprise")   // shown 5 days ago, cooldown is 3
        XCTAssertNotNil(svc.surpriseForToday(asOf: day(10), rollOverride: 0.10))
    }

    func test_idempotentWithinDay_keepsShowingAfterMarked() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let defaults = freshDefaults()
        let svc = service(ctx, defaults: defaults)
        svc.markShown(asOf: day(10), body: "cached surprise")  // already surfaced today
        // Even with a high roll, today's surprise keeps showing the SAME cached
        // body so the card is stable across re-renders.
        let s = svc.surpriseForToday(asOf: day(10), rollOverride: 0.99)
        XCTAssertEqual(s?.body, "cached surprise")
    }

    /// Today decides when the insights stack appears and SurpriseInsightCard
    /// marks the surprise only once it is on screen, so deciding alone must
    /// not start the cooldown or change the day's answer.
    func test_decidingDoesNotMarkShown() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let svc = service(ctx, defaults: freshDefaults())
        let first = svc.surpriseForToday(asOf: day(10), rollOverride: 0.10)
        XCTAssertNotNil(first)
        XCTAssertNil(svc.lastShown(), "Deciding must not mark the surprise shown.")
        XCTAssertEqual(svc.surpriseForToday(asOf: day(10), rollOverride: 0.10), first,
                       "The decision is the same each time Today decides again.")
        XCTAssertNotNil(svc.surpriseForToday(asOf: day(11), rollOverride: 0.10),
                        "A surprise never seen does not hold back the next day.")
    }

    /// The card marks the surprise Today decided: the same text stays all
    /// day, and the cooldown starts from that day.
    func test_markingTheDecidedSurprise_pinsItTodayAndStartsCooldown() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let svc = service(ctx, defaults: freshDefaults())
        let decided = try XCTUnwrap(svc.surpriseForToday(asOf: day(10), rollOverride: 0.10))
        svc.markShown(asOf: day(10), body: decided.body)
        XCTAssertEqual(svc.surpriseForToday(asOf: day(10), rollOverride: 0.99), decided)
        XCTAssertNil(svc.surpriseForToday(asOf: day(11), rollOverride: 0.10), "Cooldown after a seen surprise.")
    }

    func test_dailyRoll_isStableAcrossCalls() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let svc = service(ctx, defaults: freshDefaults())
        // No rollOverride: uses the stable per-day roll. Two calls on the same day
        // must agree (deterministic).
        let a = svc.surpriseForToday(asOf: day(10))
        let b = svc.surpriseForToday(asOf: day(10))
        XCTAssertEqual(a == nil, b == nil, "The per-day decision must be stable across calls.")
    }

    // MARK: - Today's day-scoped decision (TodayView, SurpriseInsightCard)

    /// The verifier's scenario: Today kept day 10's decision across a
    /// collapsed section, and the card came back on screen just after
    /// midnight. It marks day 10, so day 11 stays in cooldown instead of
    /// returning day 10's text as its own surprise.
    func test_cardShownAfterMidnight_marksTheDecidedDay() throws {
        let ctx = try makeContext()
        seedStreak(ctx, longest: 12)
        try ctx.save()
        let svc = service(ctx, defaults: freshDefaults())
        let decidedDay = cal.startOfDay(for: day(10))
        let decided = try XCTUnwrap(svc.surpriseForToday(asOf: day(10), rollOverride: 0.10))

        let justAfterMidnight = cal.date(byAdding: .minute, value: 1, to: cal.startOfDay(for: day(11)))!
        let shownAt = SurpriseInsightCard.shownDate(now: justAfterMidnight, decidedDay: decidedDay, calendar: cal)
        XCTAssertEqual(shownAt, decidedDay)
        svc.markShown(asOf: shownAt, body: decided.body)

        XCTAssertNil(svc.surpriseForToday(asOf: day(11), rollOverride: 0.10), "Day 11 is in cooldown.")
        XCTAssertNil(svc.surpriseForToday(asOf: day(12), rollOverride: 0.10), "Day 12 is in cooldown.")
        XCTAssertNotNil(svc.surpriseForToday(asOf: day(13), rollOverride: 0.10), "The cooldown ends after 3 days.")
    }

    func test_cardShownOnItsDay_marksTheClock() {
        let decidedDay = cal.startOfDay(for: day(10))
        let evening = cal.date(byAdding: .hour, value: 20, to: decidedDay)!
        XCTAssertEqual(SurpriseInsightCard.shownDate(now: evening, decidedDay: decidedDay, calendar: cal), evening)
    }

    /// Today keeps what the insights stack loaded with its day and draws
    /// only the current day's values.
    func test_dayScopedInsights_onlyOnTheirDay() {
        let d10 = cal.startOfDay(for: day(10))
        let d11 = cal.startOfDay(for: day(11))
        var scoped = DayScoped(day: d10, value: TodayInsightsContent(surprise: SurpriseInsight(body: "day 10")))
        XCTAssertEqual(scoped.value(on: d10)?.surprise?.body, "day 10")
        XCTAssertNil(scoped.value(on: d11), "A decision kept overnight is not drawn on the next day.")
        scoped.value.readiness = nil
        XCTAssertEqual(scoped.value(on: d10)?.surprise?.body, "day 10")
    }
}
