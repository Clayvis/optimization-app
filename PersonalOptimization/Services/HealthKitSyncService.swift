import Foundation
import HealthKit
import SwiftData
import os

/// Pulls HealthKit data into today's `DailyLog`. Idempotent — running twice
/// with the same source data produces the same DailyLog. Designed to be
/// called from:
///   - App launch (after onboarding-gate check)
///   - TodayView `.refreshable {}` (pull-to-refresh)
///   - Settings > Data and about > "Refresh from HealthKit"
///   - HealthKitObserverService when a background sample lands
///
/// Failure mode: a single fetch failure logs a warning but does NOT abort the
/// rest of the sync. The user gets whatever HealthKit was willing to share.
///
/// Observable state (`isSyncing`, `lastSyncedAt`, `lastSyncDurationMs`,
/// `lastSyncError`) lets the UI show a "catching up..." spinner and surfaces
/// failures in Diagnostics.
/// The moment the user last reset the app (Settings > Data and about > Reset). Health
/// sync skips days before it so a fresh start does not refill the past week
/// from Apple Health. Nil when the app was never reset.
enum FreshStart {
    static let key = "dataReset.freshStartAt"

    static func date(defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: key) as? Date
    }

    static func mark(_ date: Date, defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: key)
    }
}

@MainActor
@Observable
final class HealthKitSyncService {
    private(set) var isSyncing: Bool = false
    private(set) var lastSyncedAt: Date?
    private(set) var lastSyncDurationMs: Int?
    private(set) var lastSyncError: String?

    private let modelContext: ModelContext
    private let healthKit: HealthKitServiceProtocol
    private let logger = Logger.healthkit
    private let now: () -> Date

    init(modelContext: ModelContext,
         healthKit: HealthKitServiceProtocol = LiveHealthKitService.shared,
         now: @escaping () -> Date = Date.init) {
        self.modelContext = modelContext
        self.healthKit = healthKit
        self.now = now
    }

    /// Pulls today's HealthKit data into today's DailyLog row. Returns the
    /// row written to so callers can introspect what landed.
    ///
    /// Concurrent callers share one sync. Launch and the first foreground,
    /// a watch workout event and pull to refresh can all ask within the same
    /// second, each from its own service instance, and each used to run the
    /// full set of Health queries and write the same row. A caller that
    /// arrives while a sync of today is running for the same store awaits
    /// that sync and adopts its outcome (`lastSyncedAt`, `lastSyncError`).
    /// A caller after it finishes reads Health again. Observer deliveries go
    /// through `sync(for:)` and `refreshActivityToday()`, which never join,
    /// so a newly delivered sample is always read.
    @discardableResult
    func syncToday() async -> DailyLog {
        let date = now()
        let key = TodaySyncRegistry.Key(
            store: ObjectIdentifier(modelContext),
            day: UserCalendar.current(modelContext: modelContext).startOfDay(for: date))
        if let running = TodaySyncRegistry.inFlight[key] {
            isSyncing = true
            lastSyncError = nil
            await running.task.value
            isSyncing = false
            lastSyncedAt = running.leader.lastSyncedAt
            lastSyncError = running.leader.lastSyncError
            lastSyncDurationMs = running.leader.lastSyncDurationMs
            logger.info("HealthKit sync joined the one already running for today")
            return ensureLog(for: date)
        }
        let written = TodaySyncRegistry.LogBox()
        let task = Task { @MainActor [self] in
            written.log = await self.sync(for: date)
            TodaySyncRegistry.inFlight[key] = nil
        }
        TodaySyncRegistry.inFlight[key] = TodaySyncRegistry.Entry(leader: self, task: task)
        await task.value
        return written.log ?? ensureLog(for: date)
    }

    /// For-effect refresh used by fire-and-forget callers (scene activation,
    /// HK observer fast path, watch events). Returns Void so no non-Sendable
    /// DailyLog ever surfaces as the value of an `await` expression at the call
    /// site. A `Task { ... }` whose tail expression is `syncToday()` would
    /// otherwise be inferred as `Task<DailyLog, Never>`, and `Task.Success`
    /// must be Sendable — which `@Model` types are not.
    func refreshToday() async {
        _ = await syncToday()
        NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
    }

    /// Small awaited background job: Move updates do not wait for sleep,
    /// nutrition and historical queries. No callback is discarded by a timer.
    func refreshActivityToday() async {
        // Nothing to read before the person connects Apple Health.
        guard await healthKit.healthAccessRequested() else { return }
        isSyncing = true
        lastSyncError = nil
        defer { isSyncing = false }
        let date = now()
        async let energy = tryFetchSum(.activeEnergyBurned, unit: .kilocalorie(), for: date)
        async let exercise = tryFetchSum(.appleExerciseTime, unit: .minute(), for: date)
        async let steps = tryFetchSum(.stepCount, unit: .count(), for: date)
        let values = await (energy, exercise, steps)
        let log = ensureLog(for: date)
        if let value = values.0 { log.activeEnergyBurnedKcal = value }
        if let value = values.1 { log.appleExerciseMinutes = Int(value.rounded()) }
        if let value = values.2 { log.stepCount = Int(value.rounded()) }
        if lastSyncError == nil { log.setMetadata("activitySyncedAt", value: date) }
        do {
            try modelContext.save()
            if lastSyncError == nil { lastSyncedAt = date }
            NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
        } catch { recordFetchError(error) }
    }

    /// Pulls HealthKit data for a specific day into its DailyLog row.
    /// Powers retroactive recompute when late-arriving samples (Garmin,
    /// Strava, Withings) land for a day in the past.
    @discardableResult
    func sync(for date: Date) async -> DailyLog {
        // Before the person connects Apple Health every query fails with
        // "authorization not determined". That is a "Connect Apple Health"
        // state for Today, not a failed sync, so read nothing and record no
        // error.
        guard await healthKit.healthAccessRequested() else {
            lastSyncError = nil
            logger.info("HealthKit sync skipped: Apple Health not connected yet")
            return ensureLog(for: date)
        }
        let started = Date()
        isSyncing = true
        lastSyncError = nil
        defer {
            isSyncing = false
            if lastSyncError == nil { lastSyncedAt = now() }
            lastSyncDurationMs = Int(Date().timeIntervalSince(started) * 1000)
        }
        let log = ensureLog(for: date)

        // Latest single-sample readings.
        log.respiratoryRate = await tryFetchLatest(.respiratoryRate,
                                                   unit: HKUnit.count().unitDivided(by: .minute()),
                                                   on: date) ?? log.respiratoryRate
        log.oxygenSaturationPercent = await tryFetchLatest(.oxygenSaturation,
                                                           unit: .percent(),
                                                           on: date).map { $0 * 100 } ?? log.oxygenSaturationPercent
        log.bodyFatPercentage = await tryFetchLatest(.bodyFatPercentage,
                                                     unit: .percent(),
                                                     on: date).map { $0 * 100 } ?? log.bodyFatPercentage
        if let lean = await tryFetchLatest(.leanBodyMass,
                                            unit: .pound(),
                                            on: date) {
            log.leanBodyMassLbs = lean
        }
        if let weight = await tryFetchLatest(.bodyMass,
                                              unit: .pound(),
                                              on: date) {
            log.weightLbs = weight
        }
        if let hrr = await tryFetchLatest(.heartRateRecoveryOneMinute,
                                          unit: HKUnit.count().unitDivided(by: .minute()),
                                          on: date) {
            log.heartRateRecovery1minBpm = Int(hrr.rounded())
        }
        if let rhr = await tryFetchLatest(.restingHeartRate,
                                          unit: HKUnit.count().unitDivided(by: .minute()),
                                          on: date) {
            log.restingHR = Int(rhr.rounded())
        }
        if let hrv = await tryFetchLatest(.heartRateVariabilitySDNN,
                                          unit: HKUnit.secondUnit(with: .milli),
                                          on: date) {
            log.hrvRmssd = hrv
        }
        if #available(iOS 16.0, *) {
            log.wristTemperatureCelsius = await tryFetchLatest(.appleSleepingWristTemperature,
                                                               unit: .degreeCelsius(),
                                                               on: date)
                ?? log.wristTemperatureCelsius
        }

        // Daily aggregates (sum).
        if let steps = await tryFetchSum(.stepCount, unit: .count(), for: date) {
            log.stepCount = Int(steps.rounded())
        }
        if let exercise = await tryFetchSum(.appleExerciseTime, unit: .minute(), for: date) {
            log.appleExerciseMinutes = Int(exercise.rounded())
        }
        if let activeEnergy = await tryFetchSum(.activeEnergyBurned, unit: .kilocalorie(), for: date) {
            log.activeEnergyBurnedKcal = activeEnergy
        }
        if let distance = await tryFetchSum(.distanceWalkingRunning, unit: .meter(), for: date) {
            log.distanceMeters = distance
        }
        if let kcal = await tryFetchSum(.dietaryEnergyConsumed, unit: .kilocalorie(), for: date) {
            log.dietaryKcal = kcal
        }
        if let protein = await tryFetchSum(.dietaryProtein, unit: .gram(), for: date) {
            log.dietaryProteinG = protein
        }
        if let carbs = await tryFetchSum(.dietaryCarbohydrates, unit: .gram(), for: date) {
            log.dietaryCarbsG = carbs
        }
        if let fat = await tryFetchSum(.dietaryFatTotal, unit: .gram(), for: date) {
            log.dietaryFatG = fat
        }
        if let caffeine = await tryFetchSum(.dietaryCaffeine, unit: .gramUnit(with: .milli), for: date) {
            log.caffeineMg = caffeine
        }
        if #available(iOS 17.0, *) {
            if let daylight = await tryFetchSum(.timeInDaylight, unit: .minute(), for: date) {
                log.timeInDaylightMinutes = Int(daylight.rounded())
            }
        }
        if let envDb = await tryFetchLatest(.environmentalAudioExposure,
                                            unit: HKUnit.decibelAWeightedSoundPressureLevel(),
                                            on: date) {
            log.environmentalAudioDb = envDb
        }

        // Special-shape pulls.
        if let sleep = await tryFetchSleep(for: date) {
            log.sleepHours = sleep
        }
        if let mindful = await tryFetchMindful(for: date) {
            log.mindfulMinutes = Int(mindful.rounded())
        }

        // Foreground and manual refresh must import workouts too. Previously
        // only the background observer granted workout credit, so Move could
        // update while the workout goal and streak stayed empty.
        let calendar = UserCalendar.current(modelContext: modelContext)
        let day = calendar.startOfDay(for: date)
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) {
            do {
                let workouts = try await healthKit.fetchWorkouts(in: DateInterval(start: day, end: tomorrow))
                    .filter { $0.startDate >= day && $0.startDate < tomorrow }
                try await WorkoutImportService(modelContext: modelContext, calendar: calendar)
                    .importHealthKitWorkouts(workouts, healthKit: healthKit)
            } catch {
                recordFetchError(error)
            }
        }

        let previousSync = log.healthKitSyncedAt
        if lastSyncError == nil { log.healthKitSyncedAt = now() }
        do {
            try modelContext.save()
        } catch {
            log.healthKitSyncedAt = previousSync
            logger.error("HealthKit sync save failed: \(error.localizedDescription, privacy: .public)")
            lastSyncError = error.localizedDescription
        }
        logger.info("HealthKit sync ran for \(date.description(with: nil), privacy: .public)")
        return log
    }

    /// Pulls HealthKit data for the last `days` days. Used by the observer
    /// pipeline so a late-arriving sample reconstructs the affected past days,
    /// not just today. Posts `dailyLogsRecomputed` once after the batch so
    /// downstream listeners (StreakService, CharacterStateService,
    /// TrendAnalyticsService) can rederive in one pass.
    func syncRange(days: Int = 7) async {
        let calendar = UserCalendar.current(modelContext: modelContext)
        let today = calendar.startOfDay(for: now())
        let firstDay = FreshStart.date().map { calendar.startOfDay(for: $0) }
        for offset in 0..<max(1, days) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            if let firstDay, day < firstDay { continue }
            _ = await sync(for: day)
        }
        NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
    }

    // MARK: - Internals

    /// Funnels through DailyLogStore so the user-calendar day boundary is
    /// the single source of truth — preventing JST/PST splits during travel.
    private func ensureLog(for date: Date) -> DailyLog {
        DailyLogStore.forUser(modelContext: modelContext).upsert(for: date)
    }

    private func tryFetchLatest(_ id: HKQuantityTypeIdentifier,
                                unit: HKUnit,
                                on date: Date) async -> Double? {
        do {
            return try await healthKit.fetchLatestQuantity(id, unit: unit, on: date)
        } catch {
            logger.warning("HK latest \(id.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            recordFetchError(error)
            return nil
        }
    }

    private func tryFetchSum(_ id: HKQuantityTypeIdentifier,
                             unit: HKUnit,
                             for date: Date) async -> Double? {
        do {
            return try await healthKit.fetchSumQuantity(id, unit: unit, for: date)
        } catch {
            logger.warning("HK sum \(id.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            recordFetchError(error)
            return nil
        }
    }

    private func tryFetchSleep(for date: Date) async -> Double? {
        do { return try await healthKit.fetchSleepHours(for: date) }
        catch {
            logger.warning("HK sleep failed: \(error.localizedDescription, privacy: .public)")
            recordFetchError(error)
            return nil
        }
    }

    private func tryFetchMindful(for date: Date) async -> Double? {
        do { return try await healthKit.fetchMindfulMinutes(for: date) }
        catch {
            logger.warning("HK mindful failed: \(error.localizedDescription, privacy: .public)")
            recordFetchError(error)
            return nil
        }
    }

    private func recordFetchError(_ error: Error) {
        // HealthKit answers "No data available for the specified predicate"
        // (errorNoData) when nothing of a type was recorded in the window,
        // such as no mindful minutes today. That's an empty day, not a failed
        // sync, so it must not turn Today's Health card into an error.
        if let hkError = error as? HKError, hkError.code == .errorNoData { return }
        // Access not granted yet, refused, or no Health on this device: Today
        // shows that as the connection state with its own button, never as
        // a sync error with HealthKit's raw text.
        if Self.isAccessError(error) { return }
        if lastSyncError == nil {
            lastSyncError = error.localizedDescription
        }
    }
}

extension HealthKitSyncService {
    /// Errors that mean "Apple Health is not connected" rather than "the
    /// sync broke": authorization not determined or denied, and Health
    /// unavailable or restricted on this device.
    nonisolated static func isAccessError(_ error: Error) -> Bool {
        if let hkError = error as? HKError {
            switch hkError.code {
            case .errorAuthorizationNotDetermined, .errorAuthorizationDenied,
                 .errorHealthDataUnavailable, .errorHealthDataRestricted:
                return true
            default:
                return false
            }
        }
        if let local = error as? HealthKitError {
            switch local {
            case .dataNotAvailable, .authorizationDenied: return true
            case .invalidEffortScore: return false
            }
        }
        return false
    }
}

/// Today's full syncs in flight, one per model store and day, so concurrent
/// `syncToday()` callers on different service instances share one pass.
@MainActor
private enum TodaySyncRegistry {
    struct Key: Hashable {
        let store: ObjectIdentifier
        let day: Date
    }

    struct Entry {
        let leader: HealthKitSyncService
        let task: Task<Void, Never>
    }

    /// Carries the row the shared sync wrote back to the caller that started
    /// it. `@Model` rows are not Sendable, so they cannot be a Task's result.
    @MainActor
    final class LogBox {
        var log: DailyLog?
    }

    static var inFlight: [Key: Entry] = [:]
}
