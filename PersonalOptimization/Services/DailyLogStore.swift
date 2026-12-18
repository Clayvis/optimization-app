import Foundation
import SwiftData
import os

/// Single writer for DailyLog rows. Every caller that needs a DailyLog for a
/// given moment should funnel through here so the day boundary is computed
/// against the user's calendar (not the device's) and so duplicate rows for
/// the same calendar day can never appear from inconsistent timezone logic.
///
/// Why this is not implemented via @Attribute(.unique): SwiftData prohibits
/// unique attribute constraints on CloudKit-mirrored models. Instead we keep
/// uniqueness as an application invariant enforced by this store, with a
/// one-shot dedupe migration that runs at launch to repair any historical
/// duplicates that may have crept in.
@MainActor
final class DailyLogStore {
    private let modelContext: ModelContext
    private let calendar: Calendar
    private let logger = Logger.persistence

    init(modelContext: ModelContext, calendar: Calendar) {
        self.modelContext = modelContext
        self.calendar = calendar
    }

    /// Convenience: build the store using the user's calendar from UserProfile.
    static func forUser(modelContext: ModelContext) -> DailyLogStore {
        DailyLogStore(modelContext: modelContext, calendar: UserCalendar.current(modelContext: modelContext))
    }

    /// Returns the unique DailyLog row for the calendar day containing `date`.
    /// Creates it if needed. Safe to call from any number of writers; the
    /// returned row is the canonical one.
    @discardableResult
    func upsert(for date: Date) -> DailyLog {
        let day = calendar.startOfDay(for: date)
        let descriptor = FetchDescriptor<DailyLog>(
            predicate: #Predicate<DailyLog> { $0.date == day && $0.supersededAt == nil }
        )
        if let existing = modelContext.fetchFirstOrNil(descriptor) {
            return existing
        }
        let log = DailyLog(date: day, calendar: calendar)
        log.setMetadata(Self.rowIDKey, value: UUID().uuidString)
        modelContext.insert(log)
        return log
    }

    /// Metadata key for a random ID stamped on every row this store creates.
    /// It travels with the row through CloudKit, so the phone and the watch
    /// pick the same canonical row when each dedupes the same pair (see
    /// `canonicalOrder`). Stored in `metadataBlob`: no schema change.
    static let rowIDKey = "dailyLog.rowID"

    /// Convenience for the very common "today" case. Avoids a Date() call at
    /// each site so timezone math stays consistent.
    @discardableResult
    func upsertToday(reference: Date = Date()) -> DailyLog {
        upsert(for: reference)
    }

    /// Dedupe pass. Scans for DailyLog rows whose date keys collapse
    /// to the same calendar day under the store's calendar; merges the
    /// duplicates into a canonical row. Non-destructive: duplicates are NOT
    /// deleted (CLAUDE.md retention forbids deletes on this launch/background
    /// path). Each duplicate is marked `supersededAt` and neutralized so it
    /// contributes nothing to any aggregate while the row is retained.
    /// Idempotent: already-superseded rows are skipped, so re-running is a
    /// no-op. Runs once per install at launch (DailyLogDedupeOnce) and after
    /// every CloudKit import (HydrationSyncRepair), since the phone and the
    /// watch can each create today's row before they see the other's.
    ///
    /// Water on a day with HydrationEntry rows merges by
    /// HydrationRules.mergedWaterOz (entry sum, or the largest row), not by
    /// adding rows: after reconciling, both rows can already hold both
    /// devices' drinks. Days without entries still add up, as before.
    ///
    /// `resolvingRowsWithoutID` false (the watch) leaves a day alone when its
    /// canonical row would be picked by fetch order: rows from before row IDs
    /// (or restored from a JSON backup written before 2026-12-17, which did
    /// not carry DailyLog.metadataBlob) have none, and each device fetches its own
    /// row first, so two devices would keep different rows and supersede
    /// each other's. Only the phone merges such days; the watch receives the
    /// result through CloudKit.
    /// Returns how many rows were superseded.
    /// - Throws: SwiftData fetch or save errors.
    @discardableResult
    func dedupe(resolvingRowsWithoutID: Bool = true) throws -> Int {
        let all = try modelContext
            .fetch(FetchDescriptor<DailyLog>(sortBy: [SortDescriptor(\.date, order: .forward)]))
            .filter { $0.supersededAt == nil }
        var byDay: [Date: [DailyLog]] = [:]
        for log in all {
            let day = calendar.startOfDay(for: log.date)
            byDay[day, default: []].append(log)
        }
        var mergeCount = 0
        var entryOzByDay: [Date: [Double]]?
        for (day, dayLogs) in byDay where dayLogs.count > 1 {
            // Canonical row is the first one (oldest by date, typically the
            // most filled; then by row ID so every device agrees). Merge the
            // rest into it, then supersede them.
            let logs = Self.canonicalOrder(dayLogs)
            if !resolvingRowsWithoutID, !Self.canonicalIsDeviceIndependent(logs) { continue }
            let canonical = logs[0]
            let rowWaterTotals = logs.map(\.waterOz)
            if entryOzByDay == nil { entryOzByDay = try hydrationEntryOzByDay() }
            for dup in logs.dropFirst() {
                Self.merge(source: dup, into: canonical)
                // Non-destructive supersede: the duplicate's data now lives in
                // canonical. Neutralize the duplicate's fields so it adds zero
                // to any sum even for readers that do not filter superseded
                // rows, then stamp supersededAt. The row is retained.
                Self.neutralize(dup)
                dup.supersededAt = Date()
                mergeCount += 1
            }
            canonical.waterOz = HydrationRules.mergedWaterOz(rowTotals: rowWaterTotals,
                                                             entryEffectiveOz: entryOzByDay?[day] ?? [])
            // Pin the canonical row's date to the user-calendar start-of-day
            // so future upsert() calls under the same calendar hit it.
            canonical.date = day
        }
        if mergeCount > 0 {
            logger.notice("DailyLogStore.dedupe superseded \(mergeCount, privacy: .public) duplicate rows (non-destructive).")
            try modelContext.save()
        }
        return mergeCount
    }

    /// Canonical order inside one day: earliest `date` first, then a row
    /// with a row ID before one without, then the smaller ID, then fetch
    /// order. Without the ID the phone and the watch, deduping the same pair
    /// at about the same time, would each keep their own row and supersede
    /// the other's, and after sync both rows would be neutralized tombstones.
    /// Fetch order is only a last resort, so the watch skips days where it
    /// would decide (`canonicalIsDeviceIndependent`).
    static func canonicalOrder(_ logs: [DailyLog]) -> [DailyLog] {
        logs.enumerated().sorted { lhs, rhs in
            if lhs.element.date != rhs.element.date { return lhs.element.date < rhs.element.date }
            switch (lhs.element.metadata(rowIDKey, as: String.self), rhs.element.metadata(rowIDKey, as: String.self)) {
            case let (left?, right?) where left != right: return left < right
            case (.some, .none): return true
            case (.none, .some): return false
            default: return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    /// True when every device puts the same row first in `ordered` (a
    /// `canonicalOrder` result): one row, an earlier date than the runner-up,
    /// or a row ID the runner-up does not share. False when the first two
    /// tie on date and the first has no row ID, so fetch order decided.
    static func canonicalIsDeviceIndependent(_ ordered: [DailyLog]) -> Bool {
        guard ordered.count > 1 else { return true }
        let first = ordered[0]
        let second = ordered[1]
        if first.date != second.date { return true }
        guard let id = first.metadata(rowIDKey, as: String.self) else { return false }
        return second.metadata(rowIDKey, as: String.self) != id
    }

    /// Effective ounces of every HydrationEntry, by start of day on the
    /// store's calendar. Fetched only when a duplicate day needs it.
    private func hydrationEntryOzByDay() throws -> [Date: [Double]] {
        var result: [Date: [Double]] = [:]
        for entry in try modelContext.fetch(FetchDescriptor<HydrationEntry>()) {
            result[calendar.startOfDay(for: entry.date), default: []].append(entry.effectiveOz)
        }
        return result
    }

    /// Metadata key for the user's Rest day choice (DailyWorkoutCard), the
    /// only metadata a merge carries (see `mergeMetadata`).
    static let restDayKey = "dailyWorkout.restDay"
    /// Metadata key for the user's "Train today" choice (DailyWorkoutCard,
    /// Hydration). A rest verdict from the RecoveryGate then eases the day
    /// off instead of resting it, and a scheduled rest day counts as a
    /// training day for hydration. A merge carries it like Rest day.
    static let trainAnywayKey = "dailyWorkout.trainAnyway"

    /// The user's own call on a day: rest it or train it. Nil leaves the day
    /// to the schedule and the RecoveryGate.
    enum DayChoice: Equatable, Sendable { case rest, train }

    /// The choice saved on `log`, if any. Rest wins if both are set.
    static func dayChoice(_ log: DailyLog?) -> DayChoice? {
        if log?.metadata(restDayKey, as: Bool.self) == true { return .rest }
        if log?.metadata(trainAnywayKey, as: Bool.self) == true { return .train }
        return nil
    }

    /// Writes `choice` on `log` (not saved). Each choice clears the other.
    static func setDayChoice(_ choice: DayChoice, on log: DailyLog) {
        log.setMetadata(restDayKey, value: choice == .rest)
        log.setMetadata(trainAnywayKey, value: choice == .train)
    }

    /// Field-by-field merge favoring non-nil values, summing counters, and
    /// taking the max of streak-like measurements. Covers all DailyLog
    /// fields including the M4.2 HealthKit-derived attributes, and the
    /// Rest day from the metadata bag (`mergeMetadata`).
    private static func merge(source: DailyLog, into target: DailyLog) {
        mergeMetadata(source: source, into: target)
        if target.fastStart == nil { target.fastStart = source.fastStart }
        if target.fastEnd == nil { target.fastEnd = source.fastEnd }
        if source.fastBrokeEarly { target.fastBrokeEarly = true }
        if target.fastBreakReason == nil { target.fastBreakReason = source.fastBreakReason }
        target.waterOz += source.waterOz
        target.electrolyteSessions += source.electrolyteSessions
        target.japaneseMinutes += source.japaneseMinutes
        target.guitarMinutes += source.guitarMinutes
        target.courseworkMinutes += source.courseworkMinutes
        target.musicMinutes += source.musicMinutes
        if target.subjectiveEnergy == nil { target.subjectiveEnergy = source.subjectiveEnergy }
        if target.achillesPain == nil { target.achillesPain = source.achillesPain }
        if let sourceSleep = source.sleepHours {
            target.sleepHours = max(target.sleepHours ?? 0, sourceSleep)
        }
        if target.restingHR == nil { target.restingHR = source.restingHR }
        if target.hrvRmssd == nil { target.hrvRmssd = source.hrvRmssd }
        if target.weightLbs == nil { target.weightLbs = source.weightLbs }
        if let sourceNotes = source.notes, !sourceNotes.isEmpty {
            target.notes = [target.notes, sourceNotes].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ")
        }
        // M4.2 HealthKit fields: prefer the source value when target is nil.
        if target.respiratoryRate == nil { target.respiratoryRate = source.respiratoryRate }
        if target.oxygenSaturationPercent == nil { target.oxygenSaturationPercent = source.oxygenSaturationPercent }
        if target.bodyFatPercentage == nil { target.bodyFatPercentage = source.bodyFatPercentage }
        if target.leanBodyMassLbs == nil { target.leanBodyMassLbs = source.leanBodyMassLbs }
        if target.heartRateRecovery1minBpm == nil { target.heartRateRecovery1minBpm = source.heartRateRecovery1minBpm }
        if target.appleExerciseMinutes == nil { target.appleExerciseMinutes = source.appleExerciseMinutes }
        if target.appleStandHours == nil { target.appleStandHours = source.appleStandHours }
        if target.distanceMeters == nil { target.distanceMeters = source.distanceMeters }
        if target.environmentalAudioDb == nil { target.environmentalAudioDb = source.environmentalAudioDb }
        if target.wristTemperatureCelsius == nil { target.wristTemperatureCelsius = source.wristTemperatureCelsius }
        if target.mindfulMinutes == nil { target.mindfulMinutes = source.mindfulMinutes }
        if target.dietaryKcal == nil { target.dietaryKcal = source.dietaryKcal }
        if target.dietaryProteinG == nil { target.dietaryProteinG = source.dietaryProteinG }
        if target.dietaryCarbsG == nil { target.dietaryCarbsG = source.dietaryCarbsG }
        if target.dietaryFatG == nil { target.dietaryFatG = source.dietaryFatG }
        if target.caffeineMg == nil { target.caffeineMg = source.caffeineMg }
        if target.timeInDaylightMinutes == nil { target.timeInDaylightMinutes = source.timeInDaylightMinutes }
        if target.stepCount == nil { target.stepCount = source.stepCount }
        if target.activeEnergyBurnedKcal == nil { target.activeEnergyBurnedKcal = source.activeEnergyBurnedKcal }
        if target.healthKitSyncedAt == nil { target.healthKitSyncedAt = source.healthKitSyncedAt }
    }

    /// Carries the duplicate's Rest day into the canonical row before
    /// `neutralize` clears it, so the user's choice is not lost when their
    /// row loses the dedupe. It moves only when the canonical row has no
    /// Rest day answer: an explicit "off" there is the user's choice too and
    /// stays. Nothing else is copied: the row ID names the duplicate, and
    /// `activitySyncedAt` only labels the last Health refresh, which writes
    /// it again on the kept row.
    ///
    /// So the canonical row's `metadataBlob` is rewritten only for a Rest
    /// day. Each device dedupes on its own and CloudKit keeps the last
    /// export of the whole blob, so a rewrite here can undo a Rest day
    /// change the user makes on the other device before this one exports it.
    /// The "Train today" choice moves the same way, unless the kept row
    /// already answers it or rests the day.
    static func mergeMetadata(source: DailyLog, into target: DailyLog) {
        if source.metadata(restDayKey, as: Bool.self) == true,
           target.metadata(restDayKey, as: Bool.self) == nil {
            target.setMetadata(restDayKey, value: true)
        }
        if source.metadata(trainAnywayKey, as: Bool.self) == true,
           target.metadata(trainAnywayKey, as: Bool.self) == nil,
           target.metadata(restDayKey, as: Bool.self) != true {
            target.setMetadata(trainAnywayKey, value: true)
        }
    }

    /// Resets every measurement field on a superseded duplicate to its zero
    /// value so the retained tombstone contributes nothing to any aggregate.
    /// Must cover exactly the fields `merge` reads; keep the two in sync when a
    /// DailyLog field is added. `date` is left intact so the row does not break
    /// earliest-log scans; `supersededAt` is stamped by the caller.
    private static func neutralize(_ log: DailyLog) {
        log.fastStart = nil
        log.fastEnd = nil
        log.fastBrokeEarly = false
        log.fastBreakReason = nil
        log.waterOz = 0
        log.electrolyteSessions = 0
        log.japaneseMinutes = 0
        log.guitarMinutes = 0
        log.courseworkMinutes = 0
        log.musicMinutes = 0
        log.subjectiveEnergy = nil
        log.achillesPain = nil
        log.sleepHours = nil
        log.restingHR = nil
        log.hrvRmssd = nil
        log.weightLbs = nil
        log.notes = nil
        log.respiratoryRate = nil
        log.oxygenSaturationPercent = nil
        log.bodyFatPercentage = nil
        log.leanBodyMassLbs = nil
        log.heartRateRecovery1minBpm = nil
        log.appleExerciseMinutes = nil
        log.appleStandHours = nil
        log.distanceMeters = nil
        log.environmentalAudioDb = nil
        log.wristTemperatureCelsius = nil
        log.mindfulMinutes = nil
        log.dietaryKcal = nil
        log.dietaryProteinG = nil
        log.dietaryCarbsG = nil
        log.dietaryFatG = nil
        log.caffeineMg = nil
        log.timeInDaylightMinutes = nil
        log.stepCount = nil
        log.activeEnergyBurnedKcal = nil
        log.healthKitSyncedAt = nil
        log.metadataBlob = nil
    }
}

/// One-shot dedupe runner gated by a UserDefaults flag so callers can wire
/// it into app launch without re-running every cold start.
@MainActor
enum DailyLogDedupeOnce {
    private static let key = "DailyLogDedupe.v1.completed"

    static func runIfNeeded(modelContext: ModelContext) {
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        do {
            try DailyLogStore.forUser(modelContext: modelContext).dedupe()
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            Logger.persistence.error("DailyLogDedupeOnce failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
