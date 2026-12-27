import Foundation

/// One number the achievement catalog can measure. `AchievementMetricsBuilder`
/// computes every case from stored data; an `AchievementGoal` names the cases
/// and thresholds an achievement needs. Adding an achievement that fits an
/// existing metric is a registry line, not new evaluation code.
enum AchievementMetric: String, CaseIterable, Sendable {
    // Streak engine (StreakCounter). Best = max(current, longest).
    case hydrationStreakBest, workoutStreakBest, fastingStreakBest, learningStreakBest
    case hydrationStreakCurrent, workoutStreakCurrent, fastingStreakCurrent, learningStreakCurrent
    // Hydration
    case waterTotalOz, morningWaterDays, waterLoggedDays
    // Training
    case totalWorkouts, liftVolumeLbs, bestThreeAWeekRun, workoutTypesUsed
    case basketballSessions, swimSessions, swimMeters, comebacks, weekendWorkoutDays
    case bestExercise30Run, steps10kDays, bestSteps10kRun, totalSteps
    // Sleep and recovery
    case sleepLoggedNights, bestSleep7hRun, sleep7hNights, mindfulMinutes, daylight30Days, stand12Days
    // Nutrition and body
    case foodLoggedDays, bestFoodLoggedRun, fastsCompleted, fasts16h, fasts18h
    case weighInDays, inBodyScans, labDraws
    // Learning
    case learningMinutes, learningTracksUsed
    // Showing up
    case activeDays, bestActiveRun, perfectDays

    /// Unit shown after "3 of 5" on a locked achievement's progress line.
    var unit: String {
        switch self {
        case .hydrationStreakBest, .workoutStreakBest, .fastingStreakBest, .learningStreakBest,
             .hydrationStreakCurrent, .workoutStreakCurrent, .fastingStreakCurrent, .learningStreakCurrent,
             .morningWaterDays, .waterLoggedDays, .weekendWorkoutDays, .bestExercise30Run,
             .steps10kDays, .bestSteps10kRun, .daylight30Days, .stand12Days, .foodLoggedDays,
             .bestFoodLoggedRun, .weighInDays, .activeDays, .bestActiveRun, .perfectDays:
            return "days"
        case .waterTotalOz: return "oz"
        case .totalWorkouts: return "workouts"
        case .liftVolumeLbs: return "lb"
        case .bestThreeAWeekRun: return "weeks"
        case .workoutTypesUsed: return "types"
        case .basketballSessions, .swimSessions: return "sessions"
        case .swimMeters: return "m"
        case .comebacks: return "comebacks"
        case .totalSteps: return "steps"
        case .sleepLoggedNights, .bestSleep7hRun, .sleep7hNights: return "nights"
        case .mindfulMinutes, .learningMinutes: return "min"
        case .fastsCompleted, .fasts16h, .fasts18h: return "fasts"
        case .inBodyScans: return "scans"
        case .labDraws: return "lab draws"
        case .learningTracksUsed: return "tracks"
        }
    }
}

/// Measured values for every `AchievementMetric`. A missing metric reads as 0.
struct AchievementMetricValues: Sendable, Equatable {
    var values: [AchievementMetric: Double] = [:]

    subscript(metric: AchievementMetric) -> Double {
        get { values[metric] ?? 0 }
        set { values[metric] = newValue }
    }
}

/// What an achievement needs: every requirement at or past its target.
struct AchievementGoal: Sendable, Equatable {
    struct Requirement: Sendable, Equatable {
        let metric: AchievementMetric
        let target: Double
    }

    let requirements: [Requirement]

    /// One metric reaching `target`.
    static func reach(_ metric: AchievementMetric, _ target: Double) -> AchievementGoal {
        AchievementGoal(requirements: [Requirement(metric: metric, target: target)])
    }

    /// Several metrics at their targets at the same time (combos).
    static func all(_ pairs: [(AchievementMetric, Double)]) -> AchievementGoal {
        AchievementGoal(requirements: pairs.map { Requirement(metric: $0.0, target: $0.1) })
    }

    func isMet(_ values: AchievementMetricValues) -> Bool {
        !requirements.isEmpty && requirements.allSatisfy { values[$0.metric] >= $0.target }
    }

    /// 0...1, the weakest requirement's share of its target.
    func progress(_ values: AchievementMetricValues) -> Double {
        guard !requirements.isEmpty else { return 0 }
        let shares = requirements.map { req -> Double in
            guard req.target > 0 else { return 1 }
            return min(max(values[req.metric] / req.target, 0), 1)
        }
        return shares.min() ?? 0
    }

    /// "3 of 5 days" for a single-metric goal; combos show only the bar.
    func progressText(_ values: AchievementMetricValues) -> String? {
        guard requirements.count == 1, let req = requirements.first else { return nil }
        let current = min(values[req.metric], req.target)
        let currentText = Int(current.rounded(.down)).formatted(.number)
        let targetText = Int(req.target.rounded()).formatted(.number)
        return "\(currentText) of \(targetText) \(req.metric.unit)"
    }
}
