import Foundation
import SwiftData
import os

/// Manages user-defined activity templates and the sessions logged against them.
/// Mirrors the shape of LiftService/SwimService/BasketballService — start a
/// session, mutate it, end it. End writes a `WorkoutEvent` (source = .custom)
/// so streaks, master metric, and TrendAnalytics see custom activities the
/// same as the typed sessions.
@MainActor
final class CustomActivityService {
    private let modelContext: ModelContext
    private let timezone: TimeZone
    private let healthKit: HealthKitServiceProtocol?
    private let logger = Logger.app

    init(modelContext: ModelContext,
         timezone: TimeZone = TimeZone.current,
         healthKit: HealthKitServiceProtocol? = nil) {
        self.modelContext = modelContext
        self.timezone = timezone
        self.healthKit = healthKit
    }

    // MARK: - Templates

    /// All non-archived templates, oldest first by createdAt so the user-curated
    /// order is stable.
    func templates() -> [CustomActivityTemplate] {
        let descriptor = FetchDescriptor<CustomActivityTemplate>(
            sortBy: [SortDescriptor(\.createdAt, order: .forward)]
        )
        let all = modelContext.fetchOrEmpty(descriptor)
        return all.filter { !$0.archived }
    }

    @discardableResult
    func addTemplate(name: String,
                     systemImageName: String = "figure.run",
                     defaultDurationMinutes: Int = 30,
                     trackDistance: Bool = false,
                     notes: String? = nil) throws -> CustomActivityTemplate {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let template = CustomActivityTemplate(
            name: trimmed.isEmpty ? "Activity" : trimmed,
            systemImageName: systemImageName,
            defaultDurationMinutes: max(1, defaultDurationMinutes),
            trackDistance: trackDistance,
            notes: notes
        )
        modelContext.insert(template)
        try modelContext.save()
        return template
    }

    func archiveTemplate(_ template: CustomActivityTemplate) throws {
        template.archived = true
        try modelContext.save()
    }

    func updateTemplate(_ template: CustomActivityTemplate,
                        name: String,
                        systemImageName: String,
                        defaultDurationMinutes: Int,
                        trackDistance: Bool,
                        notes: String?) throws {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        template.name = trimmed.isEmpty ? template.name : trimmed
        template.systemImageName = systemImageName
        template.defaultDurationMinutes = max(1, defaultDurationMinutes)
        template.trackDistance = trackDistance
        template.notes = notes
        try modelContext.save()
    }

    /// The starter set: name, glyph, default minutes, tracks distance.
    private static let starters: [(String, String, Int, Bool)] = [
        ("Running",       "figure.run",                    30, true),
        ("Walking",       "figure.walk",                   30, true),
        ("HIIT",          "figure.highintensity.intervaltraining", 25, false),
        ("Yoga",          "figure.yoga",                   30, false),
        ("Cycling",       "figure.outdoor.cycle",          45, true),
        ("Hiking",        "figure.hiking",                 60, true)
    ]

    /// Seeds a small starter set for first-launch profiles. Idempotent: only
    /// runs when no templates exist yet. Names + glyphs picked to cover the
    /// common cases the wife test profile asked about (running, walking, HIIT,
    /// yoga) without forcing them on Clay's existing setup.
    func seedDefaultsIfNeeded() throws {
        let descriptor = FetchDescriptor<CustomActivityTemplate>()
        let count = modelContext.fetchCountOrZero(descriptor)
        guard count == 0 else { return }
        for (name, glyph, mins, distance) in Self.starters {
            modelContext.insert(CustomActivityTemplate(
                name: name,
                systemImageName: glyph,
                defaultDurationMinutes: mins,
                trackDistance: distance
            ))
        }
        try modelContext.save()
        logger.info("Seeded \(Self.starters.count, privacy: .public) default custom activity templates")
    }

    /// The user's "Seed starter set": adds each starter whose name (ignoring
    /// case) isn't among the non-archived activities, so it works after the
    /// user has added their own. Returns how many were added.
    /// - Throws: the SwiftData save error.
    @discardableResult
    func addMissingStarters() throws -> Int {
        let existing = Set(templates().map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        var added = 0
        for (name, glyph, mins, distance) in Self.starters where !existing.contains(name.lowercased()) {
            modelContext.insert(CustomActivityTemplate(
                name: name,
                systemImageName: glyph,
                defaultDurationMinutes: mins,
                trackDistance: distance
            ))
            added += 1
        }
        guard added > 0 else { return 0 }
        try modelContext.save()
        logger.info("Added \(added, privacy: .public) starter custom activity templates")
        return added
    }

    // MARK: - Sessions

    /// Starts or resumes today's unfinished session. Browsing back and starting
    /// again must not leave multiple active timers for the same activity.
    @discardableResult
    func startSession(for template: CustomActivityTemplate, at start: Date = Date()) throws -> CustomActivitySession {
        if let active = currentSession(for: template, asOf: start) { return active }
        let session = CustomActivitySession(
            date: start,
            templateName: template.name,
            durationMinutes: 0,
            distanceMeters: nil,
            intensity: nil,
            notes: nil
        )
        modelContext.insert(session)
        try modelContext.save()
        return session
    }

    /// Removes an unfinished session the user discarded (an explicit,
    /// confirmed user action). A finished session is never removed.
    /// Throws `SessionDiscardError.finished`, or the save error.
    func discardSession(_ session: CustomActivitySession) throws {
        guard session.durationMinutes == 0 else { throw SessionDiscardError.finished }
        let name = session.templateName
        modelContext.delete(session)
        try modelContext.save()
        logger.info("Discarded an unfinished \(name, privacy: .public) session at the user's request")
        #if os(iOS)
        WorkoutLiveActivityController.dismissAllSync()
        #endif
    }

    /// True when there's a session for `template` today with durationMinutes==0.
    func currentSession(for template: CustomActivityTemplate, asOf date: Date = Date()) -> CustomActivitySession? {
        let descriptor = FetchDescriptor<CustomActivitySession>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        let sessions = modelContext.fetchOrEmpty(descriptor)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        return sessions.first {
            $0.templateName == template.name
                && $0.durationMinutes == 0
                && cal.isDate($0.date, inSameDayAs: date)
        }
    }

    /// Closes the session and writes the workout ledger so streaks pick it up.
    /// `caloriesKcal` is the measured or estimated figure for the session row
    /// and the Health workout. With `effort` (the phone and watch end flows),
    /// the session's WorkoutEffortRecord is saved in the same transaction
    /// (linked through the event's `sourceID`, which the watch supplies), the
    /// user's rating goes to Health with the workout, and the returned task
    /// then stores the real average heart rate from Health in `avgHR`. The
    /// watch's live heart rate and HKWorkout UUID are stored directly. Tests
    /// await the task.
    @discardableResult
    func endSession(_ session: CustomActivitySession,
                    durationMinutes: Int,
                    distanceMeters: Double? = nil,
                    intensity: String? = nil,
                    avgHR: Int? = nil,
                    caloriesKcal: Double? = nil,
                    notes: String? = nil,
                    effort: SessionEffortInput? = nil) throws -> Task<Void, Never>? {
        // Duration is the persisted completion marker. Repeated taps / watch
        // delivery must not create another ledger entry or HealthKit workout.
        guard session.durationMinutes == 0 else { return nil }
        let sourceID = effort?.eventSourceID ?? UUID()
        let minutes = max(1, durationMinutes)
        let window = SessionEffortWindow(activity: .custom, title: session.templateName, start: session.date,
                                         end: session.date.addingTimeInterval(TimeInterval(minutes) * 60),
                                         sessionRef: sourceID.uuidString)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let recorder = SessionEffortRecorder(modelContext: modelContext, healthKit: healthKit, calendar: cal)
        // Save the session, credit, and history atomically. A failure restores
        // the unfinished session so the visible Retry can actually retry.
        do {
            try modelContext.transaction {
                session.durationMinutes = minutes
                session.distanceMeters = distanceMeters
                session.intensity = intensity
                session.avgHR = avgHR ?? effort?.measuredHeartRate?.averageBPM
                session.caloriesKcal = caloriesKcal
                session.notes = notes
                let day = cal.startOfDay(for: session.date)
                modelContext.insert(WorkoutEvent(date: day, completed: true, source: .custom, sourceID: sourceID,
                                                 hkWorkoutUUID: effort?.hkWorkoutUUID))
                let finishedAt = session.date.addingTimeInterval(TimeInterval(session.durationMinutes) * 60)
                modelContext.insert(CompletionHistory(domain: .workout, timestamp: finishedAt))
                if let effort { recorder.recordEnd(window, input: effort) }
            }
        } catch {
            modelContext.rollback()
            logger.error("Custom activity save failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
        logger.info("Ended custom activity \(session.templateName, privacy: .public) duration=\(session.durationMinutes, privacy: .public)")

        // Mirror the typed services: custom activities reach Apple Health as
        // real workouts (mapped by template name; "Running" → .running) so
        // rings, trends, and the Training-hub recaps see them.
        let end = session.date.addingTimeInterval(TimeInterval(session.durationMinutes * 60))
        SessionLifecycleService.shared.dispatchHealthKitWorkout(
            activityType: WorkoutMetrics.hkActivityType(forTemplateNamed: session.templateName),
            start: session.date,
            end: end,
            totalEnergyKcal: caloriesKcal,
            totalDistanceMeters: distanceMeters,
            userEffort: effort?.userEffort,
            healthKit: healthKit,
            modelContainer: modelContext.container
        )
        #if os(iOS)
        WorkoutLiveActivityController.dismissAllSync()
        #endif
        guard let effort else { return nil }
        return recorder.enrichLater(window, input: effort) { heartRate in
            if let average = heartRate.averageBPM { session.avgHR = average }
        }
    }
}
