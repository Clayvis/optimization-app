import Foundation
import os

/// iPhone side of "Still working out?": a workout started on this iPhone
/// (Lift, Swim, Basketball or an activity) that is still open about two
/// hours after it began gets a notification with Keep going and Finish it.
/// The app may be closed by then, so the questions are scheduled ahead when
/// the workout starts: a short chain (two hours in, then 30, 60 and 120
/// minutes later) so an ignored question is asked again a few times, more
/// rarely each time. Keep going moves the chain later; ending the workout
/// cancels it. Finish it opens Train, where the In progress banner finishes
/// the workout (and its saved length is capped by `SessionElapsed`).
///
/// A workout recorded by the Watch app is asked about on the Watch
/// (`ForgottenWorkoutMonitor`, which also reads heart rate), so this only
/// covers workouts started here. Driven by `WorkoutPresenceService`.
@MainActor
enum ForgottenWorkoutReminder {
    static let identifierPrefix = "workout.forgotten.phone."
    static let category = "workout.forgotten"
    static let keepAction = "workout.forgotten.keep"
    static let finishAction = "workout.forgotten.finish"
    static let route = "train"
    /// Questions scheduled at once.
    static let chainLength = 4

    static let startKey = "forgottenWorkout.start"
    static let titleKey = "forgottenWorkout.title"
    static let countKey = "forgottenWorkout.promptCount"
    static let lastFireKey = "forgottenWorkout.lastFire"

    private static var isTesting: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        return arguments.contains("--ui-testing") || arguments.contains("--unit-testing")
    }

    struct Question: Equatable, Sendable {
        let identifier: String
        let fireDate: Date
        let title: String
        let body: String
    }

    // MARK: - Plan (pure)

    /// When to ask. Before any Keep going the chain starts at the time limit
    /// (or a minute from now when that already passed); after `promptCount`
    /// Keep goings it starts one backoff from now. Later questions follow at
    /// growing gaps.
    static func fireDates(start: Date, now: Date, promptCount: Int, plannedMinutes: Int? = nil) -> [Date] {
        let first: Date
        if promptCount == 0 {
            let limit = start.addingTimeInterval(ForgottenWorkoutCheck.longRunningLimit(plannedMinutes: plannedMinutes) * 60)
            first = max(limit, now.addingTimeInterval(60))
        } else {
            first = now.addingTimeInterval(ForgottenWorkoutCheck.backoffMinutes(afterPrompts: promptCount) * 60)
        }
        var dates = [first]
        var count = promptCount + 1
        while dates.count < chainLength, let last = dates.last {
            dates.append(last.addingTimeInterval(ForgottenWorkoutCheck.backoffMinutes(afterPrompts: count) * 60))
            count += 1
        }
        return dates
    }

    static func questions(workoutTitle: String, start: Date, now: Date, promptCount: Int,
                          plannedMinutes: Int? = nil, pirate: Bool) -> [Question] {
        fireDates(start: start, now: now, promptCount: promptCount, plannedMinutes: plannedMinutes)
            .enumerated().map { index, date in
                let minutes = Int(date.timeIntervalSince(start) / 60)
                let prompt = ForgottenWorkoutCheck.prompt(reason: .longRunning, workoutTitle: workoutTitle,
                                                          elapsedMinutes: minutes, pirate: pirate)
                return Question(identifier: "\(identifierPrefix)\(index)", fireDate: date,
                                title: prompt.title, body: prompt.body)
            }
    }

    // MARK: - Live

    /// A workout started (or reopened) on this iPhone. Reopening the same
    /// workout leaves its scheduled questions alone. Returns what was scheduled.
    @discardableResult
    static func workoutStarted(title: String, start: Date, now: Date = Date(),
                               service: NotificationService = .shared,
                               defaults: UserDefaults = .standard) -> [Question] {
        guard !isTesting || service !== NotificationService.shared else { return [] }
        let sameWorkout = (defaults.object(forKey: startKey) as? Date) == start
            && defaults.string(forKey: titleKey) == title
        if sameWorkout, let lastFire = defaults.object(forKey: lastFireKey) as? Date, lastFire > now { return [] }
        let count = sameWorkout ? defaults.integer(forKey: countKey) : 0
        defaults.set(start, forKey: startKey)
        defaults.set(title, forKey: titleKey)
        defaults.set(count, forKey: countKey)
        return schedule(title: title, start: start, now: now, promptCount: count, service: service, defaults: defaults)
    }

    /// Keep going: asks again later, more rarely. Nothing when no workout
    /// started here is open (a question tapped after the workout ended).
    @discardableResult
    static func keepGoing(now: Date = Date(),
                          service: NotificationService = .shared,
                          defaults: UserDefaults = .standard) -> [Question] {
        guard let start = defaults.object(forKey: startKey) as? Date,
              let title = defaults.string(forKey: titleKey) else { return [] }
        let count = defaults.integer(forKey: countKey) + 1
        defaults.set(count, forKey: countKey)
        return schedule(title: title, start: start, now: now, promptCount: count, service: service, defaults: defaults)
    }

    /// The workout ended or was discarded.
    static func workoutEnded(service: NotificationService = .shared,
                             defaults: UserDefaults = .standard) {
        guard !isTesting || service !== NotificationService.shared else { return }
        let hadWorkout = defaults.object(forKey: startKey) != nil
        defaults.removeObject(forKey: startKey)
        defaults.removeObject(forKey: titleKey)
        defaults.removeObject(forKey: countKey)
        defaults.removeObject(forKey: lastFireKey)
        guard hadWorkout else { return }
        service.cancelForgottenWorkoutQuestions(identifiers: allIdentifiers)
    }

    static var allIdentifiers: [String] {
        (0..<chainLength).map { "\(identifierPrefix)\($0)" }
    }

    private static func schedule(title: String, start: Date, now: Date, promptCount: Int,
                                 service: NotificationService, defaults: UserDefaults) -> [Question] {
        let planned = questions(workoutTitle: title, start: start, now: now, promptCount: promptCount,
                                pirate: GrandLineSkin.isActive)
        defaults.set(planned.last?.fireDate, forKey: lastFireKey)
        let identifiers = allIdentifiers
        Task { await service.replaceForgottenWorkoutQuestions(planned, removing: identifiers) }
        return planned
    }
}
