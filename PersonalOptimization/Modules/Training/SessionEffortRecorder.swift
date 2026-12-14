import Foundation
import SwiftData
import os

/// What an end flow knows about a session's effort besides its window: the
/// user's optional rating and the energy Health measured. The watch also
/// knows the heart rate it measured live and the HKWorkout it saved.
struct SessionEffortInput: Sendable, Equatable {
    /// The user's 1-10 rating; nil when the rating was skipped.
    var userEffort: Double?
    /// Active energy Health measured for the session. Nil when only the MET
    /// estimate exists: an estimate is never stored as measured energy.
    var measuredKcal: Double?
    var origin: WorkoutEffortOrigin
    /// Average and max heart rate and zone time measured during the session
    /// (the watch's live workout). Nil on the phone, which reads Health after.
    var measuredHeartRate: SessionHeartRate?
    /// The HKWorkout this session saved (the watch's live workout). Stored on
    /// the record and the ledger event so Health imports dedupe against it.
    var hkWorkoutUUID: UUID?
    /// Id for the ledger event (and so the record's `sessionRef`) of a swim,
    /// basketball or custom session, so the caller can find the record later
    /// (the watch's effort screen). Nil makes a new one. Lifts always use
    /// `LiftSession.sessionID`.
    var eventSourceID: UUID?

    init(userEffort: Double? = nil,
         measuredKcal: Double? = nil,
         origin: WorkoutEffortOrigin = .phone,
         measuredHeartRate: SessionHeartRate? = nil,
         hkWorkoutUUID: UUID? = nil,
         eventSourceID: UUID? = nil) {
        self.userEffort = userEffort
        self.measuredKcal = measuredKcal
        self.origin = origin
        self.measuredHeartRate = measuredHeartRate
        self.hkWorkoutUUID = hkWorkoutUUID
        self.eventSourceID = eventSourceID
    }

    /// The watch's input for a finished live workout: measured energy, heart
    /// rate and zones, and the saved HKWorkout. The rating comes later from
    /// the effort screen.
    static func watch(_ summary: LiveSessionSummary, eventSourceID: UUID? = nil) -> SessionEffortInput {
        SessionEffortInput(userEffort: nil,
                           measuredKcal: summary.activeKcal,
                           origin: .watch,
                           measuredHeartRate: summary.hasHeartRate
                               ? SessionHeartRate(averageHR: summary.averageHR, maxHR: summary.maxHR,
                                                  zoneSeconds: summary.zoneSeconds)
                               : nil,
                           hkWorkoutUUID: summary.hkWorkoutUUID,
                           eventSourceID: eventSourceID)
    }
}

/// The session an effort record belongs to.
struct SessionEffortWindow: Sendable, Equatable {
    var activity: WorkoutEffortActivity
    var title: String
    var start: Date
    var end: Date
    /// LiftSession.sessionID or WorkoutEvent.sourceID as a string.
    var sessionRef: String
}

/// Heart rate Health had for a session, as applied to its effort record.
struct SessionHeartRate: Sendable, Equatable {
    var averageHR: Double?
    var maxHR: Double?
    var zoneSeconds: [Double]

    /// Whole beats per minute for the session row's `avgHR`.
    var averageBPM: Int? { TrainingLoadPresentation.beatsPerMinute(averageHR) }
    var maxBPM: Int? { TrainingLoadPresentation.beatsPerMinute(maxHR) }
}

/// Writes the WorkoutEffortRecord for a session ended in the app, in two
/// steps so ending a session never waits on Health:
/// 1. `recordEnd` runs inside the session's own save: duration, the user's
///    rating and measured energy. The load starts from the rating, else the
///    activity default.
/// 2. `applyHeartRate` runs afterwards: average and max heart rate and zone
///    time from the readings Health has for the window, which also refine the
///    load when the user skipped the rating.
///
/// The record's `hkWorkoutUUID` stays nil for phone sessions: the Health
/// workout the phone writes is this app's own export (imports skip it), and a
/// UUID would stop the record from merging with the same workout recorded in
/// Apple's Workout app.
@MainActor
struct SessionEffortRecorder {
    private let modelContext: ModelContext
    private let healthKit: (any HealthKitServiceProtocol)?
    private let effort: WorkoutEffortService
    private let logger = Logger.healthkit

    init(modelContext: ModelContext,
         healthKit: (any HealthKitServiceProtocol)?,
         calendar: Calendar? = nil) {
        self.modelContext = modelContext
        self.healthKit = healthKit
        self.effort = WorkoutEffortService(modelContext: modelContext,
                                           calendar: calendar ?? UserCalendar.current(modelContext: modelContext))
    }

    /// Creates or updates the session's record without saving; the caller
    /// saves it with the session. Returns nil (and logs) for an empty window,
    /// which has no load to record.
    @discardableResult
    func recordEnd(_ window: SessionEffortWindow, input: SessionEffortInput) -> WorkoutEffortRecord? {
        guard window.end > window.start else {
            logger.warning("Skipped the effort record for a session with no duration")
            return nil
        }
        do {
            return try effort.record(sessionInput(window, input: input), saving: false)
        } catch {
            logger.error("Effort record failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Reads the session's heart rate from Health and applies it to the
    /// record (average, max, zones, and the load when there is no rating).
    /// Does not save; the caller saves with the session's own fields. Returns
    /// nil when Health has no readings for the window or the read fails
    /// (logged): the record keeps what it had.
    func applyHeartRate(_ window: SessionEffortWindow, input: SessionEffortInput) async -> SessionHeartRate? {
        guard let healthKit, window.end > window.start else { return nil }
        let summary: HeartRateSummary
        do {
            summary = try await healthKit.heartRateSummary(in: DateInterval(start: window.start, end: window.end))
        } catch {
            logger.info("No session heart rate from Health: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        guard summary.average != nil || summary.maximum != nil || !summary.samples.isEmpty else { return nil }
        let dateOfBirth = await effort.resolveDateOfBirth(healthKit: healthKit)
        var measured = sessionInput(window, input: input)
        measured.averageHR = summary.average
        measured.maxHR = summary.maximum
        measured.heartRateSamples = summary.samples
        do {
            let record = try effort.record(measured, dateOfBirth: dateOfBirth, saving: false)
            return SessionHeartRate(averageHR: record.avgHR, maxHR: record.maxHR, zoneSeconds: record.zoneSeconds)
        } catch {
            logger.error("Effort heart-rate update failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Runs `applyHeartRate`, lets the caller copy the result onto its session
    /// row, then saves. Failures are logged: the session and its record were
    /// already saved without heart rate.
    func enrichLater(_ window: SessionEffortWindow,
                     input: SessionEffortInput,
                     applyToSession: @escaping @MainActor (SessionHeartRate) -> Void) -> Task<Void, Never> {
        let recorder = self
        return Task { @MainActor in
            guard let heartRate = await recorder.applyHeartRate(window, input: input) else { return }
            applyToSession(heartRate)
            recorder.save()
        }
    }

    private func save() {
        guard modelContext.hasChanges else { return }
        do {
            try modelContext.save()
        } catch {
            logger.error("Saving session heart rate failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func sessionInput(_ window: SessionEffortWindow, input: SessionEffortInput) -> WorkoutEffortService.SessionInput {
        let measured = input.measuredHeartRate
        let zones = measured?.zoneSeconds ?? []
        return WorkoutEffortService.SessionInput(activity: window.activity,
                                                 title: window.title,
                                                 origin: input.origin,
                                                 start: window.start,
                                                 end: window.end,
                                                 sessionRef: window.sessionRef,
                                                 hkWorkoutUUID: input.hkWorkoutUUID,
                                                 activeKcal: input.measuredKcal,
                                                 averageHR: measured?.averageHR,
                                                 maxHR: measured?.maxHR,
                                                 zoneSeconds: zones.contains(where: { $0 > 0 }) ? zones : nil,
                                                 userEffort: input.userEffort)
    }
}
