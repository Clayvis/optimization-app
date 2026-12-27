import Foundation
import HealthKit
import Observation
import UserNotifications
import WatchKit
import os

#if os(watchOS)

/// Watches the running workout for signs it was forgotten (Watch off the
/// wrist, a long pause, heart rate back near resting, or about two hours
/// gone) and asks "Still working out?" with End and Keep going. The rules are
/// `ForgottenWorkoutCheck`; this keeps the live readings and shows the
/// question three ways: a haptic, an alert on the workout screen
/// (`WorkoutControls`), and a notification for when the screen is off or the
/// app is in the background.
///
/// Fed by `LiveWorkoutSessionService` (start, recovery, readings, pause and
/// resume, teardown). Checks once a minute while a workout runs, because an
/// off-wrist Watch sends no readings that could trigger a check.
@Observable
@MainActor
final class ForgottenWorkoutMonitor {
    static let shared = ForgottenWorkoutMonitor()

    nonisolated static let category = "workout.forgotten"
    nonisolated static let endAction = "workout.forgotten.end"
    nonisolated static let keepAction = "workout.forgotten.keep"
    nonisolated static let requestID = "workout.forgotten.prompt"

    /// The question on the workout screen, nil when none is showing.
    private(set) var prompt: ForgottenWorkoutCheck.Prompt?
    /// End was chosen from the notification; the workout screen ends the
    /// workout (and saves it) and calls `consumeEndRequest`.
    private(set) var endRequested = false

    @ObservationIgnored private var signals = ForgottenWorkoutCheck.Signals()
    @ObservationIgnored private var start: Date?
    @ObservationIgnored private var activityType: HKWorkoutActivityType = .other
    @ObservationIgnored private var restingHR: Double = 60
    @ObservationIgnored private var maxHR: Double = 190
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var askedForNotifications = false
    @ObservationIgnored private let logger = Logger(subsystem: BuildConfig.loggingSubsystem, category: "forgotten-workout")

    /// How often the running workout is checked.
    nonisolated static let checkInterval: Duration = .seconds(60)

    /// A workout started or was recovered after a relaunch.
    func begin(start: Date, activityType: HKWorkoutActivityType, profile: TrainingLoad.HeartRateProfile) {
        stop()
        self.start = start
        self.activityType = activityType
        restingHR = profile.restingHR
        maxHR = profile.maxHR
        signals = ForgottenWorkoutCheck.Signals()
        requestNotificationAccessOnce()
        loop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: Self.checkInterval)
                } catch {
                    return
                }
                self?.evaluate()
            }
        }
    }

    func heartRate(_ sample: TrainingLoad.HeartRateSample) {
        guard start != nil else { return }
        signals.addHeartRate(sample)
    }

    func energyTotal(_ kcal: Double, at date: Date = Date()) {
        guard start != nil else { return }
        signals.addEnergyTotal(kcal, at: date)
    }

    func paused(at date: Date) {
        signals.pause(at: date)
    }

    func resumed(at date: Date) {
        signals.resume(at: date)
    }

    /// Asks when a signal fires and no question is already showing.
    func evaluate(now: Date = Date()) {
        guard let start, prompt == nil, !endRequested else { return }
        let inputs = signals.inputs(now: now, start: start, plannedMinutes: nil,
                                    isCalmActivity: isCalm, restingHR: restingHR, maxHR: maxHR)
        guard let reason = ForgottenWorkoutCheck.evaluate(inputs) else { return }
        let minutes = Int(now.timeIntervalSince(start) / 60)
        let question = ForgottenWorkoutCheck.prompt(reason: reason, workoutTitle: workoutTitle,
                                                    elapsedMinutes: minutes, pirate: GrandLineSkin.isActive)
        signals.prompted(at: now)
        prompt = question
        WKInterfaceDevice.current().play(.notification)
        post(question)
        logger.notice("Asked whether the workout is over reason=\(reason.rawValue, privacy: .public) minutes=\(minutes, privacy: .public)")
    }

    /// Keep going: the question closes and the next one waits longer.
    func keepGoing(now: Date = Date()) {
        guard start != nil else { return }
        signals.prompted(at: now)
        prompt = nil
        removeNotification()
    }

    /// End from the notification (or the alert): the workout screen ends it.
    func requestEnd() {
        guard start != nil else { return }
        prompt = nil
        endRequested = true
        removeNotification()
    }

    func consumeEndRequest() {
        endRequested = false
    }

    /// The workout ended, was discarded or stopped: nothing more to ask.
    func stop() {
        loop?.cancel()
        loop = nil
        start = nil
        prompt = nil
        endRequested = false
        signals = ForgottenWorkoutCheck.Signals()
        removeNotification()
    }

    // MARK: - Helpers

    private var workoutTitle: String {
        let title = LiveWorkoutSessionService.shared.context?.title ?? ""
        return title.isEmpty ? String(localized: "Your workout") : title
    }

    private var isCalm: Bool {
        switch activityType {
        case .yoga, .mindAndBody, .flexibility, .cooldown, .preparationAndRecovery, .pilates, .taiChi:
            return true
        default:
            return ForgottenWorkoutCheck.isCalmActivity(named: workoutTitle)
        }
    }

    private func requestNotificationAccessOnce() {
        guard !askedForNotifications else { return }
        askedForNotifications = true
        Task {
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            } catch {
                logger.warning("Notification access request failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func post(_ question: ForgottenWorkoutCheck.Prompt) {
        let title = question.title
        let body = question.body
        let logger = self.logger
        Task {
            do {
                try await Self.deliver(title: title, body: body)
            } catch {
                logger.warning("Still-working-out notification failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Builds and adds the request outside the main actor, so the
    /// non-Sendable request never crosses an isolation boundary (Swift 6
    /// region checks, the same reason the iPhone builds its requests
    /// nonisolated).
    nonisolated private static func deliver(title: String, body: String) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.categoryIdentifier = category
        content.sound = .default
        let request = UNNotificationRequest(identifier: requestID, content: content, trigger: nil)
        try await UNUserNotificationCenter.current().add(request)
    }

    private func removeNotification() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.requestID])
        center.removeDeliveredNotifications(withIdentifiers: [Self.requestID])
    }

    /// End opens the app so the workout screen can save the workout; Keep
    /// going answers in the background.
    static func notificationCategory() -> UNNotificationCategory {
        let end = UNNotificationAction(identifier: endAction, title: String(localized: "End workout"),
                                       options: [.foreground])
        let keep = UNNotificationAction(identifier: keepAction, title: String(localized: "Keep going"), options: [])
        return UNNotificationCategory(identifier: category, actions: [end, keep], intentIdentifiers: [], options: [])
    }
}

#endif
