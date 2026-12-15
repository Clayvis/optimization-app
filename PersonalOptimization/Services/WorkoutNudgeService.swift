import Foundation
import HealthKit
import UserNotifications
import os

/// Posts the alerts `WorkoutNudgePlan` decides on. Called from the Health
/// observer, so it also runs when Health wakes the app in the background.
/// Does nothing while the Workout detection switch in Settings is off or
/// notifications are not allowed.
@MainActor
enum WorkoutNudgeService {
    static let lastInProgressKey = "nudges.workout.lastInProgressAt"
    static let announcedKey = "nudges.workout.announcedWorkoutIDs"
    /// Announced workout ids remembered so a re-fired observer doesn't repeat one.
    private static let announcedMemory = 30
    /// How far back to look for a Health workout that ended in the window
    /// (a long workout can start well before the window does).
    private static let workoutLookbackHours: Double = 6

    private static var isTesting: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--ui-testing") || arguments.contains("--unit-testing")
    }

    /// After new exercise minutes arrive: alert if a workout seems under way
    /// and nothing is open in the app.
    static func checkInProgress(healthKit: any HealthKitServiceProtocol = LiveHealthKitService.shared,
                                defaults: UserDefaults = .standard,
                                now: Date = Date()) async {
        guard !isTesting, HabitReminderSettings.workoutDetectionEnabled(defaults) else { return }
        guard await notificationsAllowed() else { return }
        let recentStart = now.addingTimeInterval(-WorkoutNudgePlan.recentWindowMinutes * 60)
        let latestStart = now.addingTimeInterval(-WorkoutNudgePlan.latestWindowMinutes * 60)
        let recent = await exerciseMinutes(healthKit, from: recentStart, to: now)
        guard recent >= WorkoutNudgePlan.minimumRecentExerciseMinutes else { return }
        let latest = await exerciseMinutes(healthKit, from: latestStart, to: now)
        let lookback = now.addingTimeInterval(-workoutLookbackHours * 3600)
        let workouts: [HKWorkout]
        do {
            workouts = try await healthKit.fetchWorkouts(in: DateInterval(start: lookback, end: now))
        } catch {
            Logger.healthkit.warning("Workout nudge workout read failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        let inputs = WorkoutNudgePlan.InProgressInputs(
            now: now,
            enabled: true,
            recentExerciseMinutes: recent,
            latestExerciseMinutes: latest,
            workoutOpenInApp: WorkoutPresenceService.shared.isActive(at: now),
            healthWorkoutEndedInWindow: workouts.contains { $0.endDate >= recentStart },
            lastInProgressNudge: defaults.object(forKey: lastInProgressKey) as? Date
        )
        guard let nudge = WorkoutNudgePlan.inProgress(inputs) else { return }
        await NotificationService.shared.postNow(nudge)
        defaults.set(now, forKey: lastInProgressKey)
    }

    /// After Health workouts are imported: alert once for each one that just
    /// landed from the Watch or another app.
    static func checkLanded(_ workouts: [ImportedWorkout],
                            defaults: UserDefaults = .standard,
                            now: Date = Date()) async {
        guard !isTesting, HabitReminderSettings.workoutDetectionEnabled(defaults), !workouts.isEmpty else { return }
        let announcedIDs = defaults.stringArray(forKey: announcedKey) ?? []
        let landed = workouts.map {
            WorkoutNudgePlan.LandedWorkout(id: $0.hkUUID, title: $0.title, start: $0.start, end: $0.end,
                                           fromThisApp: $0.isFromOwnPhoneApp || $0.isFromOwnWatchApp)
        }
        let nudges = WorkoutNudgePlan.landed(landed, now: now, enabled: true,
                                             announced: Set(announcedIDs.compactMap(UUID.init(uuidString:))))
        guard !nudges.isEmpty, await notificationsAllowed() else { return }
        for nudge in nudges { await NotificationService.shared.postNow(nudge) }
        let posted = nudges.compactMap { $0.workoutID?.uuidString }
        defaults.set(Array((announcedIDs + posted).suffix(announcedMemory)), forKey: announcedKey)
    }

    /// Exercise minutes in the interval. Health answers "no data" for a window
    /// with nothing recorded; that is zero minutes, not a failure.
    private static func exerciseMinutes(_ healthKit: any HealthKitServiceProtocol,
                                        from start: Date, to end: Date) async -> Double {
        do {
            return try await healthKit.fetchSumQuantity(.appleExerciseTime, unit: .minute(),
                                                        in: DateInterval(start: start, end: end)) ?? 0
        } catch let error as HKError where error.code == .errorNoData {
            return 0
        } catch {
            Logger.healthkit.warning("Workout nudge exercise read failed: \(error.localizedDescription, privacy: .public)")
            return 0
        }
    }

    private static func notificationsAllowed() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }
}
