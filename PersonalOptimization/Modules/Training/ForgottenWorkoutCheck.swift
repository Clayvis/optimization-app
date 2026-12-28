import Foundation

/// Decides when a workout that is still running looks forgotten, so the app
/// can ask "Still working out?" with End and Keep going. Pure: the Watch's
/// `ForgottenWorkoutMonitor` feeds it live heart rate, energy and pause state,
/// and the iPhone's `ForgottenWorkoutReminder` uses its time rule and backoff.
///
/// Signals, strongest first:
/// - No heart rate for `noHeartRateMinutes` after readings had been coming
///   in: the Watch is off the wrist (on the charger, in a bag).
/// - Paused for `longPauseMinutes`.
/// - Settled: for the last `settledWindowMinutes` every heart-rate reading
///   stayed near resting and little energy was burned. HIIT rest intervals
///   and lifting rests climb back up within minutes, so a real workout does
///   not stay settled for the whole window. Skipped for calm activities
///   (yoga, mind and body, flexibility, cooldown), where a low heart rate is
///   the workout.
/// - Running long: `longRunningMinutes`, or 1.5 times the planned length when
///   that is longer (a planned three-hour hike is asked about later).
///
/// No signal is checked before `minimumElapsedMinutes`. After a prompt, the
/// next one waits `backoffMinutes(afterPrompts:)` (30, 60, 120, then 240
/// minutes), so a long real workout is asked about rarely.
enum ForgottenWorkoutCheck {
    enum Reason: String, Equatable, Sendable {
        case noHeartRate
        case longPause
        case settled
        case longRunning
    }

    static let minimumElapsedMinutes: Double = 20
    static let settledWindowMinutes: Double = 15
    /// The readings must cover most of the window (a gap is not a reading).
    static let settledCoverageMinutes: Double = 12
    /// Settled means at or under resting plus this share of the reserve
    /// (max minus resting). Resting 60, max 189: up to 86 bpm.
    static let settledReserveShare: Double = 0.2
    /// Settled also needs the energy in the window under this, when known.
    static let settledMaxKcal: Double = 15
    static let noHeartRateMinutes: Double = 15
    static let longPauseMinutes: Double = 20
    static let longRunningMinutes: Double = 120
    static let firstBackoffMinutes: Double = 30
    static let maxBackoffMinutes: Double = 240

    struct Inputs: Sendable {
        var now: Date
        var start: Date
        /// The workout's planned minutes, when known.
        var plannedMinutes: Int?
        /// Calm activity: the settled signal is skipped.
        var isCalmActivity: Bool
        /// Set while paused: when the pause began.
        var pausedSince: Date?
        /// Heart-rate readings, oldest first. Only the last window is read.
        var heartRates: [TrainingLoad.HeartRateSample]
        /// When the latest heart-rate reading arrived, nil when none ever did.
        var lastHeartRateAt: Date?
        /// Active energy burned in the last `settledWindowMinutes`, nil when unknown.
        var recentKcal: Double?
        var restingHR: Double
        var maxHR: Double
        /// When the last "Still working out?" was shown (or Keep going tapped).
        var lastPromptAt: Date?
        /// Prompts already shown for this workout.
        var promptCount: Int
    }

    /// The reason to ask now, or nil.
    static func evaluate(_ inputs: Inputs) -> Reason? {
        let elapsed = inputs.now.timeIntervalSince(inputs.start) / 60
        guard elapsed >= minimumElapsedMinutes else { return nil }
        if let last = inputs.lastPromptAt {
            let since = inputs.now.timeIntervalSince(last) / 60
            if since >= 0 && since < backoffMinutes(afterPrompts: inputs.promptCount) { return nil }
        }
        if let lastHR = inputs.lastHeartRateAt,
           inputs.pausedSince == nil,
           inputs.now.timeIntervalSince(lastHR) / 60 >= noHeartRateMinutes {
            return .noHeartRate
        }
        if let paused = inputs.pausedSince, inputs.now.timeIntervalSince(paused) / 60 >= longPauseMinutes {
            return .longPause
        }
        if inputs.pausedSince == nil, !inputs.isCalmActivity, isSettled(inputs) {
            return .settled
        }
        if elapsed >= longRunningLimit(plannedMinutes: inputs.plannedMinutes) {
            return .longRunning
        }
        return nil
    }

    /// Minutes after the start when a running workout is asked about on time alone.
    static func longRunningLimit(plannedMinutes: Int?) -> Double {
        guard let planned = plannedMinutes, planned > 0 else { return longRunningMinutes }
        return max(longRunningMinutes, Double(planned) * 1.5)
    }

    /// Wait after the `count`th prompt before the next: 30, 60, 120, 240 minutes.
    static func backoffMinutes(afterPrompts count: Int) -> Double {
        guard count > 0 else { return 0 }
        let doubled = firstBackoffMinutes * pow(2, Double(min(count - 1, 8)))
        return min(doubled, maxBackoffMinutes)
    }

    /// The heart-rate ceiling for the settled signal.
    static func settledCeiling(restingHR: Double, maxHR: Double) -> Double {
        let reserve = max(0, maxHR - restingHR)
        return restingHR + reserve * settledReserveShare
    }

    private static func isSettled(_ inputs: Inputs) -> Bool {
        let windowStart = inputs.now.addingTimeInterval(-settledWindowMinutes * 60)
        let window = inputs.heartRates.filter { $0.date >= windowStart && $0.date <= inputs.now }
        guard let first = window.first, let last = window.last else { return false }
        guard last.date.timeIntervalSince(first.date) / 60 >= settledCoverageMinutes else { return false }
        // The window must lie inside the workout, so a warm-up isn't judged
        // on readings from before it started.
        guard first.date >= inputs.start else { return false }
        let ceiling = settledCeiling(restingHR: inputs.restingHR, maxHR: inputs.maxHR)
        guard window.allSatisfy({ $0.bpm <= ceiling }) else { return false }
        if let kcal = inputs.recentKcal, kcal > settledMaxKcal { return false }
        return true
    }

    /// Activities whose heart rate stays low on purpose.
    static func isCalmActivity(named name: String) -> Bool {
        let lowered = name.lowercased()
        return ["yoga", "pilates", "stretch", "mobility", "flexibility", "meditat", "breath", "tai chi", "cooldown",
                "mind"].contains { lowered.contains($0) }
    }

    // MARK: - Wording

    struct Prompt: Equatable, Sendable {
        let title: String
        let body: String
    }

    /// The "Still working out?" text. `pirate` is the One Piece skin's wording.
    static func prompt(reason: Reason?, workoutTitle: String, elapsedMinutes: Int, pirate: Bool) -> Prompt {
        let elapsed = elapsedText(minutes: elapsedMinutes)
        if pirate {
            let title = String(localized: "Still on deck?")
            let body: String
            switch reason {
            case .noHeartRate:
                body = String(localized: "Your \(workoutTitle) voyage has run \(elapsed), but your Watch lost your heartbeat. Drop anchor and end it?")
            case .longPause:
                body = String(localized: "Your \(workoutTitle) voyage has been paused a while. Drop anchor and end it?")
            case .settled:
                body = String(localized: "Your \(workoutTitle) voyage has run \(elapsed), and your heart rate is back to calm seas. Drop anchor and end it?")
            case .longRunning, .none:
                body = String(localized: "Your \(workoutTitle) voyage has run \(elapsed). Drop anchor and end it?")
            }
            return Prompt(title: title, body: body)
        }
        let title = String(localized: "Still working out?")
        let body: String
        switch reason {
        case .noHeartRate:
            body = String(localized: "\(workoutTitle) has run \(elapsed), and your Watch hasn't read your heart rate lately. End it?")
        case .longPause:
            body = String(localized: "\(workoutTitle) has been paused for a while. End it?")
        case .settled:
            body = String(localized: "\(workoutTitle) has run \(elapsed), and your heart rate is back near resting. End it?")
        case .longRunning, .none:
            body = String(localized: "\(workoutTitle) has run \(elapsed). End it?")
        }
        return Prompt(title: title, body: body)
    }

    static func elapsedText(minutes: Int) -> String {
        let minutes = max(0, minutes)
        if minutes < 60 { return String(localized: "\(minutes) min") }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours >= 24 {
            let days = hours / 24
            return days == 1 ? String(localized: "over a day") : String(localized: "over \(days) days")
        }
        return rest == 0 ? String(localized: "\(hours) hr") : String(localized: "\(hours) hr \(rest) min")
    }

    // MARK: - Watch signal buffer

    /// What the Watch keeps of the running workout for `evaluate`: recent
    /// heart-rate readings and energy totals (trimmed to the settled window),
    /// the pause start, and the prompts shown. A value type so tests drive it.
    struct Signals: Equatable, Sendable {
        private(set) var heartRates: [TrainingLoad.HeartRateSample] = []
        private(set) var lastHeartRateAt: Date?
        /// (time, running energy total) pairs.
        private(set) var energyTotals: [EnergyMark] = []
        private(set) var pausedSince: Date?
        private(set) var lastPromptAt: Date?
        private(set) var promptCount = 0

        struct EnergyMark: Equatable, Sendable {
            let date: Date
            let kcal: Double
        }

        init() {}

        mutating func addHeartRate(_ sample: TrainingLoad.HeartRateSample) {
            heartRates.append(sample)
            if lastHeartRateAt.map({ sample.date > $0 }) ?? true { lastHeartRateAt = sample.date }
            trim(now: sample.date)
        }

        mutating func addEnergyTotal(_ kcal: Double, at date: Date) {
            energyTotals.append(EnergyMark(date: date, kcal: kcal))
            trim(now: date)
        }

        mutating func pause(at date: Date) {
            if pausedSince == nil { pausedSince = date }
        }

        /// A resume restarts the heart-rate clock too, so the time paused
        /// doesn't read as the Watch losing the wrist.
        mutating func resume(at date: Date) {
            pausedSince = nil
            if lastHeartRateAt != nil { lastHeartRateAt = date }
        }

        /// The user saw a prompt, or tapped Keep going: the backoff restarts now.
        mutating func prompted(at date: Date) {
            lastPromptAt = date
            promptCount += 1
        }

        /// Energy burned in the settled window ending at `now`, nil without
        /// two totals to compare.
        func recentKcal(now: Date) -> Double? {
            let windowStart = now.addingTimeInterval(-settledWindowMinutes * 60)
            let inWindow = energyTotals.filter { $0.date <= now }
            guard let latest = inWindow.last else { return nil }
            guard let base = inWindow.last(where: { $0.date <= windowStart }) ?? inWindow.first,
                  base.date < latest.date else { return nil }
            return max(0, latest.kcal - base.kcal)
        }

        func inputs(now: Date, start: Date, plannedMinutes: Int?, isCalmActivity: Bool,
                    restingHR: Double, maxHR: Double) -> Inputs {
            Inputs(now: now, start: start, plannedMinutes: plannedMinutes, isCalmActivity: isCalmActivity,
                   pausedSince: pausedSince, heartRates: heartRates, lastHeartRateAt: lastHeartRateAt,
                   recentKcal: recentKcal(now: now), restingHR: restingHR, maxHR: maxHR,
                   lastPromptAt: lastPromptAt, promptCount: promptCount)
        }

        /// Keeps a little more than the window: the energy total just before
        /// it is the base of the window's sum.
        private mutating func trim(now: Date) {
            let keepFrom = now.addingTimeInterval(-(settledWindowMinutes + 5) * 60)
            heartRates.removeAll { $0.date < keepFrom }
            if let firstKept = energyTotals.firstIndex(where: { $0.date >= keepFrom }), firstKept > 1 {
                energyTotals.removeFirst(firstKept - 1)
            }
        }
    }
}
