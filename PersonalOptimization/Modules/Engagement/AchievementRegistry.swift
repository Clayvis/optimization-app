import Foundation
import SwiftData
import os

/// Requirements drive the unlock and the visible progress bar together.
struct AchievementDefinition: Sendable, Identifiable {
    let id: String
    let name: String
    let description: String
    let category: AchievementCategory
    let glyph: String
    let metric: AchievementMetric
    let target: Int

    var port: VoyageIsland? {
        guard metric == .activeDays, GrandLineSkin.isActive else { return nil }
        return GrandLineProgress.islands.first { $0.daysNeeded == target }
    }

    var title: String { port?.name ?? name }
}

enum AchievementMetric: String, Sendable {
    case lifts, games, swims, custom, waterEntries, fasts, intentions, insights, workouts
    case volume, meters, waterDays, minutes, dualStreak, tripleStreak, mascot, schedule
    case activeIntentions, diagnostics, highRun, perfect, activeDays, studyDays, foodDays
    case japanese, guitar, coursework, music, trainStudy, trainWater, activities, balancedWeeks, multiStudy

    func counter(_ value: Int, target: Int) -> String {
        let suffix: String
        switch self {
        case .volume: suffix = " lb"
        case .meters: suffix = " m"
        case .minutes, .japanese, .guitar, .coursework, .music: suffix = " min"
        case .balancedWeeks: suffix = target == 1 ? " week" : " weeks"
        case .activeDays, .waterDays, .studyDays, .foodDays, .trainStudy, .trainWater, .highRun,
             .perfect, .dualStreak, .tripleStreak, .multiStudy: suffix = target == 1 ? " day" : " days"
        default: suffix = ""
        }
        return "\(min(max(0, value), target).formatted()) / \(target.formatted())\(suffix)"
    }
}

enum AchievementCategory: String, Codable, CaseIterable, Sendable {
    case firsts          // first time logging X
    case cumulative      // total volume / hours / count
    case combo           // combinations of streaks
    case mastery         // breadth of usage
    case consistency     // streak-related (also covered by milestones, but smaller-grain)

    case activity, practice

    var displayName: String {
        switch self {
        case .activity:    return GrandLineSkin.isActive ? "Voyage" : "Active days"
        case .practice:    return "Learning"
        case .firsts:      return "Firsts"
        case .cumulative:  return "Cumulative"
        case .combo:       return "Combos"
        case .mastery:     return "Mastery"
        case .consistency: return "Consistency"
        }
    }
}

enum AchievementRegistry {
    private static let original: [AchievementDefinition] = [
        // MARK: Firsts
        .init(id: "first_lift", name: "First Lift",
              description: "Logged your first lift session.",
              category: .firsts, glyph: "figure.strengthtraining.traditional", metric: .lifts, target: 1),
        .init(id: "first_basketball", name: "First Game",
              description: "Logged your first basketball session.",
              category: .firsts, glyph: "basketball.fill", metric: .games, target: 1),
        .init(id: "first_swim", name: "First Swim",
              description: "Logged your first swim.",
              category: .firsts, glyph: "figure.pool.swim", metric: .swims, target: 1),
        .init(id: "first_custom_activity", name: "On Your Terms",
              description: "Logged your first custom activity.",
              category: .firsts, glyph: "figure.run", metric: .custom, target: 1),
        .init(id: "first_hydration", name: "First Sip",
              description: "Logged your first ounce.",
              category: .firsts, glyph: "drop.fill", metric: .waterEntries, target: 1),
        .init(id: "first_fast_complete", name: "First Fast Closed",
              description: "Closed your first fasting window.",
              category: .firsts, glyph: "timer", metric: .fasts, target: 1),
        .init(id: "first_intention", name: "Plan Maker",
              description: "Created your first implementation intention.",
              category: .firsts, glyph: "arrow.right.circle.fill", metric: .intentions, target: 1),
        .init(id: "first_coach_insight", name: "Counsel",
              description: "Generated your first Coach insight.",
              category: .firsts, glyph: "brain.head.profile", metric: .insights, target: 1),

        // MARK: Cumulative
        .init(id: "ten_workouts", name: "Ten Sessions",
              description: "Logged 10 total workouts.",
              category: .cumulative, glyph: "10.circle.fill", metric: .workouts, target: 10),
        .init(id: "fifty_workouts", name: "Fifty Sessions",
              description: "Logged 50 total workouts.",
              category: .cumulative, glyph: "50.circle.fill", metric: .workouts, target: 50),
        .init(id: "tonnage_25k", name: "Tonnage I",
              description: "Moved 25,000 lb total.",
              category: .cumulative, glyph: "scalemass.fill", metric: .volume, target: 25000),
        .init(id: "tonnage_100k", name: "Tonnage II",
              description: "Moved 100,000 lb total.",
              category: .cumulative, glyph: "scalemass", metric: .volume, target: 100000),
        .init(id: "pool_2000m", name: "Pool Patience",
              description: "2,000 meters of swim distance.",
              category: .cumulative, glyph: "figure.pool.swim", metric: .meters, target: 2000),
        .init(id: "hydration_30days", name: "Hydration Honest",
              description: "Hit your hydration target on 30 days.",
              category: .cumulative, glyph: "drop.degreesign", metric: .waterDays, target: 30),
        .init(id: "fasts_30", name: "Kitchen Discipline I",
              description: "Closed 30 fasting windows.",
              category: .cumulative, glyph: "fork.knife.circle", metric: .fasts, target: 30),
        .init(id: "learning_10h", name: "Ten Hours Learning",
              description: "Logged 10 hours of focused learning.",
              category: .cumulative, glyph: "book.fill", metric: .minutes, target: 600),

        // MARK: Combos
        .init(id: "two_weeks_two_disciplines", name: "Two Weeks, Two Disciplines",
              description: "Workout streak ≥14 and learning streak ≥14 at the same time.",
              category: .combo, glyph: "rectangle.split.2x1.fill", metric: .dualStreak, target: 14),
        .init(id: "three_disciplines_week", name: "Triple Threat",
              description: "Hit workout, hydration, and learning streaks of 7+ at once.",
              category: .combo, glyph: "circle.grid.3x3.fill", metric: .tripleStreak, target: 7),

        // MARK: Mastery
        .init(id: "all_eight_states", name: "All Eight",
              description: "See eight different companion reactions.",
              category: .mastery, glyph: "person.fill.viewfinder", metric: .mascot, target: 8),
        .init(id: "schedule_customized", name: "Yours, Not Mine",
              description: "Edited or added at least 3 custom schedule blocks.",
              category: .mastery, glyph: "calendar.badge.plus", metric: .schedule, target: 3),
        .init(id: "five_intentions", name: "Architect",
              description: "Have 5 active implementation intentions.",
              category: .mastery, glyph: "list.bullet.rectangle.fill", metric: .activeIntentions, target: 5),
        .init(id: "diagnostics_clean", name: "Diagnostician",
              description: "Opened the Diagnostics view (you peek under the hood).",
              category: .mastery, glyph: "stethoscope", metric: .diagnostics, target: 1),

        // MARK: Consistency (smaller grain than MilestoneRegistry)
        .init(id: "three_in_a_row", name: "Three In A Row",
              description: "Reach 75% of scheduled goals on three consecutive days.",
              category: .consistency, glyph: "3.circle.fill", metric: .highRun, target: 3),
        .init(id: "perfect_week", name: "Perfect Week",
              description: "Complete every scheduled goal on seven days.",
              category: .consistency, glyph: "star.fill", metric: .perfect, target: 7)
    ]

    static let allAchievements = original + progression

    private static let knownIDs = Set(allAchievements.map(\.id))

    /// Duplicated rows after a restore must not announce a win twice.
    static func pendingIDs(_ rows: [Achievement]) -> Set<String> {
        let shown = Set(rows.filter(\.celebrationShown).map(\.identifier))
        return Set(rows.map(\.identifier)).intersection(knownIDs).subtracting(shown)
    }

    static func definition(forID id: String) -> AchievementDefinition? {
        allAchievements.first { $0.id == id }
    }

    static var groupedByCategory: [(category: AchievementCategory, items: [AchievementDefinition])] {
        AchievementCategory.allCases.map { cat in
            (cat, allAchievements.filter { $0.category == cat })
        }
    }

    /// Identifier to unlock date for `rows`. Tolerates duplicate rows for one
    /// identifier (an import or a sync can leave two) by keeping the earliest
    /// unlock, where `Dictionary(uniqueKeysWithValues:)` would trap.
    static func unlockDates(_ rows: [Achievement]) -> [String: Date] {
        Dictionary(rows.map { ($0.identifier, $0.unlockedAt) },
                   uniquingKeysWith: { first, second in min(first, second) })
    }

    /// How many registry achievements `rows` has earned: distinct identifiers
    /// that the registry knows, so duplicate rows (or a retired identifier)
    /// never push the count past the total.
    static func earnedCount(_ rows: [Achievement]) -> Int {
        Set(rows.map(\.identifier)).intersection(knownIDs).count
    }
}

@MainActor
final class AchievementService {
    private let modelContext: ModelContext
    private let timezone: TimeZone
    private let logger = Logger(subsystem: BuildConfig.loggingSubsystem, category: "achievements")

    init(modelContext: ModelContext,
         timezone: TimeZone = TimeZone.current) {
        self.modelContext = modelContext
        self.timezone = timezone
    }

    /// Walk the registry and unlock anything the user has earned. Returns the
    /// set of achievements unlocked this call.
    @discardableResult
    func evaluate(asOf date: Date = Date()) throws -> [Achievement] {
        try evaluateProgress(asOf: date).newlyEarned
    }

    /// A single scan supplies the board and the permanent unlock decisions.
    func evaluateProgress(asOf date: Date = Date()) throws -> (progress: AchievementProgress, newlyEarned: [Achievement]) {
        let request = try AchievementProgress.Request(context: modelContext, date: date, timezone: timezone)
        let progress = try AchievementProgress.read(from: modelContext, request: request)
        return (progress, try unlock(progress, at: date))
    }

    /// Keep the historical scan off the scrolling thread. An unsaved edit
    /// is only visible on its original context, so retain that path too.
    func refreshForDisplay(asOf date: Date = Date()) async throws -> AchievementProgress {
        try Task.checkCancellation()
        if modelContext.hasChanges { return try evaluateProgress(asOf: date).progress }
        let request = try AchievementProgress.Request(context: modelContext, date: date, timezone: timezone)
        let progress = try await AchievementProgress.HistoryReader.shared.read(
            container: modelContext.container, request: request
        )
        try Task.checkCancellation()
        _ = try unlock(progress, at: date)
        return progress
    }

    private func unlock(_ progress: AchievementProgress, at date: Date) throws -> [Achievement] {
        // Re-read the ledger after any suspension to prevent duplicate wins
        // if another screen awarded one while this query was running.
        let alreadyUnlocked = try modelContext.fetch(FetchDescriptor<Achievement>())
        let earned = Set(alreadyUnlocked.map(\.identifier))
        var unlocked: [Achievement] = []
        for definition in AchievementRegistry.allAchievements where !earned.contains(definition.id) {
            guard progress.value(for: definition) >= definition.target else { continue }
            let row = Achievement(identifier: definition.id, unlockedAt: date)
            modelContext.insert(row)
            unlocked.append(row)
        }
        if !unlocked.isEmpty {
            try modelContext.save()
            logger.info("Unlocked \(unlocked.count) achievements")
        }
        return unlocked
    }

    /// Most recent unlock that hasn't fired its toast yet.
    func nextPendingCelebration() -> Achievement? {
        let descriptor = FetchDescriptor<Achievement>(
            sortBy: [SortDescriptor(\.unlockedAt, order: .reverse)]
        )
        let all = modelContext.fetchOrEmpty(descriptor)
        return all.first { !$0.celebrationShown }
    }

    func markCelebrationShown(_ achievement: Achievement) {
        achievement.celebrationShown = true
        modelContext.saveOrLog()
    }

    /// One summary when Earned opens, including backfilled wins.
    @discardableResult
    func acknowledge(_ rows: [Achievement]) -> Set<String> {
        let pending = AchievementRegistry.pendingIDs(rows)
        guard !pending.isEmpty else { return [] }
        for row in rows where pending.contains(row.identifier) { row.celebrationShown = true }
        modelContext.saveOrLog()
        return pending
    }

    /// Returns the unlocked subset for UI rendering (id → unlock date).
    func unlockedByID() -> [String: Date] {
        let rows = modelContext.fetchOrEmpty(FetchDescriptor<Achievement>())
        return AchievementRegistry.unlockDates(rows)
    }

    /// Imperative unlock used by views that don't fit a metric (e.g. opened
    /// the Diagnostics view). Idempotent — won't double-insert.
    func unlockImperative(_ id: String) throws {
        let descriptor = FetchDescriptor<Achievement>(
            predicate: #Predicate<Achievement> { $0.identifier == id }
        )
        let existing = modelContext.fetchOrEmpty(descriptor)
        guard existing.isEmpty else { return }
        let row = Achievement(identifier: id)
        modelContext.insert(row)
        try modelContext.save()
        logger.info("Achievement unlocked imperatively: \(id, privacy: .public)")
    }
}
