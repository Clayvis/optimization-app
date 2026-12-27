import Foundation
import SwiftData
import os

@MainActor
final class LearningService {
    private let modelContext: ModelContext
    private let timezone: TimeZone
    private let logger = Logger.app

    private let save: @MainActor (ModelContext) throws -> Void

    init(modelContext: ModelContext, timezone: TimeZone = TimeZone.current,
         save: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }) {
        self.save = save
        self.modelContext = modelContext
        self.timezone = timezone
    }

    enum LogError: LocalizedError {
        case invalidMinutes
        case streakAfterSave

        var errorDescription: String? {
            switch self {
            case .invalidMinutes: return String(localized: "Enter a positive number of minutes.")
            case .streakAfterSave: return String(localized: "Minutes saved. The streak could not refresh. No need to log again.")
            }
        }
    }

    /// Adds `minutes` to today's DailyLog (selected practice field) and recomputes the
    /// LearningStreak entity for the module. Returns the updated streak.
    @discardableResult
    func logMinutes(module: LearningModule, minutes: Int, at date: Date = Date()) throws -> LearningStreak {
        guard minutes > 0 else { throw LogError.invalidMinutes }
        let log = upsertDailyLog(for: date)
        let field: ReferenceWritableKeyPath<DailyLog, Int>
        switch module {
        case .japanese: field = \.japaneseMinutes
        case .guitar: field = \.guitarMinutes
        case .music: field = \.musicMinutes
        }
        let before = log[keyPath: field]
        let (updated, overflow) = before.addingReportingOverflow(minutes)
        guard !overflow else { throw LogError.invalidMinutes }
        log[keyPath: field] = updated
        do {
            try save(modelContext)
        } catch {
            // Keep a retry from double-counting. Other edits share this context.
            log[keyPath: field] = before
            throw error
        }
        SyncHooks.minutes(module.rawValue, minutes, at: date)
        CompletionHistoryWriter.record(domain: .learning, at: date, modelContext: modelContext)
        do {
            return try recomputeStreak(module: module, asOf: date)
        } catch {
            logger.error("Learning streak refresh failed after saving minutes: \(error.localizedDescription, privacy: .private)")
            throw LogError.streakAfterSave
        }
    }

    /// Recomputes currentStreak and longestStreak for the module using all DailyLog
    /// rows in the store.
    @discardableResult
    func recomputeStreak(module: LearningModule, asOf: Date = Date()) throws -> LearningStreak {
        let logs = try modelContext.fetch(FetchDescriptor<DailyLog>(predicate: #Predicate<DailyLog> { $0.supersededAt == nil }))
        let history: [DailyMinutes] = logs.map { log in
            let m: Int
            switch module {
            case .japanese: m = log.japaneseMinutes
            case .guitar:   m = log.guitarMinutes
            case .music:    m = log.musicMinutes
            }
            return DailyMinutes(date: log.date, minutes: m)
        }
        let threshold = module.defaultDailyTargetMinutes
        let current = LearningStreakCalculator.currentStreak(history: history, threshold: threshold, asOf: asOf, timezone: timezone)
        let longest = LearningStreakCalculator.longestStreak(history: history, threshold: threshold, timezone: timezone)
        let totalMinutesAllTime = history.reduce(0) { $0 + $1.minutes }

        let streak = upsertStreak(module: module)
        streak.currentStreak = current
        streak.longestStreak = max(streak.longestStreak, longest)
        streak.totalMinutesAllTime = totalMinutesAllTime
        streak.lastCompletedDate = mostRecentQualifyingDay(history: history, threshold: threshold)
        try save(modelContext)
        logger.info("\(module.rawValue, privacy: .public) streak current=\(current, privacy: .public) longest=\(streak.longestStreak, privacy: .public)")
        return streak
    }

    // MARK: - Helpers

    private func upsertDailyLog(for date: Date) -> DailyLog {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        return DailyLogStore(modelContext: modelContext, calendar: cal).upsert(for: date)
    }

    private func upsertStreak(module: LearningModule) -> LearningStreak {
        let key = module.rawValue
        let descriptor = FetchDescriptor<LearningStreak>(
            predicate: #Predicate<LearningStreak> { $0.module == key }
        )
        if let existing = modelContext.fetchFirstOrNil(descriptor) {
            return existing
        }
        let new = LearningStreak(module: module.rawValue)
        modelContext.insert(new)
        return new
    }

    private func mostRecentQualifyingDay(history: [DailyMinutes], threshold: Int) -> Date? {
        history.filter { $0.minutes >= threshold }
            .map { $0.date }
            .max()
    }
}
