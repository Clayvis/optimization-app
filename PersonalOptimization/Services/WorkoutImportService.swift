import Foundation
import SwiftData
import HealthKit
import os

/// A workout observed from HealthKit (Apple Watch or a third-party app), reduced
/// to the fields the app needs to log it and score its effort. Value type so
/// the persistence logic is unit-testable without constructing HKWorkout
/// objects. The effort fields are nil (or empty) until
/// `WorkoutImportService.importHealthKitWorkouts` reads them from Health.
struct ImportedWorkout: Sendable, Equatable {
    let hkUUID: UUID
    let source: WorkoutEventSource
    let start: Date
    let end: Date
    let sourceBundleIdentifier: String?
    var activity: WorkoutEffortActivity
    var title: String
    var activeKcal: Double?
    var averageHR: Double?
    var maxHR: Double?
    var heartRateSamples: [TrainingLoad.HeartRateSample]
    var userEffort: Double?
    var estimatedEffort: Double?
    /// HKWorkout.duration (pauses excluded), from the workout's statistics.
    var activeDurationSeconds: Double?

    init(hkUUID: UUID, source: WorkoutEventSource, start: Date, end: Date,
         sourceBundleIdentifier: String? = nil,
         activity: WorkoutEffortActivity? = nil,
         title: String = "",
         activeKcal: Double? = nil,
         averageHR: Double? = nil,
         maxHR: Double? = nil,
         heartRateSamples: [TrainingLoad.HeartRateSample] = [],
         userEffort: Double? = nil,
         estimatedEffort: Double? = nil,
         activeDurationSeconds: Double? = nil) {
        self.hkUUID = hkUUID
        self.source = source
        self.start = start
        self.end = end
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.activity = activity ?? WorkoutEffortActivity(source)
        self.title = title
        self.activeKcal = activeKcal
        self.averageHR = averageHR
        self.maxHR = maxHR
        self.heartRateSamples = heartRateSamples
        self.userEffort = userEffort
        self.estimatedEffort = estimatedEffort
        self.activeDurationSeconds = activeDurationSeconds
    }

    /// This workout as an effort-record write from Health.
    var effortInput: WorkoutEffortService.SessionInput {
        WorkoutEffortService.SessionInput(activity: activity,
                                          title: title,
                                          origin: .healthImport,
                                          start: start,
                                          end: end,
                                          hkWorkoutUUID: hkUUID,
                                          activeKcal: activeKcal,
                                          averageHR: averageHR,
                                          maxHR: maxHR,
                                          heartRateSamples: heartRateSamples,
                                          userEffort: userEffort,
                                          estimatedEffort: estimatedEffort,
                                          activeDurationSeconds: activeDurationSeconds)
    }

    /// True for workouts this app's own Apple Watch app recorded. Their
    /// WorkoutEvent arrives with the watch session through CloudKit.
    var isFromOwnWatchApp: Bool {
        sourceBundleIdentifier == WorkoutImportService.ownWatchBundleIdentifier
    }

    /// True for workouts the iPhone app exported itself (the session already
    /// wrote its own rows).
    var isFromOwnPhoneApp: Bool {
        sourceBundleIdentifier == BuildConfig.bundlePrefix
    }
}

/// Imports workouts recorded outside the app (the Apple Watch Workout app,
/// Strava, Nike, etc.) into the app's ledger so the user does not have to open
/// the app and run a manual timer to get credit. This closes the "the app does
/// not realize I am working out" gap. Every imported workout also gets a
/// WorkoutEffortRecord (duration, energy, heart rate, zones, Apple effort
/// scores) so its training load counts.
///
/// Append-only and idempotent: every imported workout is deduped by its
/// HealthKit UUID, so re-firing the observer, or importing a workout this app
/// itself wrote to Health, never double-counts. Workouts from this app's own
/// watch app never create a WorkoutEvent here (the watch's own event arrives
/// by CloudKit); their effort record is enriched and deduped by UUID instead.
/// Never deletes (retention).
@MainActor
final class WorkoutImportService {
    nonisolated static let ownWatchBundleIdentifier = "\(BuildConfig.bundlePrefix).watchkitapp"

    private let modelContext: ModelContext
    private let calendar: Calendar
    private let logger = Logger.healthkit

    init(modelContext: ModelContext, calendar: Calendar) {
        self.modelContext = modelContext
        self.calendar = calendar
    }

    /// Builds the service with the user's timezone calendar so the day key
    /// matches every other workout-logging path.
    static func forUser(modelContext: ModelContext) -> WorkoutImportService {
        WorkoutImportService(
            modelContext: modelContext,
            calendar: UserCalendar.current(modelContext: modelContext)
        )
    }

    /// Reads each workout's statistics, heart rate and Apple effort scores from
    /// Health (only the effort scores once heart rate is stored and while the
    /// user's own rating is missing; nothing once both are stored), then
    /// imports them. A failed read keeps whatever was read; the workout still
    /// earns credit. Returns the number of new WorkoutEvents.
    /// - Throws: SwiftData fetch or save errors from `importWorkouts`.
    @discardableResult
    func importHealthKitWorkouts(_ workouts: [HKWorkout],
                                 healthKit: any HealthKitServiceProtocol) async throws -> Int {
        let effort = WorkoutEffortService(modelContext: modelContext, calendar: calendar)
        let dateOfBirth = await effort.resolveDateOfBirth(healthKit: healthKit)
        var values: [ImportedWorkout] = []
        for workout in workouts {
            guard var value = ImportedWorkout(hkWorkout: workout) else { continue }
            if !value.isFromOwnPhoneApp {
                switch effort.healthRead(forHealthKitUUID: value.hkUUID) {
                case .everything: value = await enrich(value, from: workout, healthKit: healthKit)
                case .effortScores: value = await readEffortScores(value, from: workout, healthKit: healthKit)
                case .nothing: break
                }
            }
            values.append(value)
        }
        return try importWorkouts(values, dateOfBirth: dateOfBirth)
    }

    /// Insert a WorkoutEvent (and a CompletionHistory row) for each imported
    /// workout that is not already present, deduped by HealthKit UUID, and
    /// write or refresh its effort record; then reconcile duplicate effort
    /// records. Returns the number of newly imported workouts (WorkoutEvents).
    /// - Throws: SwiftData fetch or save errors.
    @discardableResult
    func importWorkouts(_ workouts: [ImportedWorkout], dateOfBirth: Date? = nil) throws -> Int {
        let effort = WorkoutEffortService(modelContext: modelContext, calendar: calendar)
        var imported = 0
        var effortWrites = 0
        // Dedupe within the batch too: a predicate fetch may not see rows
        // inserted-but-not-yet-saved earlier in this same loop.
        var seen = Set<UUID>()
        for workout in workouts {
            guard workout.end > workout.start else { continue }
            // The phone's own exports: the in-app session writes its own
            // event (and effort record) before the Health export.
            if workout.isFromOwnPhoneApp { continue }
            let uuid = workout.hkUUID
            if seen.contains(uuid) { continue }
            seen.insert(uuid)

            try effort.recordHealthImport(workout.effortInput, dateOfBirth: dateOfBirth, saving: false)
            effortWrites += 1

            // The watch app's own WorkoutEvent arrives by CloudKit; a second
            // event here would count the workout twice.
            if workout.isFromOwnWatchApp { continue }
            let existing = try modelContext.fetch(
                FetchDescriptor<WorkoutEvent>(predicate: #Predicate<WorkoutEvent> { $0.hkWorkoutUUID == uuid })
            ).first
            if existing != nil { continue }

            let day = calendar.startOfDay(for: workout.start)
            let event = WorkoutEvent(
                date: day,
                completed: true,
                source: workout.source,
                hkWorkoutUUID: workout.hkUUID
            )
            modelContext.insert(event)
            modelContext.insert(CompletionHistory(domain: .workout, timestamp: workout.end))
            imported += 1
        }
        if effortWrites > 0 {
            try effort.reconcile(saving: false)
        }
        if (imported > 0 || effortWrites > 0) && modelContext.hasChanges {
            try modelContext.save()
        }
        if imported > 0 {
            logger.info("Imported \(imported, privacy: .public) HealthKit workout(s) into the ledger.")
        }
        return imported
    }

    /// Fills the workout's statistics, heart-rate readings and effort scores.
    /// Each read is independent: a failure is logged and the rest still land.
    private func enrich(_ value: ImportedWorkout,
                        from workout: HKWorkout,
                        healthKit: any HealthKitServiceProtocol) async -> ImportedWorkout {
        var result = value
        do {
            let statistics = try await healthKit.workoutStatistics(for: workout)
            result.activeDurationSeconds = statistics.durationSeconds > 0 ? statistics.durationSeconds : nil
            result.activeKcal = statistics.activeKcal ?? result.activeKcal
            result.averageHR = statistics.averageHR ?? result.averageHR
            result.maxHR = statistics.maxHR ?? result.maxHR
        } catch {
            logger.warning("Workout statistics read failed: \(error.localizedDescription, privacy: .public)")
        }
        do {
            let heartRate = try await healthKit.heartRateSummary(in: DateInterval(start: value.start, end: value.end))
            result.heartRateSamples = heartRate.samples
            result.averageHR = result.averageHR ?? heartRate.average
            result.maxHR = result.maxHR ?? heartRate.maximum
        } catch {
            logger.warning("Workout heart-rate read failed: \(error.localizedDescription, privacy: .public)")
        }
        return await readEffortScores(result, from: workout, healthKit: healthKit)
    }

    /// Reads only Apple's effort scores (the user's rating and the estimate).
    private func readEffortScores(_ value: ImportedWorkout,
                                  from workout: HKWorkout,
                                  healthKit: any HealthKitServiceProtocol) async -> ImportedWorkout {
        var result = value
        do {
            let scores = try await healthKit.effortScores(for: workout)
            result.userEffort = scores.user ?? result.userEffort
            result.estimatedEffort = scores.estimated ?? result.estimatedEffort
        } catch {
            logger.warning("Workout effort read failed: \(error.localizedDescription, privacy: .public)")
        }
        return result
    }
}

extension ImportedWorkout {
    /// Map a HealthKit workout to the app's import value. Returns nil for a
    /// zero- or negative-length sample (defensive). Reads only stable,
    /// non-deprecated HKWorkout properties.
    init?(hkWorkout: HKWorkout) {
        guard hkWorkout.endDate > hkWorkout.startDate else { return nil }
        self.init(
            hkUUID: hkWorkout.uuid,
            source: WorkoutEventSource.from(hkWorkout.workoutActivityType),
            start: hkWorkout.startDate,
            end: hkWorkout.endDate,
            sourceBundleIdentifier: hkWorkout.sourceRevision.source.bundleIdentifier,
            activity: WorkoutEffortActivity.from(hkWorkout.workoutActivityType),
            title: WorkoutEffortActivity.title(for: hkWorkout.workoutActivityType)
        )
    }
}

extension WorkoutEffortActivity {
    /// The effort activity for a ledger source (non-workout sources read as other).
    init(_ source: WorkoutEventSource) {
        switch source {
        case .lift: self = .lift
        case .basketball: self = .basketball
        case .swim: self = .swim
        case .custom: self = .custom
        case .manualSkip, .sickDay, .travel, .freeze: self = .other
        }
    }

    /// Effort activity for a HealthKit workout type: strength work is lift,
    /// sustained cardio is cardio, anything else is other.
    static func from(_ activityType: HKWorkoutActivityType) -> WorkoutEffortActivity {
        switch activityType {
        case .traditionalStrengthTraining, .functionalStrengthTraining, .crossTraining:
            return .lift
        case .basketball:
            return .basketball
        case .swimming, .waterFitness:
            return .swim
        case .running, .walking, .cycling, .rowing, .elliptical, .stairClimbing, .stairs, .hiking,
             .highIntensityIntervalTraining, .mixedCardio, .jumpRope, .crossCountrySkiing,
             .handCycling, .paddleSports, .stepTraining:
            return .cardio
        default:
            return .other
        }
    }

    /// Plain title for an imported workout.
    static func title(for activityType: HKWorkoutActivityType) -> String {
        switch activityType {
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "Strength training"
        case .crossTraining: return "Cross training"
        case .basketball: return "Basketball"
        case .swimming: return "Swim"
        case .waterFitness: return "Water fitness"
        case .running: return "Run"
        case .walking: return "Walk"
        case .cycling: return "Ride"
        case .rowing: return "Row"
        case .hiking: return "Hike"
        case .highIntensityIntervalTraining: return "HIIT"
        case .yoga: return "Yoga"
        case .elliptical: return "Elliptical"
        case .stairClimbing, .stairs: return "Stairs"
        default: return "Workout"
        }
    }
}

extension WorkoutEventSource {
    /// Map a HealthKit activity type onto the app's coarse workout sources.
    /// Unmapped activities fall back to `.custom`, which the app already uses
    /// for user-defined activities (running, HIIT, yoga, etc.).
    static func from(_ activityType: HKWorkoutActivityType) -> WorkoutEventSource {
        switch activityType {
        case .traditionalStrengthTraining, .functionalStrengthTraining, .crossTraining:
            return .lift
        case .basketball:
            return .basketball
        case .swimming, .waterFitness:
            return .swim
        default:
            return .custom
        }
    }
}
