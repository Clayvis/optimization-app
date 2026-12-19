import Foundation
import SwiftData
import os

extension WatchChange {
    /// Types the phone snapshot replaces on the Watch.
    var isInSnapshot: Bool {
        switch self {
        case .liftSession, .swimSession, .basketballSession, .customSession: false
        default: true
        }
    }

    /// Types the phone history file replaces on the Watch.
    var isInHistory: Bool {
        switch self {
        case .liftSession, .swimSession, .basketballSession, .customSession, .effortRecord: true
        default: false
        }
    }
}

/// Makes the Watch's store match what the phone sent, then lays the Watch's
/// own unconfirmed changes back on top, so nothing the user just logged on
/// the wrist disappears while it is on its way to the phone.
@MainActor
enum WatchSnapshotApplier {
    enum Result: Equatable {
        case applied
        /// Same epoch and not newer than the last one applied.
        case ignoredStale
        /// Written by a newer build than this Watch app.
        case ignoredNewerProtocol
        /// A history file from another epoch; the next snapshot comes first.
        case ignoredOtherEpoch
    }

    // MARK: - Snapshot

    @discardableResult
    static func apply(_ snapshot: PhoneSnapshot,
                      outbox: WatchOutbox,
                      context: ModelContext,
                      calendar: Calendar) throws -> Result {
        guard snapshot.protocolVersion <= SyncProtocol.version else { return .ignoredNewerProtocol }
        if snapshot.epoch == outbox.state.epoch, snapshot.generation <= outbox.state.appliedGeneration {
            return .ignoredStale
        }
        let reset = outbox.state.epoch != nil && outbox.state.epoch != snapshot.epoch
        try outbox.adopt(epoch: snapshot.epoch)
        if let acked = snapshot.ackedWatchSeq[outbox.installID] {
            try outbox.acknowledge(through: acked)
        }

        do {
            if reset {
                // The phone's data was reset or restored: nothing older than
                // the window survives there either.
                try wipeHistoryTypes(in: context)
            }
            try replace(with: snapshot, wholeStore: reset, context: context, calendar: calendar)
            try context.save()
            try overlay(outbox.pending.filter { $0.change.isInSnapshot }, context: context, calendar: calendar)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        try outbox.markSnapshotApplied(generation: snapshot.generation)
        let generation = snapshot.generation, waiting = outbox.pending.count
        Logger.sync.info("Applied phone snapshot \(generation, privacy: .public) with \(waiting, privacy: .public) Watch changes still on their way")
        return .applied
    }

    // MARK: - History

    @discardableResult
    static func apply(_ history: PhoneHistory,
                      outbox: WatchOutbox,
                      context: ModelContext) throws -> Result {
        guard history.protocolVersion <= SyncProtocol.version else { return .ignoredNewerProtocol }
        guard history.epoch == outbox.state.epoch else { return .ignoredOtherEpoch }
        if let last = outbox.state.historyAppliedAt, history.generatedAt <= last { return .ignoredStale }

        let start = history.windowStart
        let effortEnd = history.effortWindowEnd
        do {
            // Finished sessions only. An unfinished one is a workout still
            // under way on this Watch (the iPhone gets a session only once it
            // is finished), so it stays; the iPhone's own unfinished
            // sessions are not copied here for the same reason.
            try delete(LiftSession.self, where: #Predicate<LiftSession> { $0.date >= start && $0.durationMinutes > 0 }, in: context)
            try delete(SwimSession.self, where: #Predicate<SwimSession> { $0.date >= start && $0.durationMinutes > 0 }, in: context)
            try delete(BasketballSession.self, where: #Predicate<BasketballSession> { $0.startTime >= start && $0.endTime > $0.startTime }, in: context)
            try delete(CustomActivitySession.self, where: #Predicate<CustomActivitySession> { $0.date >= start && $0.durationMinutes > 0 }, in: context)
            try delete(WorkoutEffortRecord.self, where: #Predicate<WorkoutEffortRecord> { $0.startDate >= start && $0.startDate < effortEnd }, in: context)
            history.liftSessions.filter { $0.durationMinutes > 0 }
                .forEach { context.insert(JSONImportService.makeLiftSession(from: $0)) }
            history.swimSessions.filter { $0.durationMinutes > 0 }
                .forEach { context.insert(JSONImportService.makeSwim(from: $0)) }
            history.basketballSessions.filter { $0.endTime > $0.startTime }
                .forEach { context.insert(JSONImportService.makeBasketball(from: $0)) }
            history.customSessions.filter { $0.durationMinutes > 0 }
                .forEach { context.insert(JSONImportService.makeCustomActivitySession(from: $0)) }
            history.effortRecords.forEach { context.insert(JSONImportService.makeWorkoutEffortRecord(from: $0)) }
            try context.save()
            // Only the session types: an older effort record the Watch just
            // rated must not lose its rating, and nothing else was replaced.
            let calendar = UserCalendar.current(modelContext: context)
            try overlay(outbox.pending.filter { $0.change.isInHistory }, context: context, calendar: calendar)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        try outbox.markHistoryApplied(generatedAt: history.generatedAt)
        return .applied
    }

    // MARK: - Replacing

    private static func replace(with s: PhoneSnapshot,
                                wholeStore: Bool,
                                context: ModelContext,
                                calendar: Calendar) throws {
        // Whole-table types: the Watch copy is exactly the phone's.
        try delete(UserProfile.self, in: context)
        try delete(ScheduleBlock.self, in: context)
        try delete(CustomActivityTemplate.self, in: context)
        try delete(StreakCounter.self, in: context)
        try delete(LearningStreak.self, in: context)

        // Windowed types: replaced from the window start on, or entirely
        // after a reset.
        let day = wholeStore ? Date.distantPast : s.dayWindowStart
        let drink = wholeStore ? Date.distantPast : s.hydrationWindowStart
        try delete(PrescribedWorkout.self, where: #Predicate<PrescribedWorkout> { $0.forDate >= day }, in: context)
        try delete(DailyLog.self, where: #Predicate<DailyLog> { $0.date >= day }, in: context)
        try delete(HydrationEntry.self, where: #Predicate<HydrationEntry> { $0.date >= drink }, in: context)
        try delete(WorkoutEvent.self, where: #Predicate<WorkoutEvent> { $0.date >= day }, in: context)
        try delete(WorkoutEffortRecord.self, where: #Predicate<WorkoutEffortRecord> { $0.startDate >= day }, in: context)
        try delete(CompletionHistory.self, where: #Predicate<CompletionHistory> { $0.timestamp >= day }, in: context)

        if let p = s.profile { context.insert(JSONImportService.makeUserProfile(from: p)) }
        s.scheduleBlocks.forEach { context.insert(JSONImportService.makeScheduleBlock(from: $0)) }
        s.customTemplates.forEach { context.insert(JSONImportService.makeCustomActivityTemplate(from: $0)) }
        s.streakCounters.forEach { context.insert(JSONImportService.makeStreakCounter(from: $0)) }
        s.learningStreaks.forEach { context.insert(JSONImportService.makeStreak(from: $0)) }
        s.prescribedWorkouts.forEach { context.insert(JSONImportService.makePrescribedWorkout(from: $0)) }
        s.dailyLogs.forEach { context.insert(JSONImportService.makeDailyLog(from: $0, calendar: calendar)) }
        s.hydrationEntries.forEach { context.insert(JSONImportService.makeHydrationEntry(from: $0)) }
        s.workoutEvents.forEach { context.insert(JSONImportService.makeWorkoutEvent(from: $0)) }
        s.effortRecords.forEach { context.insert(JSONImportService.makeWorkoutEffortRecord(from: $0)) }
        s.completions.forEach { context.insert(JSONImportService.makeCompletionHistory(from: $0)) }
    }

    /// Every finished session. An unfinished one is a workout still under
    /// way on this Watch; it is never deleted here.
    private static func wipeHistoryTypes(in context: ModelContext) throws {
        try delete(LiftSession.self, where: #Predicate<LiftSession> { $0.durationMinutes > 0 }, in: context)
        try delete(SwimSession.self, where: #Predicate<SwimSession> { $0.durationMinutes > 0 }, in: context)
        try delete(BasketballSession.self, where: #Predicate<BasketballSession> { $0.endTime > $0.startTime }, in: context)
        try delete(CustomActivitySession.self, where: #Predicate<CustomActivitySession> { $0.durationMinutes > 0 }, in: context)
    }

    private static func overlay(_ ops: [WatchOp], context: ModelContext, calendar: Calendar) throws {
        for op in ops.sorted(by: { $0.seq < $1.seq }) {
            try WatchChangeApplier.apply(op.change, context: context, calendar: calendar)
        }
    }

    /// Row-by-row so relationship delete rules (lift exercises and sets) run.
    private static func delete<T: PersistentModel>(_ type: T.Type,
                                                   where predicate: Predicate<T>? = nil,
                                                   in context: ModelContext) throws {
        for row in try context.fetch(FetchDescriptor<T>(predicate: predicate)) {
            context.delete(row)
        }
    }
}
