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
/// - every planned set at the top of the rep range adds 5 lb for lower body
///   or 2.5 lb for upper body, forearms, core and unclassified work, whatever
///   the RIR (reps in reserve at the top of the range mean the load is light,
///   the strongest reason to add weight);
/// - a set below the bottom of the range holds the load;
/// - a best estimated 1RM more than 5% under the oldest session given takes
///   5% off;
/// - a downgrade or rest day holds a load that would otherwise go up;
/// - anything else repeats last time.
///
/// "The last session" is the newest one not lightened for a downgrade day
/// (`ExerciseSession.lightened`): a planned 70% day is not the new baseline
/// and not a decline. A lightened session still counts when no other
/// exists, or when it was not actually lighter than the newest normal one.
/// Callers pass the whole history; the engine reads the newest
/// `baselineLimit` sessions left after that, so a run of lightened days
/// does not push the last normal session out of view.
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
        /// True when the session followed a plan lightened for a downgrade
        /// day (sets and loads at 70%).
        var lightened: Bool

        init(date: Date, sets: [LoggedSet], plannedSets: Int, repsMin: Int, repsMax: Int, lightened: Bool = false) {
            self.date = date
            self.sets = sets
            self.plannedSets = plannedSets
            self.repsMin = repsMin
            self.repsMax = repsMax
            self.lightened = lightened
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

    /// The share of the oldest session's best estimated 1RM that counts as a dip.
    static let decliningRatio = 0.95

    /// Sessions read per exercise (the newest, after lightened ones are left
    /// out): the last one sets the target, the oldest is the decline check's
    /// reference.
    static let baselineLimit = 4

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

    /// The heaviest set, then the one with the most reps.
    static func topSet(_ session: ExerciseSession) -> LoggedSet? {
        topSet(in: session.sets)
    }

    static func topSet(in sets: [LoggedSet]) -> LoggedSet? {
        sets.max(by: { ($0.weightLbs, $0.reps) < ($1.weightLbs, $1.reps) })
    }

    /// The sessions progression reads, newest first: lightened (downgrade
    /// day) sessions are left out unless no other session has sets, or the
    /// lightened one was at least as heavy as the newest normal session.
    static func baselineSessions(_ history: [ExerciseSession]) -> [ExerciseSession] {
        let sessions = history.filter { !$0.sets.isEmpty }
        let normalTop = sessions.first { !$0.lightened }.flatMap(topSet)?.weightLbs ?? 0
        return sessions.filter { !$0.lightened || (topSet($0)?.weightLbs ?? 0) >= normalTop }
    }

    /// The next target from `history` (newest first, any length; the newest
    /// `baselineLimit` baseline sessions are read), nil when no session has
    /// a logged set.
    static func nextTarget(history: [ExerciseSession],
                           muscleGroup: MuscleGroup?,
                           readiness: TrainingReadiness = .normal) -> Target? {
        let sessions = Array(baselineSessions(history).prefix(baselineLimit))
        guard let last = sessions.first, let top = topSet(last) else { return nil }
        let repsMin = max(1, last.repsMin)
        let repsMax = max(repsMin, last.repsMax)
        let planned = max(1, last.plannedSets)
        let ordered = last.sets.sorted { $0.order < $1.order }
        let working = Array(ordered.filter { $0.weightLbs >= top.weightLbs - 0.01 }.prefix(planned))
        let missed = working.contains { $0.reps < repsMin }
        let complete = working.count >= planned
        let allAtTop = complete && working.allSatisfy { $0.reps >= repsMax }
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

    /// A rep range for an exercise whose stored range was never chosen (a
    /// 10-15 default, `unchosenDefaultRanges`) when the user trains below
    /// it: the band holding the top set's reps, 1-3, 4-6 or 7-9.
    /// Only the top set (heaviest, then most reps) decides, as in
    /// `nextTarget`, so a lighter warm-up or back-off set of 10 reps does not
    /// keep the default. Fixed bands, so the range does not move with each
    /// session's reps and reaching its top still adds load (5 x 5 reads as
    /// 4-6). Nil when no set has reps or the top set reached `limit` reps.
    static func derivedRange(fromSets sets: [LoggedSet], below limit: Int) -> ClosedRange<Int>? {
        guard let top = topSet(in: sets), top.reps > 0, top.reps < limit else { return nil }
        switch top.reps {
        case ...3: return 1...3
        case 4...6: return 4...6
        default: return 7...9
        }
    }

    /// For one exercise's stored rows, oldest first: whether each row's
    /// range is still the default nobody chose. `addedByName` is
    /// `LiftExercise.isCustom`; `fromPlan` marks a row of a workout started
    /// from a coach or planner plan (a PrescribedWorkout linked to the
    /// session); `topReps` is the reps of the row's top set (`topSet(in:)`),
    /// nil without sets, and is read only for a row not added by name that
    /// holds the default.
    ///
    /// A row chooses a range when it holds any other range, or when it was
    /// not added by name, holds the default and either came from a plan
    /// (the plan prescribed 10-15, so missing its bottom still holds the
    /// load) or its top set reached the bottom of it (the user trained in
    /// it: a Repeat at 12 reps). A row not added by name, not from a plan,
    /// that holds the default but was trained below it is no evidence of a
    /// choice: rows from before SchemaV12 got 10-15 from the migration
    /// whatever their plan was (a 4 x 5 squat; those sessions predate plan
    /// links), and a restore of a JSON backup written before 2026-12-17
    /// drops `isCustom`. An exercise added by
    /// name that holds the default chose nothing: it starts at the default
    /// or copies the previous row's range. The default stays unchosen until
    /// a row chooses; from that row on, every row (a copy) counts as chosen.
    static func unchosenDefaultRanges(_ rows: [(addedByName: Bool, fromPlan: Bool, range: ClosedRange<Int>, topReps: Int?)],
                                      defaultRange: ClosedRange<Int>) -> [Bool] {
        var unchosen = true
        return rows.map { row in
            let chose = row.range != defaultRange
                || (!row.addedByName && (row.fromPlan || (row.topReps ?? 0) >= defaultRange.lowerBound))
            unchosen = unchosen && !chose
            return unchosen
        }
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
