import Foundation
import SwiftData
import os

/// Applies changes logged on the Watch to a store. The phone runs it on each
/// envelope that arrives; the Watch runs it to lay its own unconfirmed
/// changes back over a fresh snapshot. Both get the same result, so a drink
/// logged on the wrist shows the same total on both screens.
///
/// It writes only the rows a change names plus the DailyLog counters the
/// matching service would have moved. Derived state (water reconcile, streak
/// recompute) is the caller's job, guided by `Outcome`, so this file depends
/// on nothing but the models and DailyLogStore.
@MainActor
enum WatchChangeApplier {
    struct Outcome: Equatable {
        var applied = 0
        var skipped = 0
        /// True when the whole envelope was refused (newer protocol, or an
        /// epoch from before a reset). Nothing was written.
        var rejected = false
        /// Start of each day whose DailyLog or hydration changed.
        var touchedDays: Set<Date> = []
        var touchedHydration = false
        var touchedMinutes: Set<MinutesField> = []
        var touchedWorkouts = false
        var touchedCompletions = false
        /// True when a fast with an end time was written (the Watch ended
        /// or broke a fast), so the phone can end its fasting Live Activity.
        var endedFast = false
    }

    // MARK: - Envelope (phone)

    /// Applies every change in `envelope` newer than the phone's watermark for
    /// that Watch install, saves, then moves the watermark. On any error the
    /// context is rolled back and the watermark stays, so the Watch resends
    /// the same changes later.
    static func apply(_ envelope: WatchEnvelope,
                      ledger: inout SyncLedger,
                      context: ModelContext,
                      calendar: Calendar) throws -> Outcome {
        var outcome = Outcome()
        guard envelope.protocolVersion <= SyncProtocol.version else {
            Logger.sync.error("Ignored Watch changes in protocol \(envelope.protocolVersion, privacy: .public); this build reads \(SyncProtocol.version, privacy: .public)")
            outcome.rejected = true
            return outcome
        }
        if let epoch = envelope.epoch, epoch != ledger.epoch {
            Logger.sync.notice("Ignored Watch changes made before the phone's data was reset or restored")
            outcome.rejected = true
            return outcome
        }
        let watermark = ledger.appliedSeq[envelope.installID] ?? 0
        var highest = watermark
        do {
            for op in envelope.ops.sorted(by: { $0.seq < $1.seq }) where op.seq > watermark {
                if try apply(op.change, context: context, calendar: calendar, outcome: &outcome) {
                    outcome.applied += 1
                } else {
                    outcome.skipped += 1
                }
                highest = max(highest, op.seq)
            }
            guard highest > watermark else { return outcome }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        ledger.appliedSeq[envelope.installID] = highest
        let applied = outcome.applied, skipped = outcome.skipped, through = highest
        Logger.sync.info("Applied \(applied, privacy: .public) Watch changes, skipped \(skipped, privacy: .public) already present, through #\(through, privacy: .public)")
        return outcome
    }

    // MARK: - One change (phone and Watch)

    /// Applies one change without saving. Returns false when the store
    /// already held it.
    @discardableResult
    static func apply(_ change: WatchChange,
                      context: ModelContext,
                      calendar: Calendar,
                      outcome: inout Outcome) throws -> Bool {
        let logs = DailyLogStore(modelContext: context, calendar: calendar)
        switch change {
        case .hydrationAdded(let d):
            guard try SyncKeys.hydrationEntry(matching: d, in: context) == nil else { return false }
            let entry = JSONImportService.makeHydrationEntry(from: d)
            context.insert(entry)
            // Same counters HydrationService.logBeverage moves.
            let log = logs.upsert(for: d.date)
            log.waterOz += entry.effectiveOz
            if entry.beverageType == .electrolyte { log.electrolyteSessions += 1 }
            outcome.touchedDays.insert(calendar.startOfDay(for: d.date))
            outcome.touchedHydration = true
            return true

        case .hydrationDeleted(let d):
            guard let entry = try SyncKeys.hydrationEntry(matching: d, in: context) else { return false }
            // Same counters HydrationService.deleteEntry moves.
            let log = logs.upsert(for: entry.date)
            log.waterOz = max(0, log.waterOz - entry.effectiveOz)
            if entry.beverageType == .electrolyte {
                log.electrolyteSessions = max(0, log.electrolyteSessions - 1)
            }
            outcome.touchedDays.insert(calendar.startOfDay(for: entry.date))
            context.delete(entry)
            outcome.touchedHydration = true
            return true

        case .minutesAdded(let field, let minutes, let at):
            guard minutes != 0 else { return false }
            let log = logs.upsert(for: at)
            switch field {
            case .japanese:   log.japaneseMinutes = max(0, log.japaneseMinutes + minutes)
            case .guitar:     log.guitarMinutes = max(0, log.guitarMinutes + minutes)
            case .music:      log.musicMinutes = max(0, log.musicMinutes + minutes)
            case .coursework: log.courseworkMinutes = max(0, log.courseworkMinutes + minutes)
            }
            outcome.touchedDays.insert(calendar.startOfDay(for: at))
            outcome.touchedMinutes.insert(field)
            return true

        case .fast(let day, let start, let end, let brokeEarly, let reason):
            let log = logs.upsert(for: day)
            guard log.fastStart != start || log.fastEnd != end
                    || log.fastBrokeEarly != brokeEarly || log.fastBreakReason != reason else { return false }
            log.fastStart = start
            log.fastEnd = end
            log.fastBrokeEarly = brokeEarly
            log.fastBreakReason = reason
            outcome.touchedDays.insert(calendar.startOfDay(for: day))
            if end != nil { outcome.endedFast = true }
            return true

        case .completion(let d):
            guard try SyncKeys.completion(matching: d, in: context) == nil else { return false }
            context.insert(JSONImportService.makeCompletionHistory(from: d))
            outcome.touchedCompletions = true
            return true

        case .workoutEvent(let d):
            if let existing = try SyncKeys.workoutEvent(matching: d, in: context) {
                // An event only ever moves from planned to done.
                guard d.completed, !existing.completed else { return false }
                existing.completed = true
            } else {
                context.insert(JSONImportService.makeWorkoutEvent(from: d))
            }
            outcome.touchedWorkouts = true
            return true

        case .effortRecord(let d):
            if let existing = try SyncKeys.effortRecord(id: d.id, in: context) {
                update(existing, from: d)
            } else {
                context.insert(JSONImportService.makeWorkoutEffortRecord(from: d))
            }
            outcome.touchedWorkouts = true
            return true

        case .liftSession(let d):
            guard try SyncKeys.liftSession(matching: d, in: context) == nil else { return false }
            context.insert(JSONImportService.makeLiftSession(from: d))
            outcome.touchedWorkouts = true
            return true

        case .swimSession(let d):
            guard try SyncKeys.swimSession(matching: d, in: context) == nil else { return false }
            context.insert(JSONImportService.makeSwim(from: d))
            outcome.touchedWorkouts = true
            return true

        case .basketballSession(let d):
            guard try SyncKeys.basketballSession(matching: d, in: context) == nil else { return false }
            context.insert(JSONImportService.makeBasketball(from: d))
            outcome.touchedWorkouts = true
            return true

        case .customSession(let d):
            guard try SyncKeys.customSession(matching: d, in: context) == nil else { return false }
            context.insert(JSONImportService.makeCustomActivitySession(from: d))
            outcome.touchedWorkouts = true
            return true

        case .prescriptionStatus(let forDate, let statusRaw, let sessionUUIDString):
            let start = calendar.startOfDay(for: forDate)
            guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return false }
            var descriptor = FetchDescriptor<PrescribedWorkout>(
                predicate: #Predicate<PrescribedWorkout> { $0.forDate >= start && $0.forDate < end },
                sortBy: [SortDescriptor(\.generatedAt, order: .reverse)]
            )
            descriptor.fetchLimit = 1
            guard let prescription = try context.fetch(descriptor).first,
                  prescription.statusRaw != statusRaw || prescription.sessionUUIDString != sessionUUIDString else { return false }
            prescription.statusRaw = statusRaw
            prescription.sessionUUIDString = sessionUUIDString
            outcome.touchedWorkouts = true
            return true
        }
    }

    /// Applies one change when the caller doesn't need the outcome.
    @discardableResult
    static func apply(_ change: WatchChange, context: ModelContext, calendar: Calendar) throws -> Bool {
        var outcome = Outcome()
        return try apply(change, context: context, calendar: calendar, outcome: &outcome)
    }

    /// Copies the fields an effort record can change after it is created
    /// (the user's rating, a later HealthKit match, being superseded).
    private static func update(_ r: WorkoutEffortRecord, from d: WorkoutEffortRecordDTO) {
        let fresh = JSONImportService.makeWorkoutEffortRecord(from: d)
        r.title = fresh.title
        r.endDate = fresh.endDate
        r.sessionRef = fresh.sessionRef
        r.hkWorkoutUUID = fresh.hkWorkoutUUID
        r.durationSeconds = fresh.durationSeconds
        r.activeKcal = fresh.activeKcal
        r.avgHR = fresh.avgHR
        r.maxHR = fresh.maxHR
        r.zoneSecondsCSV = fresh.zoneSecondsCSV
        r.userEffort = fresh.userEffort
        r.estimatedEffort = fresh.estimatedEffort
        r.load = fresh.load
        r.loadBasisRaw = fresh.loadBasisRaw
        r.supersededAt = fresh.supersededAt
    }
}
