import Foundation
import Observation

/// Lightweight, privacy-safe presence signal for an in-progress workout.
/// The paired Watch sends start/end events immediately and queues a second
/// copy that arrives even when the phone app was closed; persistence keeps
/// the phone aware across a foreground transition without storing workout
/// detail. Events carry the watch workout's session id, so a start that
/// arrives after its own end (the queued copy) is ignored.
@MainActor
@Observable
final class WorkoutPresenceService {
    static let shared = WorkoutPresenceService()

    private(set) var isActive = false
    private(set) var workoutType: String?
    private(set) var startedAt: Date?
    /// The watch workout's session id, nil for phone sessions and older watch builds.
    private(set) var sessionID: String?

    private let defaults: UserDefaults
    private let activeKey = "workoutPresence.active"
    private let typeKey = "workoutPresence.type"
    private let startKey = "workoutPresence.startedAt"
    private let sessionKey = "workoutPresence.sessionID"
    private let endedKey = "workoutPresence.endedSessionIDs"
    private let staleAfter: TimeInterval = 6 * 60 * 60
    /// Ended session ids remembered so a late start is ignored.
    private let endedMemory = 20

    /// Only the app's shared instance schedules "Still working out?"
    /// questions; test instances with their own defaults don't.
    private let schedulesForgottenWorkoutQuestions: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.schedulesForgottenWorkoutQuestions = defaults === UserDefaults.standard
        let savedStart = defaults.object(forKey: startKey) as? Date
        if defaults.bool(forKey: activeKey),
           let savedStart,
           savedStart <= Date(),
           Date().timeIntervalSince(savedStart) < staleAfter {
            isActive = true
            workoutType = defaults.string(forKey: typeKey)
            startedAt = savedStart
            sessionID = defaults.string(forKey: sessionKey)
        } else {
            clear()
        }
    }

    func handle(_ event: WatchConnectivityEvent, now: Date = Date()) {
        let id = WorkoutSyncPayload.sessionID(in: event.payload)
        switch event.kind {
        case .workoutStarted:
            // The queued copy of a start can arrive after the workout ended.
            if let id, endedSessionIDs.contains(id) { return }
            guard now.timeIntervalSince(event.timestamp) < staleAfter else { return }
            start(type: event.payload[WorkoutSyncPayload.Key.template] ?? event.payload[WorkoutSyncPayload.Key.type] ?? "workout",
                  at: min(event.timestamp, now),
                  sessionID: id)
        case .workoutEnded:
            if let id { rememberEnded(id) }
            // The end of a different watch workout leaves the current one alone.
            if let id, let current = sessionID, current != id { return }
            end()
        default:
            break
        }
    }

    func start(type: String, at date: Date = Date(), sessionID: String? = nil) {
        isActive = true
        workoutType = type
        startedAt = date
        self.sessionID = sessionID
        defaults.set(true, forKey: activeKey)
        defaults.set(type, forKey: typeKey)
        defaults.set(date, forKey: startKey)
        if let sessionID { defaults.set(sessionID, forKey: sessionKey) } else { defaults.removeObject(forKey: sessionKey) }
        NotificationCenter.default.post(name: .workoutPresenceChanged, object: nil)
        // A workout started on this iPhone is asked about if it's still open
        // two hours in. The Watch asks about its own workouts.
        if sessionID == nil, schedulesForgottenWorkoutQuestions {
            ForgottenWorkoutReminder.workoutStarted(title: type, start: date)
        }
    }

    private var endedSessionIDs: [String] {
        defaults.stringArray(forKey: endedKey) ?? []
    }

    private func rememberEnded(_ id: String) {
        var ids = endedSessionIDs.filter { $0 != id }
        ids.append(id)
        defaults.set(Array(ids.suffix(endedMemory)), forKey: endedKey)
    }

    func end() {
        clear()
        NotificationCenter.default.post(name: .workoutPresenceChanged, object: nil)
        if schedulesForgottenWorkoutQuestions { ForgottenWorkoutReminder.workoutEnded() }
    }

    /// Long-running foreground sessions can outlive the restoration check.
    /// Never show a stale or future workout as a live training reaction.
    func isActive(at date: Date) -> Bool {
        guard isActive, let startedAt else { return false }
        let elapsed = date.timeIntervalSince(startedAt)
        return elapsed >= 0 && elapsed < staleAfter
    }

    var coachSummary: String {
        guard isActive(at: Date()) else { return "No live workout signal." }
        let type = workoutType ?? "workout"
        let elapsed = startedAt.map { max(0, Int(Date().timeIntervalSince($0) / 60)) } ?? 0
        return "Workout in progress: \(type), approximately \(elapsed) minutes elapsed. Do not prescribe a second workout; coach the current session, hydration, pacing, or recovery."
    }

    private func clear() {
        isActive = false
        workoutType = nil
        startedAt = nil
        sessionID = nil
        defaults.removeObject(forKey: activeKey)
        defaults.removeObject(forKey: typeKey)
        defaults.removeObject(forKey: startKey)
        defaults.removeObject(forKey: sessionKey)
    }
}
