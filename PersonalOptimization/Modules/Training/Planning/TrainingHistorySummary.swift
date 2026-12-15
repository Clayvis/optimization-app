import Foundation

/// The "Recent training" block for the coach: 14 days of lifting sessions
/// with each exercise's top set, RIR and set count, other workouts with
/// their effort, and days since each muscle group was trained. Pure and
/// deterministic (English dates in the given calendar's time zone).
enum TrainingHistorySummary {
    struct OtherWorkout: Equatable, Sendable {
        var date: Date
        var title: String
        var minutes: Int
        var effort: Double?

        init(date: Date, title: String, minutes: Int, effort: Double? = nil) {
            self.date = date
            self.title = title
            self.minutes = minutes
            self.effort = effort
        }
    }

    static let days = 14
    static let maxSessions = 8
    static let maxExercisesPerSession = 6
    static let maxOtherWorkouts = 6

    static func text(sessions: [LocalWorkoutPlanner.HistorySession],
                     otherWorkouts: [OtherWorkout],
                     asOf: Date,
                     calendar: Calendar) -> String {
        let today = calendar.startOfDay(for: asOf)
        let start = calendar.date(byAdding: .day, value: -days, to: today) ?? today
        let lifts = sessions.filter { $0.date >= start && $0.date <= asOf }.sorted { $0.date > $1.date }
        let others = otherWorkouts.filter { $0.date >= start && $0.date <= asOf }.sorted { $0.date > $1.date }
        guard !lifts.isEmpty || !others.isEmpty else { return "No workouts logged in the last \(days) days." }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "MMM d EEE"

        var lines: [String] = []
        if !lifts.isEmpty {
            lines.append("Lift sessions:")
            for session in lifts.prefix(maxSessions) {
                var head = "- \(formatter.string(from: session.date)), \(session.title)"
                if session.lightened { head += " (lighter recovery day at 70% loads, not a baseline)" }
                if let minutes = session.minutes, minutes > 0 { head += ", \(minutes) min" }
                if let heartRate = session.averageHeartRate { head += ", avg HR \(heartRate)" }
                let exercises = session.exercises.filter { !$0.sets.isEmpty }.prefix(maxExercisesPerSession)
                    .map(exerciseText)
                lines.append(exercises.isEmpty ? head + ": no sets logged" : head + ": " + exercises.joined(separator: "; "))
            }
        }
        if !others.isEmpty {
            lines.append("Other workouts:")
            for workout in others.prefix(maxOtherWorkouts) {
                var line = "- \(formatter.string(from: workout.date)), \(workout.title), \(workout.minutes) min"
                if let effort = workout.effort, effort.isFinite { line += ", effort \(Int(effort.rounded()))/10" }
                lines.append(line)
            }
        }
        lines.append(recencyLine(sessions: lifts, asOf: asOf, calendar: calendar))
        return lines.joined(separator: "\n")
    }

    /// "Lat pulldown top 140x10 @RIR 2, 3 sets".
    static func exerciseText(_ exercise: LocalWorkoutPlanner.HistoryExercise) -> String {
        guard let top = exercise.sets.max(by: { ($0.weightLbs, $0.reps) < ($1.weightLbs, $1.reps) }) else {
            return exercise.name
        }
        var text = "\(exercise.name) top \(ProgressionEngine.poundsText(top.weightLbs))x\(top.reps)"
        if let rir = top.rir { text += " @RIR \(rir)" }
        let count = exercise.sets.count
        return text + ", \(count) \(count == 1 ? "set" : "sets")"
    }

    /// "Days since each muscle group was trained: quads 4, back 1; not in 14 days: core".
    static func recencyLine(sessions: [LocalWorkoutPlanner.HistorySession], asOf: Date, calendar: Calendar) -> String {
        var last: [MuscleGroup: Date] = [:]
        for session in sessions {
            for exercise in session.exercises where !exercise.sets.isEmpty {
                guard let group = MuscleGroup.classify(exercise.name) else { continue }
                if (last[group] ?? .distantPast) < session.date { last[group] = session.date }
            }
        }
        let today = calendar.startOfDay(for: asOf)
        var trained: [String] = []
        var missing: [String] = []
        for group in MuscleGroup.allCases where group != .adductors || last[group] != nil {
            if let date = last[group] {
                let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0
                trained.append("\(group.rawValue) \(days)")
            } else {
                missing.append(group.rawValue)
            }
        }
        var line = "Days since each muscle group was trained: "
        line += trained.isEmpty ? "none in \(days) days" : trained.joined(separator: ", ")
        if !missing.isEmpty, !trained.isEmpty { line += "; not in \(days) days: " + missing.joined(separator: ", ") }
        return line + "."
    }
}
