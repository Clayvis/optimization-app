import Foundation

/// Rules for logging a lift set on the watch. Weight and reps move with the
/// Digital Crown, reps in reserve is picked from 0-5 (or left out), and every
/// value starts from a suggestion (this session's last set, the last workout,
/// or the plan), never from a constant.
///
/// Foundation only, so the rules are testable without a watch.
enum WatchSetEntry {
    static let weightRange: ClosedRange<Double> = 0...1_000
    static let weightStep: Double = 2.5
    static let repsRange: ClosedRange<Int> = 1...100
    static let rirRange: ClosedRange<Int> = 0...5
    static let restRange: ClosedRange<Int> = 0...600
    static let defaultRestSeconds = 90

    /// The editable values of one set.
    struct Values: Sendable, Equatable {
        var weightLbs: Double
        var reps: Int
        var repsInReserve: Int?
        var restSeconds: Int
    }

    /// A suggestion clamped into the entry ranges: weight snapped to the
    /// 2.5 lb grid within 0-1000, reps 1-100, RIR above 5 shown as 5 (below
    /// 0 as 0), rest 1-600 s (missing, zero or negative uses 90 s).
    static func initialValues(weightLbs: Double, reps: Int, repsInReserve: Int?, restSeconds: Int?) -> Values {
        Values(weightLbs: snapWeight(weightLbs),
               reps: clampReps(reps),
               repsInReserve: clampRIR(repsInReserve),
               restSeconds: clampRest(restSeconds))
    }

    /// Clamps to 0-1000 lb and rounds to the nearest 2.5 lb. Non-finite
    /// values read as 0.
    static func snapWeight(_ value: Double) -> Double {
        guard value.isFinite else { return weightRange.lowerBound }
        let clamped = min(max(value, weightRange.lowerBound), weightRange.upperBound)
        let snapped = (clamped / weightStep).rounded() * weightStep
        return min(max(snapped, weightRange.lowerBound), weightRange.upperBound)
    }

    static func clampReps(_ value: Int) -> Int {
        min(max(value, repsRange.lowerBound), repsRange.upperBound)
    }

    static func clampRIR(_ value: Int?) -> Int? {
        value.map { min(max($0, rirRange.lowerBound), rirRange.upperBound) }
    }

    static func clampRest(_ value: Int?) -> Int {
        guard let value, value > 0 else { return defaultRestSeconds }
        return min(value, restRange.upperBound)
    }

    /// Seconds left in a rest that ends at `endsAt`, rounded up, never negative.
    static func restRemaining(endsAt: Date, now: Date) -> Int {
        let left = endsAt.timeIntervalSince(now)
        guard left.isFinite, left > 0 else { return 0 }
        return Int(left.rounded(.up))
    }

    /// "135" for whole pounds, "137.5" otherwise.
    static func weightText(_ weightLbs: Double) -> String {
        guard weightLbs.isFinite else { return "0" }
        let tenths = (weightLbs * 10).rounded() / 10
        return tenths == tenths.rounded() ? String(Int(tenths)) : String(format: "%.1f", tenths)
    }

    /// "135 lb × 5, 2 RIR" (RIR left out when not given).
    static func setLine(weightLbs: Double, reps: Int, repsInReserve: Int?) -> String {
        let base = "\(weightText(weightLbs)) lb × \(reps)"
        guard let repsInReserve else { return base }
        return "\(base), \(repsInReserve) RIR"
    }
}
