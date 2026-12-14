import Foundation

/// Today's readiness as the planners use it. Raw values match
/// RecoveryRecommendation, which lives with the iPhone-only RecoveryGate.
enum TrainingReadiness: String, CaseIterable, Codable, Sendable {
    case normal, downgrade, rest
}

/// Double progression per exercise, from the user's own history. Pure.
///
/// Rules, applied to the top working set of the last session (the heaviest,
/// then most reps) and the sets done at that weight:
/// - every planned set at the top of the rep range, at or below the target
///   RIR (an unrecorded RIR counts), adds 5 lb for lower body or 2.5 lb for
///   upper body, forearms, core and unclassified work;
/// - a set below the bottom of the range holds the load;
/// - a best estimated 1RM more than 5% under the oldest session given takes
///   5% off;
/// - a downgrade or rest day holds a load that would otherwise go up;
/// - anything else repeats last time.
enum ProgressionEngine {
    struct LoggedSet: Sendable, Equatable {
        var weightLbs: Double
        var reps: Int
        var rir: Int?
        var order: Int
        var restSeconds: Int?

        init(weightLbs: Double, reps: Int, rir: Int? = nil, order: Int, restSeconds: Int? = nil) {
            self.weightLbs = weightLbs
            self.reps = reps
            self.rir = rir
            self.order = order
            self.restSeconds = restSeconds
        }
    }

    /// One exercise as performed in one finished session, with the targets
    /// it had then.
    struct ExerciseSession: Sendable, Equatable {
        var date: Date
        var sets: [LoggedSet]
        var plannedSets: Int
        var repsMin: Int
        var repsMax: Int

        init(date: Date, sets: [LoggedSet], plannedSets: Int, repsMin: Int, repsMax: Int) {
            self.date = date
            self.sets = sets
            self.plannedSets = plannedSets
            self.repsMin = repsMin
            self.repsMax = repsMax
        }
    }

    enum Decision: Equatable, Sendable {
        case increase(Double)
        case addRep
        case holdMissedReps
        case holdRecovery
        case reduceDeclining
        case repeatLast
    }

    struct Target: Equatable, Sendable {
        var weightLbs: Double
        /// Reps to aim for next (the bottom of the range after an increase).
        var reps: Int
        var repsMin: Int
        var repsMax: Int
        /// RIR logged on last time's top set; a prefill, not a target.
        var rir: Int?
        var restSeconds: Int?
        var decision: Decision
        var lastTopSet: LoggedSet
        /// Short source line for the set sheet ("Progression: +5 lb").
        var sourceText: String
    }

    /// Target RIR when the plan did not set one (top of the 1-3 working range).
    static let defaultTargetRIR = 3
    /// The share of the oldest session's best estimated 1RM that counts as a dip.
    static let decliningRatio = 0.95

    static func increment(for group: MuscleGroup?) -> Double {
        group?.isLowerBody == true ? 5 : 2.5
    }

    /// Nearest 2.5 lb, never negative.
    static func roundToPlate(_ weight: Double) -> Double {
        guard weight.isFinite, weight > 0 else { return 0 }
        return (weight / 2.5).rounded() * 2.5
    }

    /// Epley estimate, only for sets of 1-15 reps with a load.
    static func estimatedOneRepMax(_ set: LoggedSet) -> Double? {
        guard set.weightLbs > 0, (1...15).contains(set.reps) else { return nil }
        return set.weightLbs * (1 + Double(set.reps) / 30)
    }

    /// True when the newest session's best estimate is more than 5% under the
    /// oldest one's. `history` is newest first; needs two sessions.
    static func isDeclining(_ history: [ExerciseSession]) -> Bool {
        let bests = history.map { session in session.sets.compactMap(estimatedOneRepMax).max() }
        guard history.count >= 2, let newest = bests.first ?? nil, let oldest = bests.last ?? nil else { return false }
        return newest < oldest * decliningRatio
    }

    /// The next target from `history` (newest first), nil when no session has
    /// a logged set.
    static func nextTarget(history: [ExerciseSession],
                           muscleGroup: MuscleGroup?,
                           readiness: TrainingReadiness = .normal,
                           targetRIR: Int = defaultTargetRIR) -> Target? {
        let sessions = history.filter { !$0.sets.isEmpty }
        guard let last = sessions.first,
              let top = last.sets.max(by: { ($0.weightLbs, $0.reps) < ($1.weightLbs, $1.reps) }) else { return nil }
        let repsMin = max(1, last.repsMin)
        let repsMax = max(repsMin, last.repsMax)
        let planned = max(1, last.plannedSets)
        let ordered = last.sets.sorted { $0.order < $1.order }
        let working = Array(ordered.filter { $0.weightLbs >= top.weightLbs - 0.01 }.prefix(planned))
        let missed = working.contains { $0.reps < repsMin }
        let complete = working.count >= planned
        let allAtTop = complete && working.allSatisfy { $0.reps >= repsMax && ($0.rir.map { $0 <= targetRIR } ?? true) }
        let rest = ordered.last?.restSeconds ?? top.restSeconds

        func target(_ weight: Double, reps: Int, _ decision: Decision) -> Target {
            Target(weightLbs: weight, reps: min(40, max(1, reps)), repsMin: repsMin, repsMax: repsMax, rir: top.rir,
                   restSeconds: rest, decision: decision, lastTopSet: top, sourceText: sourceText(decision))
        }

        if top.weightLbs <= 0 {
            if missed { return target(0, reps: repsMin, .holdMissedReps) }
            if allAtTop { return readiness == .normal ? target(0, reps: top.reps + 1, .addRep) : target(0, reps: top.reps, .holdRecovery) }
            return target(0, reps: top.reps, .repeatLast)
        }
        if missed { return target(top.weightLbs, reps: repsMin, .holdMissedReps) }
        if !allAtTop, isDeclining(sessions) {
            return target(roundToPlate(top.weightLbs * decliningRatio), reps: top.reps, .reduceDeclining)
        }
        if allAtTop {
            guard readiness == .normal else { return target(top.weightLbs, reps: top.reps, .holdRecovery) }
            let step = increment(for: muscleGroup)
            return target(top.weightLbs + step, reps: repsMin, .increase(step))
        }
        return target(top.weightLbs, reps: top.reps, .repeatLast)
    }

    static func sourceText(_ decision: Decision) -> String {
        switch decision {
        case .increase(let step): return "Progression: +\(poundsText(step)) lb"
        case .addRep: return "Progression: +1 rep"
        case .holdMissedReps: return "Hold: missed reps last time"
        case .holdRecovery: return "Hold: recovery is low today"
        case .reduceDeclining: return "Lighter: recent sessions dipped, -5%"
        case .repeatLast: return "Previous workout"
        }
    }

    /// "5", "2.5", "132.5": at most one decimal, no locale grouping.
    static func poundsText(_ pounds: Double) -> String {
        let tenths = (pounds * 10).rounded() / 10
        return tenths == tenths.rounded() ? String(Int(tenths)) : String(format: "%.1f", tenths)
    }
}
