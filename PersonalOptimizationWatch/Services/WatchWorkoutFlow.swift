import Foundation
import HealthKit
import Observation
import SwiftData
import WatchKit
import os

#if os(watchOS)

/// One workout screen's life on the watch, shared by Lift, Basketball, Swim
/// and custom activities:
/// 0. Countdown: 3, 2, 1 with a tap each and Cancel, so a stray tap on the
///    Train page can be undone before anything records (a HIIT workout once
///    ran for days after a start nobody noticed).
/// 1. Start: Health access (asked if still undecided), the live Health
///    workout, then the typed session. A failure shows its message with Retry
///    (and Start without Health when only Health failed); nothing is silent.
/// 2. Active: pause and resume; End or Discard are the only ways out.
/// 3. End: the live workout ends first (its saved HKWorkout and measured
///    heart rate, zones and energy), then the typed session is written with
///    that summary and a watch effort record. A failed save keeps the summary
///    so End can retry without losing it.
/// 4. Rating: 1-10 effort (or Skip) goes on the effort record and, related
///    to the HKWorkout, into Health.
/// A workout reopened after a relaunch attaches instead of starting: one
/// watchOS kept running, or one that ended before it was saved (End then
/// saves the stored result; no new Health workout starts). A screen that
/// does not own the live workout (opened by the user while watchOS handed
/// one back, or started without Health) leaves it, its context and its
/// recovery marker alone (`LiveWorkoutOwnership`), so its own screen
/// reopens after this one closes.
/// Start and end are sent to the phone live and queued.
@Observable
@MainActor
final class WatchWorkoutFlow {
    enum Stage: Equatable {
        /// Seconds left before a fresh start records anything.
        case countdown(Int)
        case starting
        case failed(message: String, canStartWithoutHealth: Bool)
        case active
        case ending
        case rating
        case finished
    }

    let kind: LiveWorkoutContext.Kind
    let title: String
    let activityType: HKWorkoutActivityType
    let locationType: HKWorkoutSessionLocationType

    private(set) var stage: Stage = .starting
    private(set) var workoutID = UUID()
    private(set) var sessionStart = Date()
    /// True when this workout runs a live Health session.
    private(set) var usesHealth = false
    /// A note for the current screen (a save to retry, a Health problem).
    private(set) var notice: String?
    /// The rating screen's starting value (the record's effort from heart
    /// rate, else the activity's typical effort).
    private(set) var suggestedEffort = 5
    /// True once the rating step is done but has a notice to show.
    private(set) var ratingSettled = false
    /// True once End finished the Health workout and Health saved it.
    private(set) var savedToHealth = false

    @ObservationIgnored private var summary: LiveSessionSummary?
    @ObservationIgnored private var ended: EndedLiveWorkout?
    @ObservationIgnored private let live = LiveWorkoutSessionService.shared
    @ObservationIgnored private let logger = Logger(subsystem: BuildConfig.loggingSubsystem, category: "watch-workout")

    init(kind: LiveWorkoutContext.Kind,
         title: String,
         activityType: HKWorkoutActivityType,
         locationType: HKWorkoutSessionLocationType) {
        self.kind = kind
        self.title = title
        self.activityType = activityType
        self.locationType = locationType
    }

    /// True while the live Health session for this workout runs.
    var isRecordingHealth: Bool { usesHealth && live.isActive }

    /// Discard is offered only while Health holds nothing for this workout.
    /// Once End finished it (and the save failed), or watchOS stopped it and
    /// Health saved (or is saving) what was collected, the workout is in
    /// Health and the phone counts its training load, so End is the way out.
    /// A workout without Health ignores the live workout, which is not its own.
    var canDiscard: Bool {
        LiveWorkoutOwnership.canDiscard(savedToHealth: savedToHealth,
                                        usesHealth: usesHealth,
                                        liveEnding: live.phase == .ending,
                                        pendingResultInHealth: live.pendingResultInHealth)
    }

    var isFailed: Bool {
        if case .failed = stage { return true }
        return false
    }

    /// Active seconds at `date`: the live builder's (pauses excluded) while
    /// Health records, frozen at the measured active time once the workout
    /// ended (End ran, or watchOS stopped it, including a result restored
    /// after a relaunch), else wall clock from the session start.
    func elapsed(at date: Date) -> TimeInterval {
        if isRecordingHealth { return live.elapsedTime(at: date) }
        return LiveSessionSummary.clockSeconds(ended: summary ?? (usesHealth ? live.pendingSummary : nil),
                                               sessionStart: sessionStart,
                                               at: date)
    }

    // MARK: - Start

    /// Seconds counted down before a fresh start.
    static let countdownSeconds = 3

    /// Counts down before a fresh start, with a tap each second and a start
    /// haptic at the end. Returns false when the screen closed meanwhile
    /// (Cancel), so nothing starts. A reopened workout attaches without it.
    func countdown(seconds: Int = WatchWorkoutFlow.countdownSeconds) async -> Bool {
        guard stage == .starting else { return true }
        for remaining in stride(from: seconds, to: 0, by: -1) {
            stage = .countdown(remaining)
            WKInterfaceDevice.current().play(.click)
            do {
                try await Task.sleep(for: .seconds(1))
            } catch {
                return false
            }
        }
        guard !Task.isCancelled else { return false }
        stage = .starting
        WKInterfaceDevice.current().play(.start)
        return true
    }

    /// Starts the live Health workout (when `withHealth`), then the typed
    /// session through `create`, which returns the workout's id (the lift's
    /// sessionID, else the ledger id to use at the end) and its start.
    func start(withHealth: Bool,
               modelContext: ModelContext,
               create: () throws -> (workoutID: UUID, start: Date)) async {
        guard stage == .starting || isFailed else { return }
        // A recovered workout that still records or waits for End keeps its
        // marker, so its own screen reopens once this one closes (this start
        // then fails, or runs without Health). With nothing to reopen the
        // marker is stale and is cleared, so a Cancel does not reopen this
        // screen and start again.
        if LiveWorkoutOwnership.startClearsRecoveryMarker(hasAttachableWorkout: live.hasAttachableWorkout) {
            live.markRecoveryHandled()
        }
        stage = .starting
        notice = nil
        usesHealth = false
        if withHealth {
            let auth = WatchHealthAuthorization.shared
            if auth.status == .unknown || auth.status == .notDetermined {
                await auth.requestIfNeeded()
            }
            let profile = WorkoutEffortService.forUser(modelContext: modelContext).heartRateProfile(asOf: Date())
            do {
                try await live.start(activityType: activityType, locationType: locationType, profile: profile)
                usesHealth = true
            } catch {
                logger.error("Live workout did not start: \(error.localizedDescription, privacy: .public)")
                stage = .failed(message: error.localizedDescription, canStartWithoutHealth: true)
                return
            }
        }
        do {
            let created = try create()
            workoutID = created.workoutID
            sessionStart = created.start
        } catch {
            if usesHealth {
                live.discard()
                usesHealth = false
            }
            logger.error("Workout session did not start: \(error.localizedDescription, privacy: .public)")
            stage = .failed(message: "Couldn't start. \(error.localizedDescription)", canStartWithoutHealth: false)
            return
        }
        if usesHealth { live.setContext(context) }
        announceStart()
        stage = .active
    }

    /// Reopens a workout watchOS kept running across a relaunch, or one that
    /// ended before it was saved (`LiveWorkoutSessionService.restorePendingResult`):
    /// End then saves the result measured before the relaunch. `workoutID`
    /// is the original one (the lift's sessionID, else the stored context's
    /// ledger id), so the ledger event and the phone's session keep it.
    func attach(workoutID: UUID, start: Date) {
        self.workoutID = workoutID
        sessionStart = start
        usesHealth = live.hasAttachableWorkout
        live.markRecoveryHandled()
        if usesHealth { live.setContext(context) }
        stage = .active
    }

    private var context: LiveWorkoutContext {
        LiveWorkoutContext(kind: kind, workoutID: workoutID, title: title, start: sessionStart)
    }

    // MARK: - Active

    func pause() { live.pause() }
    func resume() { live.resume() }

    // MARK: - End

    /// Ends the live workout (once), then writes the typed session through
    /// `save` with the summary and the watch's effort input. A failed save
    /// keeps the summary and returns to the workout with a notice, so End
    /// retries without losing what was measured.
    func end(modelContext: ModelContext, save: (LiveSessionSummary, SessionEffortInput) throws -> Void) async {
        guard stage == .active else { return }
        stage = .ending
        if summary == nil {
            let finished = usesHealth ? await live.end() : nil
            let endDate = Date()
            ended = finished
            savedToHealth = finished?.summary.hkWorkoutUUID != nil
            summary = finished?.summary ?? .wallClock(start: sessionStart, end: endDate)
            if finished?.healthError != nil {
                logger.error("Health did not save the workout; the session is saved on the watch")
            }
        }
        guard let summary else { return }
        do {
            try save(summary, SessionEffortInput.watch(summary, eventSourceID: workoutID))
        } catch {
            logger.error("Saving the workout failed: \(error.localizedDescription, privacy: .public)")
            notice = "Not saved yet. \(error.localizedDescription) Tap End to try again."
            WKInterfaceDevice.current().play(.failure)
            stage = .active
            return
        }
        releaseLiveWorkout()
        WatchConnectivityService.shared.sendGuaranteed(WatchConnectivityEvent(
            kind: .workoutEnded,
            payload: WorkoutSyncPayload.ended(type: syncType, template: title, sessionID: workoutID, summary: summary)
        ))
        WatchComplications.reloadAfterWorkout()
        WKInterfaceDevice.current().play(.success)
        notice = ended?.healthError == nil ? nil : "Health didn't save this workout. It's saved on your watch."
        suggestedEffort = Self.suggestedEffort(from: WorkoutEffortService.forUser(modelContext: modelContext)
            .liveRecord(forSessionRef: workoutID.uuidString)?.effortScore)
        stage = .rating
    }

    static func suggestedEffort(from score: Double?) -> Int {
        guard let score, score.isFinite else { return 5 }
        return min(10, max(1, Int(score.rounded())))
    }

    // MARK: - Rating

    /// Saves the 1-10 rating on the effort record and, related to the saved
    /// HKWorkout, in Health; nil skips. A result restored after a relaunch
    /// has only the workout's UUID, so the HKWorkout is looked up first.
    /// Problems are shown before closing.
    func rate(_ effort: Int?, modelContext: ModelContext) async {
        guard stage == .rating, !ratingSettled else { return }
        guard let effort else {
            stage = .finished
            return
        }
        let value = Double(min(10, max(1, effort)))
        let service = WorkoutEffortService.forUser(modelContext: modelContext)
        do {
            if let record = service.liveRecord(forSessionRef: workoutID.uuidString) {
                try service.setUserEffort(value, for: record)
            } else if let summary {
                // The session's own record was not written; keep the rating anyway.
                try service.record(WorkoutEffortService.SessionInput(
                    activity: effortActivity,
                    title: title,
                    origin: .watch,
                    start: sessionStart,
                    end: sessionStart.addingTimeInterval(TimeInterval(summary.durationMinutes) * 60),
                    sessionRef: workoutID.uuidString,
                    hkWorkoutUUID: summary.hkWorkoutUUID,
                    activeKcal: summary.activeKcal,
                    averageHR: summary.averageHR,
                    maxHR: summary.maxHR,
                    zoneSeconds: summary.zoneSeconds,
                    userEffort: value
                ))
            }
        } catch {
            logger.error("Saving the effort rating failed: \(error.localizedDescription, privacy: .public)")
            notice = "Your rating wasn't saved. \(error.localizedDescription)"
            WKInterfaceDevice.current().play(.failure)
            return
        }
        var workout = ended?.workout
        if workout == nil, let uuid = summary?.hkWorkoutUUID {
            do {
                workout = try await live.savedWorkout(id: uuid)
            } catch {
                logger.error("Looking up the saved workout failed: \(error.localizedDescription, privacy: .public)")
            }
            if workout == nil {
                notice = "Rating saved on your watch. The workout wasn't found in Health, so Health didn't get it."
                ratingSettled = true
                return
            }
        }
        if let workout {
            do {
                try await LiveHealthKitService.shared.saveEffortScore(value, relatedTo: workout)
            } catch {
                logger.error("Health did not take the effort rating: \(error.localizedDescription, privacy: .public)")
                notice = "Rating saved on your watch. Health didn't accept it."
                ratingSettled = true
                return
            }
        }
        WKInterfaceDevice.current().play(.success)
        stage = .finished
    }

    /// Closes the rating screen after its notice was shown.
    func finish() {
        stage = .finished
    }

    // MARK: - Discard

    /// Discards the workout after the user confirmed: nothing goes to Health
    /// and `remove` deletes the unfinished typed session. A failed removal
    /// keeps the workout open with a notice (End still saves it). Refused
    /// once Health holds the workout (`canDiscard`).
    func discard(remove: () throws -> Void) async {
        guard stage == .active, canDiscard else { return }
        if usesHealth { live.discard() }
        releaseLiveWorkout()
        do {
            try remove()
        } catch {
            logger.error("Discarding the session failed: \(error.localizedDescription, privacy: .public)")
            usesHealth = false
            notice = "Couldn't discard. \(error.localizedDescription)"
            WKInterfaceDevice.current().play(.failure)
            return
        }
        WatchConnectivityService.shared.sendGuaranteed(WatchConnectivityEvent(
            kind: .workoutEnded,
            payload: WorkoutSyncPayload.ended(type: syncType, template: title, sessionID: workoutID,
                                              summary: nil, discarded: true)
        ))
        stage = .finished
    }

    // MARK: - Helpers

    /// Clears the live workout's context, marker and waiting result after
    /// this screen saved or discarded its workout, unless the live workout
    /// is another screen's (this one ran without Health while a recovered
    /// workout still records or waits for End).
    private func releaseLiveWorkout() {
        guard LiveWorkoutOwnership.screenReleasesLiveWorkout(usesHealth: usesHealth,
                                                             hasAttachableWorkout: live.hasAttachableWorkout) else {
            logger.notice("Left the recovered workout's context for its own screen")
            return
        }
        live.clearContext()
    }

    private func announceStart() {
        WatchConnectivityService.shared.sendGuaranteed(WatchConnectivityEvent(
            kind: .workoutStarted,
            payload: WorkoutSyncPayload.started(type: syncType, template: title, sessionID: workoutID),
            timestamp: sessionStart
        ))
    }

    private var syncType: String {
        switch kind {
        case .lift: return "lift"
        case .basketball: return "basketball"
        case .swim: return "swim"
        case .custom: return "custom"
        }
    }

    private var effortActivity: WorkoutEffortActivity {
        switch kind {
        case .lift: return .lift
        case .basketball: return .basketball
        case .swim: return .swim
        case .custom: return .custom
        }
    }
}

#endif
