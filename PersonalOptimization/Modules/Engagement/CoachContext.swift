import Foundation

/// Aggregated context handed to the Claude system prompt to generate today's insight.
/// Pure value type so tests can construct deterministic snapshots without persistence.
struct CoachContext: Sendable {
    var protocolAdherenceText: String       // e.g. "3/4 of today's protocol complete"
    var workoutStreakDays: Int
    var hydrationStreakDays: Int
    var fastingStreakDays: Int
    var learningStreakDays: Int
    var fastingActive: Bool
    var lastFastEndedAgoHours: Double?
    var hydrationOzToday: Double
    var hydrationTargetMin: Double
    var sevenDayWorkoutCount: Int
    var liftPRSetToday: Bool
    var swimPRSetToday: Bool
    var basketballAchillesScore: Int?
    var sleepHoursLastNight: Double?
    var restingHRToday: Int?
    var hrvRmssdToday: Double?
    var stepsToday: Int?
    var mascotState: String
    var motivationStyle: String
    var customStylePrompt: String?

    // M4.2 — HealthKit-derived signals from DailyLog. Only the day-to-day
    // high-signal fields are surfaced to Claude; slow trends (body fat,
    // wrist temperature) belong in TrendAnalyticsService aggregates.
    var heartRateRecovery1minBpm: Int?
    var respiratoryRateToday: Double?
    var mindfulMinutesToday: Int?
    var dietaryKcalToday: Double?
    var caffeineMgToday: Double?
    var timeInDaylightMinutesToday: Int?
    var appleExerciseMinutesToday: Int?
    var bodyFatPercentage: Double?
    var optimizationFocuses: [String]

    /// Compact, deterministic dump used as the user content of the Claude API call,
    /// and persisted alongside the insight for debugging/audit.
    var summaryForPrompt: String {
        var lines: [String] = []
        lines.append("Today: \(protocolAdherenceText).")
        lines.append("Streaks: workout \(workoutStreakDays)d, hydration \(hydrationStreakDays)d, fasting \(fastingStreakDays)d, learning \(learningStreakDays)d.")
        lines.append("Fasting: \(fastingActive ? "in fast window" : (lastFastEndedAgoHours.map { "broke fast \(Int($0))h ago" } ?? "no recent fast")).")
        lines.append("Hydration today: \(Int(hydrationOzToday))/\(Int(hydrationTargetMin)) oz minimum.")
        lines.append("Last 7d workouts: \(sevenDayWorkoutCount).")
        if liftPRSetToday { lines.append("Lift PR set today.") }
        if swimPRSetToday { lines.append("Swim PR set today.") }
        if let achilles = basketballAchillesScore { lines.append("Latest Achilles pain: \(achilles)/10.") }
        if let sleep = sleepHoursLastNight { lines.append("Sleep last night: \(String(format: "%.1f", sleep))h.") }
        if let hr = restingHRToday { lines.append("Resting HR: \(hr) bpm.") }
        if let hrv = hrvRmssdToday { lines.append("HRV (RMSSD): \(String(format: "%.0f", hrv)).") }
        if let steps = stepsToday { lines.append("Steps today: \(steps).") }

        // M4.2 — HealthKit-derived signals, surfaced only when present.
        if let recovery = heartRateRecovery1minBpm {
            lines.append("HR recovery (1 min): \(recovery) bpm.")
        }
        if let rr = respiratoryRateToday {
            lines.append("Respiratory rate: \(String(format: "%.1f", rr))/min.")
        }
        if let exercise = appleExerciseMinutesToday {
            lines.append("Apple exercise minutes today: \(exercise).")
        }
        if let mindful = mindfulMinutesToday, mindful > 0 {
            lines.append("Mindful minutes today: \(mindful).")
        }
        if let kcal = dietaryKcalToday {
            lines.append("Dietary kcal today: \(Int(kcal)).")
        }
        if let caffeine = caffeineMgToday, caffeine > 0 {
            lines.append("Caffeine today: \(Int(caffeine)) mg.")
        }
        if let daylight = timeInDaylightMinutesToday {
            lines.append("Time in daylight today: \(daylight) min.")
        }
        if let bf = bodyFatPercentage {
            lines.append("Body fat: \(String(format: "%.1f", bf))%.")
        }
        if !optimizationFocuses.isEmpty {
            lines.append("Optimization focuses: \(optimizationFocuses.joined(separator: ", ")).")
        }

        lines.append("Mascot state: \(mascotState).")
        return lines.joined(separator: "\n")
    }
}
