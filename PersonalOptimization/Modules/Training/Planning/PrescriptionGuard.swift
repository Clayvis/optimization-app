import Foundation

/// Enforces recovery and the Achilles restriction on any workout plan, from
/// the coach or the local planner. Pure. Applied once, when a plan is built.
///
/// - Rest verdict: the plan becomes a rest day.
/// - Achilles (restriction listed, or pain 5 or more today): jumping,
///   running and plyometric exercises are removed (a seated leg press takes
///   the place of jumping leg work); standing calf raises become seated
///   calf raises kept short of failure (2+ RIR), and calf work is dropped at
///   pain 7 or more. With pain 5 or more, basketball becomes an easy swim;
///   running-type activities become cycling.
/// - Downgrade verdict: sets and loads x 0.7 (loads to the nearest 2.5 lb),
///   one more rep in reserve; sessions 30% shorter and easier.
enum PrescriptionGuard {
    struct Context: Equatable, Sendable {
        var readiness: TrainingReadiness
        /// The recovery verdict's reason, shown with the change it caused.
        var readinessReason: String
        var achillesRestricted: Bool
        var achillesPain: Int?

        init(readiness: TrainingReadiness, readinessReason: String = "", achillesRestricted: Bool = false,
             achillesPain: Int? = nil) {
            self.readiness = readiness
            self.readinessReason = readinessReason
            self.achillesRestricted = achillesRestricted
            self.achillesPain = achillesPain
        }

        var achillesLimited: Bool { achillesRestricted || (achillesPain ?? 0) >= 5 }
        var achillesPainful: Bool { (achillesPain ?? 0) >= 5 }
    }

    static let downgradeMultiplier = 0.7
    static let maxReasons = 4

    static func apply(_ plan: WorkoutPlan, context: Context) -> WorkoutPlan {
        if context.readiness == .rest { return restDay(from: plan, reason: context.readinessReason) }
        var result = plan
        if context.achillesLimited { result = protectAchilles(result, context: context) }
        if context.readiness == .downgrade { result = downgrade(result, reason: context.readinessReason) }
        return result
    }

    // MARK: - Rest

    static func restDay(from plan: WorkoutPlan, reason: String) -> WorkoutPlan {
        guard plan.kind != .rest else { return plan }
        let cause = trimmed(reason)
        var template = WorkoutPlan.Template(reason: cause.isEmpty ? "Recovery day" : cause,
                                            note: plan.template.note, source: plan.template.source,
                                            generatedWith: plan.template.generatedWith)
        template.reasons = [cause.isEmpty ? "Your recovery markers call for rest" : cause,
                            "Rest today keeps the next session productive"]
        return WorkoutPlan(kind: .rest, title: "Recovery Day",
                           rationale: "Recovery comes first today.", template: template)
    }

    // MARK: - Achilles

    /// Running, jumping, hopping, bounding, skipping and plyometrics.
    static func isImpact(_ name: String) -> Bool {
        let words = MuscleGroup.tokens(name)
        let impactWords: Set<String> = ["jump", "jumping", "plyo", "plyometric", "sprint", "sprinting", "run",
                                        "running", "jog", "jogging", "hop", "hopping", "bound", "bounding",
                                        "skip", "skipping", "burpee", "jumprope"]
        return words.contains { impactWords.contains($0) }
    }

    /// Calf work that loads a straight, standing ankle (not seated, bent-knee
    /// or a leg-press variation).
    static func isStandingCalfWork(_ name: String) -> Bool {
        guard MuscleGroup.classify(name) == .calves else { return false }
        let words = MuscleGroup.tokens(name)
        let seated = words.contains("seated") || words.contains("isometric") || words.contains("hold")
            || MuscleGroup.contains(words, phrase: ["bent", "knee"])
            || MuscleGroup.contains(words, phrase: ["leg", "press"])
        return !seated
    }

    static let seatedCalfName = "Seated calf raise"
    static let seatedLegName = "Leg press"

    static func protectAchilles(_ plan: WorkoutPlan, context: Context) -> WorkoutPlan {
        var result = plan
        switch plan.kind {
        case .liftA, .liftB:
            guard let exercises = plan.template.exercises else { return plan }
            var kept: [WorkoutPlan.Exercise] = []
            var changed = false
            for exercise in exercises {
                let group = MuscleGroup.classify(exercise.name)
                if group == .calves {
                    if (context.achillesPain ?? 0) >= 7 { changed = true; continue }
                    var calf = exercise
                    if isImpact(exercise.name) || isStandingCalfWork(exercise.name) {
                        calf = WorkoutPlan.Exercise(name: seatedCalfName, muscleGroup: .calves, sets: exercise.sets,
                                                    repsMin: 12, repsMax: 20, rir: max(2, exercise.rir ?? 2),
                                                    weightLbs: nil, restSec: exercise.restSec ?? 60,
                                                    note: "Seated for your Achilles")
                        changed = true
                    } else if (calf.rir ?? 0) < 2 {
                        calf.rir = 2
                        changed = true
                    }
                    kept.append(calf)
                } else if isImpact(exercise.name) {
                    changed = true
                    let runningOnly = MuscleGroup.tokens(exercise.name).contains { ["run", "running", "jog", "jogging", "sprint", "sprinting"].contains($0) }
                    if !runningOnly, group == nil || group?.isLowerBody == true {
                        kept.append(WorkoutPlan.Exercise(name: seatedLegName, muscleGroup: .quads, sets: exercise.sets,
                                                         repsMin: 10, repsMax: 12, rir: max(2, exercise.rir ?? 2),
                                                         weightLbs: nil, restSec: exercise.restSec ?? 120,
                                                         note: "Seated in place of jumping for your Achilles"))
                    }
                } else {
                    kept.append(exercise)
                }
            }
            guard changed else { return plan }
            var seen = Set<String>()
            kept = kept.filter { seen.insert($0.name.lowercased()).inserted }
            result.template.exercises = kept
            result.template.estimatedMinutes = WorkoutPlan.estimatedMinutes(for: kept)
            result.template.reasons = adding("Seated calf work, no jumping, for your Achilles",
                                             to: result.template.reasons, first: true)
        case .basketball:
            guard context.achillesPainful else { return plan }
            let pain = context.achillesPain ?? 0
            result.kind = .swim
            result.title = "Easy Swim"
            result.template.activityName = nil
            result.template.intensityZone = "z2"
            result.template.durationMin = min(plan.template.durationMin ?? 30, 45)
            result.template.estimatedMinutes = result.template.durationMin
            result.template.reasons = adding("Achilles pain \(pain)/10: swim instead of basketball",
                                             to: result.template.reasons, first: true)
        case .custom:
            let name = plan.template.activityName ?? plan.title
            let words = MuscleGroup.tokens(name)
            guard isImpact(name) || words.contains("hiit") else { return plan }
            result.title = "Easy Cycling"
            result.template.activityName = "Cycling"
            result.template.intensityZone = "z2"
            result.template.reasons = adding("Cycling instead of \(name.lowercased()) for your Achilles",
                                             to: result.template.reasons, first: true)
        case .swim, .rest:
            return plan
        }
        return result
    }

    // MARK: - Downgrade

    static func downgrade(_ plan: WorkoutPlan, reason: String) -> WorkoutPlan {
        var result = plan
        switch plan.kind {
        case .liftA, .liftB:
            guard let exercises = plan.template.exercises else { return plan }
            let lighter = exercises.map { exercise -> WorkoutPlan.Exercise in
                var copy = exercise
                copy.sets = max(1, Int((Double(exercise.sets) * downgradeMultiplier).rounded()))
                copy.weightLbs = exercise.weightLbs.map { ProgressionEngine.roundToPlate($0 * downgradeMultiplier) }
                copy.rir = min(5, (exercise.rir ?? 2) + 1)
                if copy.weightLbs != nil { copy.note = "Lighter today: 70% of the planned load" }
                return copy
            }
            result.template.exercises = lighter
            result.template.estimatedMinutes = WorkoutPlan.estimatedMinutes(for: lighter)
        case .basketball, .swim, .custom:
            if let minutes = plan.template.durationMin {
                result.template.durationMin = max(10, Int((Double(minutes) * downgradeMultiplier).rounded()))
                result.template.estimatedMinutes = result.template.durationMin
            }
            result.template.intensityZone = "z1-z2"
        case .rest:
            return plan
        }
        let cause = trimmed(reason)
        let line = cause.isEmpty ? "Lighter today: 30% less volume and load" : "Lighter today: \(cause)"
        result.template.reasons = adding(line, to: result.template.reasons, first: true)
        return result
    }

    // MARK: - Helpers

    /// Adds a reason once, at the front (guard changes lead) or the end,
    /// keeping at most four.
    static func adding(_ reason: String, to reasons: [String]?, first: Bool = false) -> [String] {
        var list = (reasons ?? []).filter { $0 != reason }
        if first { list.insert(reason, at: 0) } else { list.append(reason) }
        return Array(list.prefix(maxReasons))
    }

    /// Without surrounding spaces or a final period.
    static func trimmed(_ text: String) -> String {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while value.hasSuffix(".") { value.removeLast() }
        return value
    }
}
