import Foundation
import HealthKit
import Observation
import os

#if os(watchOS)

/// Why a live workout could not start.
enum LiveWorkoutError: LocalizedError, Equatable {
    case healthUnavailable
    case anotherWorkoutActive
    case pendingResult
    case notAuthorized
    case startFailed(String)

    var errorDescription: String? {
        switch self {
        case .healthUnavailable:
            return "Health isn't available on this watch, so heart rate and calories can't be recorded."
        case .anotherWorkoutActive:
            return "Another workout is running. End it first."
        case .pendingResult:
            return "A finished workout is waiting to be saved. End it first."
        case .notAuthorized:
            return "Health access is off, so heart rate and calories can't be recorded."
        case .startFailed(let reason):
            return "The workout didn't start. \(reason)"
        }
    }
}

/// What the watch keeps about the running workout so it can reopen the right
/// screen after watchOS relaunches the app mid-workout.
struct LiveWorkoutContext: Codable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable {
        case lift
        case basketball
        case swim
        case custom
    }

    var kind: Kind
    /// LiftSession.sessionID for lifts; the ledger event id for the others.
    var workoutID: UUID
    var title: String
    /// Start of the typed session row.
    var start: Date
}

/// A finished live workout: the summary the typed session is written from,
/// the saved HKWorkout (nil when Health did not save it) and why not.
struct EndedLiveWorkout {
    let summary: LiveSessionSummary
    let workout: HKWorkout?
    let healthError: String?
}

/// Live workout driver for the watch: `HKWorkoutSession` plus
/// `HKLiveWorkoutBuilder`, published as observable state the workout screens
/// render (heart rate, energy, distance, elapsed time, pause state).
///
/// - Effort capture: heart-rate readings feed a `LiveZoneAccumulator` built on
///   the user's max and resting heart rate, so zone time is measured as the
///   workout runs. At the end the builder's (or the saved workout's) average
///   and max heart rate, energy and distance go into a `LiveSessionSummary`.
/// - End sequence (Apple's order): stopActivity, wait for `.stopped`,
///   endCollection, finishWorkout, end. The saved HKWorkout is returned.
/// - One session at a time: `start` refuses while one is active or while an
///   ended workout's result waits for End to save it (one no screen can
///   reach is dropped with a log), and delegate callbacks from any other
///   session are ignored.
/// - watchOS stopping the session: what was collected is saved
///   (`handleInterruption`); an End tapped meanwhile waits for it and
///   returns that result, and nothing is stored once the session was torn
///   down or replaced during the save.
/// - Recovery: `recoverActiveWorkout` (called from the app delegate's
///   `handleActiveWorkoutRecovery`) reattaches to a session watchOS kept
///   running after a relaunch, and `restorePendingResult` brings back one
///   that ended before it was saved; `recoveredContext` tells the UI which
///   screen to reopen, and that screen attaches (`hasAttachableWorkout`).
/// - Battery: no timers here. Screens read `elapsedTime(at:)` from a
///   TimelineView that ticks once a minute while Always On dims the display.
///   `ForgottenWorkoutMonitor` checks once a minute whether the workout looks
///   forgotten (fed from here: start, recovery, readings, pause, teardown).
@Observable
@MainActor
final class LiveWorkoutSessionService: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    static let shared = LiveWorkoutSessionService()

    enum Phase: Equatable, Sendable {
        case idle
        case running
        case paused
        case ending
    }

    private(set) var phase: Phase = .idle
    private(set) var activityType: HKWorkoutActivityType = .other
    private(set) var heartRate: Double = 0           // bpm, latest reading
    private(set) var activeCaloriesKcal: Double = 0  // running total since start
    private(set) var distanceMeters: Double = 0      // swim, run, walk, ride
    private(set) var startedAt: Date?
    /// The running workout's screen context (persisted for recovery).
    private(set) var context: LiveWorkoutContext?
    /// Set after a recovery until the UI reopens the workout screen.
    private(set) var recoveredContext: LiveWorkoutContext?
    /// Set when watchOS stopped the session outside End or Discard.
    private(set) var interruption: String?
    /// True while a finished workout waits for its screen to save it and
    /// Health already holds it (watchOS stopped the session and Health saved
    /// what was collected). Discard is not offered then: it would leave the
    /// workout in Health, where the phone counts it as training load.
    private(set) var pendingResultInHealth = false

    var isActive: Bool { phase != .idle }
    var isPaused: Bool { phase == .paused }

    @ObservationIgnored private let store = HKHealthStore()
    @ObservationIgnored private var session: HKWorkoutSession?
    @ObservationIgnored private var builder: HKLiveWorkoutBuilder?
    @ObservationIgnored private var accumulator = LiveZoneAccumulator()
    @ObservationIgnored private var stoppedContinuation: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var interruptedResult: EndedLiveWorkout?
    /// The session whose interruption `handleInterruption` is saving.
    @ObservationIgnored private var interruptionBeingSaved: ObjectIdentifier?
    /// End calls waiting for that save to finish.
    @ObservationIgnored private var interruptionWaiters: [CheckedContinuation<Void, Never>] = []
    /// True after a recovery: readings before the relaunch are not in the
    /// accumulator, so zones are rebuilt from Health at the end.
    @ObservationIgnored private var zonesIncomplete = false
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let logger = Logger(subsystem: BuildConfig.loggingSubsystem, category: "live-workout")

    private static let contextKey = "liveWorkout.context"
    /// A finished workout's result not yet saved by its screen (see
    /// `PendingResult`), kept beside the context across a relaunch.
    private static let pendingResultKey = "liveWorkout.pendingResult"
    private static let maxHRKey = "liveWorkout.profile.maxHR"
    private static let restingHRKey = "liveWorkout.profile.restingHR"
    private static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
    /// How long `end` waits for the `.stopped` state before finishing anyway.
    private static let stopTimeout: Duration = .seconds(3)

    private override init() { super.init() }

    /// What a relaunch needs to finish saving a workout that already ended:
    /// the measured summary (with the HKWorkout UUID when Health saved it).
    private struct PendingResult: Codable {
        var summary: LiveSessionSummary
        var healthError: String?
    }

    /// True while an ended workout's result waits for End to save it.
    var hasPendingResult: Bool { interruptedResult != nil }

    /// What the ended workout waiting for End measured (its active time
    /// freezes the screen's clock).
    var pendingSummary: LiveSessionSummary? { interruptedResult?.summary }

    /// True when a reopened workout screen must attach instead of starting:
    /// a session watchOS kept running across a relaunch, or an ended result
    /// waiting for End. Starting then would record a second Health workout
    /// and replace the result.
    var hasAttachableWorkout: Bool { isActive || hasPendingResult }

    // MARK: - Start

    /// Starts a live workout. `profile` (max and resting heart rate) places
    /// heart-rate readings in zones; it is cached for a recovery.
    /// - Throws: `LiveWorkoutError` when Health is unavailable, access is off,
    ///   another workout is running, an ended workout still waits for End to
    ///   save it, or the session or collection fails.
    func start(activityType: HKWorkoutActivityType,
               locationType: HKWorkoutSessionLocationType,
               profile: TrainingLoad.HeartRateProfile) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw LiveWorkoutError.healthUnavailable }
        guard phase == .idle, session == nil else { throw LiveWorkoutError.anotherWorkoutActive }
        // Starting clears the stored result below, and Health may already
        // hold its workout: only its screen's End (or Discard) may end it.
        // A result no screen can reach (its context is gone) is dropped
        // instead, or it would block every start until the app restarts.
        let hasContext = context != nil || recoveredContext != nil || storedContext() != nil
        switch LiveWorkoutOwnership.heldResultAtStart(hasResult: interruptedResult != nil, hasContext: hasContext) {
        case .noResult:
            break
        case .refuseStart:
            logger.error("Start refused: an ended workout is waiting for End to save it")
            throw LiveWorkoutError.pendingResult
        case .drop:
            logger.error("Dropped an ended workout's result that no screen can save (its context was cleared)")
            interruptedResult = nil
        }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType
        configuration.locationType = locationType
        if activityType == .swimming {
            configuration.swimmingLocationType = .pool
            configuration.lapLength = HKQuantity(unit: .meter(), doubleValue: 25)
        }

        let newSession: HKWorkoutSession
        do {
            newSession = try HKWorkoutSession(healthStore: store, configuration: configuration)
        } catch {
            throw Self.startError(error)
        }
        let newBuilder = newSession.associatedWorkoutBuilder()
        newBuilder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
        newSession.delegate = self
        newBuilder.delegate = self

        session = newSession
        builder = newBuilder
        self.activityType = activityType
        resetMetrics()
        accumulator = LiveZoneAccumulator(profile: profile)
        cache(profile: profile)
        zonesIncomplete = false
        interruption = nil
        interruptedResult = nil
        clearPendingResult()
        phase = .running

        let now = Date()
        newSession.startActivity(with: now)
        do {
            try await newBuilder.beginCollection(at: now)
        } catch {
            logger.error("beginCollection failed: \(error.localizedDescription, privacy: .public)")
            newSession.end()
            teardown()
            throw LiveWorkoutError.startFailed(error.localizedDescription)
        }
        startedAt = now
        ForgottenWorkoutMonitor.shared.begin(start: now, activityType: activityType, profile: profile)
        logger.info("Live session started type=\(activityType.rawValue, privacy: .public)")
    }

    private static func startError(_ error: Error) -> LiveWorkoutError {
        if let hkError = error as? HKError,
           hkError.code == .errorAuthorizationDenied || hkError.code == .errorAuthorizationNotDetermined {
            return .notAuthorized
        }
        return .startFailed(error.localizedDescription)
    }

    // MARK: - Context (recovery)

    /// Records which screen owns the running workout, so a relaunch reopens it.
    func setContext(_ context: LiveWorkoutContext) {
        self.context = context
        do {
            defaults.set(try JSONEncoder().encode(context), forKey: Self.contextKey)
        } catch {
            logger.error("Saving the workout context failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Forgets the context once the workout's screen has saved or discarded
    /// it, with its waiting result and that result's message.
    func clearContext() {
        context = nil
        recoveredContext = nil
        defaults.removeObject(forKey: Self.contextKey)
        interruptedResult = nil
        interruption = nil
        clearPendingResult()
    }

    /// After a relaunch with no running session: brings back a workout that
    /// ended but was never saved (watchOS stopped it and then closed the app,
    /// or the app closed after End before the save went through), so its
    /// screen reopens and End saves it with what was measured. Returns true
    /// when one was restored.
    @discardableResult
    func restorePendingResult() -> Bool {
        guard session == nil, phase == .idle, interruptedResult == nil, recoveredContext == nil,
              let pending = storedPendingResult(), let stored = storedContext() else { return false }
        interruptedResult = EndedLiveWorkout(summary: pending.summary, workout: nil, healthError: pending.healthError)
        pendingResultInHealth = pending.summary.hkWorkoutUUID != nil
        interruption = "This workout stopped before it was saved. End to save it."
        context = stored
        recoveredContext = stored
        logger.notice("Restored an ended workout that was not saved yet")
        return true
    }

    /// Keeps an ended workout's result until its screen saves it.
    private func persistPendingResult(_ result: EndedLiveWorkout) {
        do {
            let pending = PendingResult(summary: result.summary, healthError: result.healthError)
            defaults.set(try JSONEncoder().encode(pending), forKey: Self.pendingResultKey)
        } catch {
            logger.error("Saving the ended workout failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func clearPendingResult() {
        pendingResultInHealth = false
        defaults.removeObject(forKey: Self.pendingResultKey)
    }

    private func storedPendingResult() -> PendingResult? {
        guard let data = defaults.data(forKey: Self.pendingResultKey) else { return nil }
        do {
            return try JSONDecoder().decode(PendingResult.self, from: data)
        } catch {
            logger.error("Stored ended workout unreadable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// The UI reopened the recovered workout's screen.
    func markRecoveryHandled() {
        recoveredContext = nil
    }

    /// The HKWorkout Health saved for an ended workout, found by its UUID (a
    /// result restored after a relaunch keeps only the UUID). Nil when Health
    /// has no such workout. Without read access to workouts this app still
    /// reads the workouts it saved.
    /// - Throws: the HealthKit query's error.
    func savedWorkout(id: UUID) async throws -> HKWorkout? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let query = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObject(with: id))],
                                            sortDescriptors: [],
                                            limit: 1)
        return try await query.result(for: store).first
    }

    private func storedContext() -> LiveWorkoutContext? {
        guard let data = defaults.data(forKey: Self.contextKey) else { return nil }
        do {
            return try JSONDecoder().decode(LiveWorkoutContext.self, from: data)
        } catch {
            logger.error("Stored workout context unreadable: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - Controls

    func pause() {
        guard phase == .running else { return }
        session?.pause()
    }

    func resume() {
        guard phase == .paused else { return }
        session?.resume()
    }

    /// Active seconds at `date` (pauses excluded), from the builder.
    func elapsedTime(at date: Date) -> TimeInterval {
        if let builder { return builder.elapsedTime(at: date) }
        guard let startedAt else { return 0 }
        return max(0, date.timeIntervalSince(startedAt))
    }

    /// Ends the workout and returns what it measured, with the saved
    /// HKWorkout. After watchOS stopped the session on its own, returns what
    /// was saved then, waiting first when that save is still running. Nil
    /// when no live workout ran.
    func end() async -> EndedLiveWorkout? {
        if savingInterruption {
            // Returning nil here would make the screen save a wall-clock
            // copy and clear the context while Health saves the workout.
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                interruptionWaiters.append(continuation)
            }
        }
        if let interrupted = interruptedResult {
            interruptedResult = nil
            interruption = nil
            return interrupted
        }
        guard let session, let builder, let startedAt, phase == .running || phase == .paused else { return nil }
        phase = .ending
        let endDate = Date()
        accumulator.finish(at: endDate)
        let active = builder.elapsedTime(at: endDate)

        if session.state == .running || session.state == .paused {
            await waitForStopped { session.stopActivity(with: endDate) }
        }
        var workout: HKWorkout?
        var healthError: String?
        do {
            try await builder.endCollection(at: endDate)
            workout = try await builder.finishWorkout()
        } catch {
            healthError = error.localizedDescription
            logger.error("Finishing the workout failed: \(error.localizedDescription, privacy: .public)")
        }
        session.end()
        let summary = await makeSummary(builder: builder, workout: workout, start: startedAt, end: endDate, active: active)
        teardown()
        let result = EndedLiveWorkout(summary: summary, workout: workout, healthError: healthError)
        // Kept until the screen saves the session (`clearContext`), so a
        // failed save followed by the app closing is not lost.
        persistPendingResult(result)
        return result
    }

    /// Discards the workout: nothing is saved to Health and the session ends.
    /// Screens offer it only while Health holds nothing for the workout
    /// (`pendingResultInHealth`, `WatchWorkoutFlow.canDiscard`).
    func discard() {
        interruptedResult = nil
        interruption = nil
        clearPendingResult()
        guard let session, let builder else {
            teardown()
            return
        }
        session.end()
        builder.discardWorkout()
        teardown()
        logger.info("Live session discarded")
    }

    // MARK: - Recovery

    /// Reattaches to a workout session watchOS kept running across a relaunch
    /// (WKApplicationDelegate.handleActiveWorkoutRecovery).
    func recoverActiveWorkout() async {
        guard session == nil else { return }
        let recovered: HKWorkoutSession?
        do {
            recovered = try await store.recoverActiveWorkoutSession()
        } catch {
            logger.error("Workout recovery failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard let recovered, session == nil else { return }
        let recoveredBuilder = recovered.associatedWorkoutBuilder()
        if recoveredBuilder.dataSource == nil {
            recoveredBuilder.dataSource = HKLiveWorkoutDataSource(healthStore: store,
                                                                  workoutConfiguration: recovered.workoutConfiguration)
        }
        recovered.delegate = self
        recoveredBuilder.delegate = self
        session = recovered
        builder = recoveredBuilder
        activityType = recovered.workoutConfiguration.activityType
        resetMetrics()
        accumulator = LiveZoneAccumulator(profile: cachedProfile())
        zonesIncomplete = true
        interruption = nil
        interruptedResult = nil
        clearPendingResult()
        let stored = storedContext()
        startedAt = recovered.startDate ?? stored?.start ?? Date()
        phase = recovered.state == .paused ? .paused : .running
        ForgottenWorkoutMonitor.shared.begin(start: startedAt ?? Date(), activityType: activityType,
                                             profile: cachedProfile())
        if phase == .paused { ForgottenWorkoutMonitor.shared.paused(at: Date()) }
        let restored = stored ?? LiveWorkoutContext(kind: Self.kind(for: activityType),
                                                    workoutID: UUID(),
                                                    title: Self.title(for: activityType),
                                                    start: startedAt ?? Date())
        // Persisted even when rebuilt here, so a workout ended from the
        // storage-recovery screen is restored (or cleared) at the next launch.
        setContext(restored)
        recoveredContext = restored
        logger.notice("Recovered a live workout type=\(self.activityType.rawValue, privacy: .public)")
    }

    private static func kind(for activityType: HKWorkoutActivityType) -> LiveWorkoutContext.Kind {
        switch activityType {
        case .traditionalStrengthTraining, .functionalStrengthTraining: return .lift
        case .basketball: return .basketball
        case .swimming: return .swim
        default: return .custom
        }
    }

    private static func title(for activityType: HKWorkoutActivityType) -> String {
        switch kind(for: activityType) {
        case .lift: return LiftService.freestyleName
        case .basketball: return "Basketball"
        case .swim: return "Swim"
        case .custom: return "Workout"
        }
    }

    // MARK: - Internals

    private func resetMetrics() {
        heartRate = 0
        activeCaloriesKcal = 0
        distanceMeters = 0
    }

    private func teardown() {
        ForgottenWorkoutMonitor.shared.stop()
        resumeStopped()
        session = nil
        builder = nil
        phase = .idle
        startedAt = nil
        zonesIncomplete = false
        resetMetrics()
    }

    private func waitForStopped(_ action: () -> Void) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            stoppedContinuation = continuation
            action()
            Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: Self.stopTimeout)
                } catch {
                    return
                }
                self?.resumeStopped()
            }
        }
    }

    private func resumeStopped() {
        stoppedContinuation?.resume()
        stoppedContinuation = nil
    }

    private func cache(profile: TrainingLoad.HeartRateProfile) {
        defaults.set(profile.maxHR, forKey: Self.maxHRKey)
        defaults.set(profile.restingHR, forKey: Self.restingHRKey)
    }

    /// The profile cached at the last start, else the defaults.
    private func cachedProfile() -> TrainingLoad.HeartRateProfile {
        let maxHR = defaults.double(forKey: Self.maxHRKey)
        let restingHR = defaults.double(forKey: Self.restingHRKey)
        guard maxHR > 0, restingHR > 0 else { return .fallback }
        return TrainingLoad.HeartRateProfile(maxHR: maxHR, restingHR: restingHR,
                                             maxSource: .observed, restingSource: .dailyLogs)
    }

    private func makeSummary(builder: HKLiveWorkoutBuilder,
                             workout: HKWorkout?,
                             start: Date,
                             end: Date,
                             active: TimeInterval) async -> LiveSessionSummary {
        let heartRateType = HKQuantityType(.heartRate)
        let energyType = HKQuantityType(.activeEnergyBurned)
        let heartStats = workout?.statistics(for: heartRateType) ?? builder.statistics(for: heartRateType)
        var average = heartStats?.averageQuantity()?.doubleValue(for: Self.beatsPerMinute)
        var maximum = heartStats?.maximumQuantity()?.doubleValue(for: Self.beatsPerMinute)
        let energy = (workout?.statistics(for: energyType) ?? builder.statistics(for: energyType))?
            .sumQuantity()?.doubleValue(for: .kilocalorie())
        var distance: Double?
        if let identifier = WorkoutMetrics.distanceIdentifier(for: activityType) {
            let type = HKQuantityType(identifier)
            distance = (workout?.statistics(for: type) ?? builder.statistics(for: type))?
                .sumQuantity()?.doubleValue(for: .meter())
        }

        var zones: [Double]?
        if zonesIncomplete {
            // Readings from before the relaunch are only in Health.
            do {
                let readings = try await LiveHealthKitService.shared.heartRateSummary(in: DateInterval(start: start, end: max(start, end)))
                average = average ?? readings.average
                maximum = maximum ?? readings.maximum
                if !readings.samples.isEmpty {
                    zones = TrainingLoad.zoneSeconds(samples: readings.samples, start: start, end: end,
                                                     profile: accumulator.profile)
                }
            } catch {
                logger.info("Recovered workout zones kept from live readings: \(error.localizedDescription, privacy: .public)")
            }
        }

        return LiveSessionSummary.make(start: start,
                                       end: end,
                                       activeSeconds: active,
                                       statisticsAverageHR: average,
                                       statisticsMaxHR: maximum,
                                       accumulator: accumulator,
                                       zoneSeconds: zones,
                                       activeKcal: energy ?? (activeCaloriesKcal > 0 ? activeCaloriesKcal : nil),
                                       distanceMeters: distance ?? (distanceMeters > 0 ? distanceMeters : nil),
                                       hkWorkoutUUID: workout?.uuid)
    }

    /// watchOS stopped or failed the session on its own. Saves what was
    /// collected so End can still write the session, and tells the screen.
    /// End tapped meanwhile waits for this (`savingInterruption`). If the
    /// session was torn down or replaced during an await (Discard, or a new
    /// workout after it), nothing is stored: no screen would save the
    /// result, and it would refuse every later start.
    private func handleInterruption(_ reason: String) async {
        guard let session, let builder, let startedAt, phase == .running || phase == .paused else { return }
        phase = .ending
        interruptionBeingSaved = ObjectIdentifier(session)
        defer { finishSavingInterruption(of: session) }
        let endDate = Date()
        accumulator.finish(at: endDate)
        let active = builder.elapsedTime(at: endDate)
        var workout: HKWorkout?
        do {
            try await builder.endCollection(at: endDate)
            if stillSavingInterruption(of: session) {
                workout = try await builder.finishWorkout()
            }
        } catch {
            logger.error("Saving the interrupted workout failed: \(error.localizedDescription, privacy: .public)")
        }
        guard stillSavingInterruption(of: session) else {
            logger.notice("Interrupted workout left alone: its session ended elsewhere while Health saved it")
            return
        }
        if session.state != .ended { session.end() }
        let summary = await makeSummary(builder: builder, workout: workout, start: startedAt, end: endDate, active: active)
        guard stillSavingInterruption(of: session) else {
            logger.notice("Interrupted workout left alone: its session ended elsewhere while its summary was built")
            return
        }
        let result = EndedLiveWorkout(summary: summary, workout: workout, healthError: workout == nil ? reason : nil)
        interruptedResult = result
        // Persisted with the context: without a running session watchOS may
        // close the app before the user taps End.
        persistPendingResult(result)
        pendingResultInHealth = workout != nil
        interruption = "Heart rate recording stopped. End to save what was recorded."
        teardown()
        logger.warning("Live session interrupted: \(reason, privacy: .public)")
    }

    /// True while an interruption's save runs (End waits for it).
    private var savingInterruption: Bool { interruptionBeingSaved != nil }

    /// True while `session` is still the live one and its interruption is
    /// still being saved: nothing tore it down or replaced it meanwhile.
    private func stillSavingInterruption(of session: HKWorkoutSession) -> Bool {
        interruptionBeingSaved == ObjectIdentifier(session) && self.session === session && phase == .ending
    }

    /// Lets an End that waited for `session`'s interruption save go on. A
    /// newer session's save in progress is left to finish its own.
    private func finishSavingInterruption(of session: HKWorkoutSession) {
        guard interruptionBeingSaved == ObjectIdentifier(session) else { return }
        interruptionBeingSaved = nil
        let waiters = interruptionWaiters
        interruptionWaiters = []
        waiters.forEach { $0.resume() }
    }

    // MARK: - HKWorkoutSessionDelegate

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState,
                                    date: Date) {
        Task { @MainActor in
            await self.handleStateChange(of: workoutSession, to: toState, at: date)
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let reason = error.localizedDescription
        Task { @MainActor in
            guard workoutSession === self.session else { return }
            self.logger.error("Session failed: \(reason, privacy: .public)")
            self.resumeStopped()
            await self.handleInterruption(reason)
        }
    }

    private func handleStateChange(of changed: HKWorkoutSession, to state: HKWorkoutSessionState, at date: Date) async {
        guard changed === session else {
            logger.debug("Ignored a state change from an old session")
            return
        }
        switch state {
        case .running:
            if phase == .paused {
                accumulator.resume(at: date)
                ForgottenWorkoutMonitor.shared.resumed(at: date)
                phase = .running
            }
        case .paused:
            if phase == .running {
                accumulator.pause(at: date)
                ForgottenWorkoutMonitor.shared.paused(at: date)
                phase = .paused
            }
        case .stopped, .ended:
            resumeStopped()
            if phase == .running || phase == .paused {
                await handleInterruption("The workout was stopped by watchOS.")
            }
        default:
            break
        }
    }

    // MARK: - HKLiveWorkoutBuilderDelegate

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder,
                                    didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())
        var reading: TrainingLoad.HeartRateSample?
        var kcal: Double?
        var meters: Double?
        for type in collectedTypes {
            guard let quantityType = type as? HKQuantityType,
                  let stats = workoutBuilder.statistics(for: quantityType) else { continue }
            if quantityType == HKQuantityType(.heartRate) {
                if let bpm = stats.mostRecentQuantity()?.doubleValue(for: beatsPerMinute) {
                    let when = stats.mostRecentQuantityDateInterval()?.end ?? Date()
                    reading = TrainingLoad.HeartRateSample(date: when, bpm: bpm)
                }
            } else if quantityType == HKQuantityType(.activeEnergyBurned) {
                kcal = stats.sumQuantity()?.doubleValue(for: .kilocalorie())
            } else if quantityType == HKQuantityType(.distanceWalkingRunning)
                        || quantityType == HKQuantityType(.distanceCycling)
                        || quantityType == HKQuantityType(.distanceSwimming) {
                meters = stats.sumQuantity()?.doubleValue(for: .meter())
            }
        }
        let heartReading = reading
        let energy = kcal
        let distance = meters
        Task { @MainActor in
            guard workoutBuilder === self.builder else { return }
            if let heartReading {
                self.heartRate = heartReading.bpm
                self.accumulator.add(heartReading)
                ForgottenWorkoutMonitor.shared.heartRate(heartReading)
            }
            if let energy {
                self.activeCaloriesKcal = energy
                ForgottenWorkoutMonitor.shared.energyTotal(energy)
            }
            if let distance { self.distanceMeters = distance }
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {
        // Pause and resume arrive through the session's state changes.
    }
}

#endif
