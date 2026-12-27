import Foundation

/// Pure hydration rules: how recorded training raises the day's water target,
/// and how a day's stored water total is reconciled with its per-drink log.
/// Foundation only, so the rules compile in every target (phone, watch,
/// complications) and in a macOS harness. SwiftData reads live in
/// HydrationTrainingAdjustment and HydrationService.
enum HydrationRules {

    // MARK: - Training adjustment

    /// One recorded workout as the hydration target sees it.
    struct TrainingSession: Sendable, Equatable {
        /// When the workout started; its calendar day owns the adjustment.
        let start: Date
        /// Recorded length in minutes.
        let minutes: Double
        /// The 1-10 effort behind the workout's load, nil when unknown.
        let effort: Double?
        /// When the app first stored the workout. A workout raises its day's
        /// target only if the app knew about it before that day ended, so a
        /// workout imported later never rewrites a past day's verdict.
        let recordedAt: Date

        init(start: Date, minutes: Double, effort: Double?, recordedAt: Date) {
            self.start = start
            self.minutes = minutes
            self.effort = effort
            self.recordedAt = recordedAt
        }
    }

    /// The most training adds to one day, in ounces.
    static let maxTrainingAdjustmentOz: Double = 48

    /// Ounces per recorded minute by effort: 1-3 is 0.2, 4-6 is 0.35, 7-10 is
    /// 0.5. Effort is rounded to the nearest whole step first (Apple's scale is
    /// whole numbers, so an estimate of 6.5 reads as 7). Unknown effort uses
    /// the lowest rate.
    static func ouncesPerMinute(effort: Double?) -> Double {
        guard let effort, effort.isFinite else { return 0.2 }
        let step = effort.rounded()
        if step <= 3 { return 0.2 }
        if step <= 6 { return 0.35 }
        return 0.5
    }

    /// Minutes x rate summed over `sessions`, rounded to whole ounces and
    /// capped at 48. A session without a usable length adds nothing.
    static func trainingAdjustmentOz(_ sessions: [TrainingSession]) -> Double {
        let total = sessions.reduce(0.0) { sum, session in
            guard session.minutes.isFinite, session.minutes > 0 else { return sum }
            return sum + session.minutes * ouncesPerMinute(effort: session.effort)
        }
        return min(maxTrainingAdjustmentOz, total.rounded())
    }

    /// The adjustment for the day containing `date`: sessions that start that
    /// day and were recorded before it ended.
    static func trainingAdjustmentOz(for date: Date, sessions: [TrainingSession], calendar: Calendar) -> Double {
        let day = calendar.startOfDay(for: date)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { return 0 }
        let counted = sessions.filter { $0.start >= day && $0.start < nextDay && $0.recordedAt < nextDay }
        return trainingAdjustmentOz(counted)
    }

    /// Adjustment per day (start of day on `calendar`). Only days with a
    /// positive adjustment appear, so a missing key means "no change".
    static func dailyTrainingAdjustments(_ sessions: [TrainingSession], calendar: Calendar) -> [Date: Double] {
        var byDay: [Date: [TrainingSession]] = [:]
        for session in sessions {
            let day = calendar.startOfDay(for: session.start)
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day),
                  session.recordedAt < nextDay else { continue }
            byDay[day, default: []].append(session)
        }
        var result: [Date: Double] = [:]
        for (day, daySessions) in byDay {
            let ounces = trainingAdjustmentOz(daySessions)
            if ounces > 0 { result[day] = ounces }
        }
        return result
    }

    // MARK: - Target

    /// The day's minimum: the weekday table's value, raised to the rest-day
    /// minimum plus the training adjustment when that is higher. Training only
    /// raises a target; with no adjustment the table value comes back
    /// unchanged, so days without recorded training keep their old target.
    static func targetMin(tableMin: Double, restMin: Double, trainingAdjustmentOz: Double) -> Double {
        guard trainingAdjustmentOz.isFinite, trainingAdjustmentOz > 0 else { return tableMin }
        return max(tableMin, restMin + trainingAdjustmentOz)
    }

    /// The range the hydration screens show: `targetMin` as the floor, with
    /// the table's width kept above it.
    static func targetRange(table: ClosedRange<Double>, restMin: Double,
                            trainingAdjustmentOz: Double) -> ClosedRange<Double> {
        let lower = targetMin(tableMin: table.lowerBound, restMin: restMin,
                              trainingAdjustmentOz: trainingAdjustmentOz)
        let upper = max(table.upperBound, lower + (table.upperBound - table.lowerBound))
        return lower...upper
    }

    /// One line under the target on the hydration screens, nil without
    /// training. `raisedTarget` is false when the day's own target was already
    /// higher than the rest minimum plus training.
    static func trainingNote(adjustmentOz: Double, raisedTarget: Bool, metric: Bool = false) -> String? {
        guard adjustmentOz.isFinite, adjustmentOz >= 1 else { return nil }
        let amount = WaterUnits.text(adjustmentOz, metric: metric)
        if raisedTarget { return "+\(amount) for today's training" }
        return "+\(amount) for today's training, covered by today's target"
    }

    // MARK: - Pace

    /// The waking window the day's target is spread over: 06:00 to 22:00.
    static let paceStartMinute = 6 * 60
    static let paceEndMinute = 22 * 60

    /// How far through the waking window `date` is, 0 before 06:00 and 1
    /// after 22:00. The target times this fraction is "where you should be".
    static func paceFraction(at date: Date, calendar: Calendar) -> Double {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let span = paceEndMinute - paceStartMinute
        return Double(max(0, min(span, minutes - paceStartMinute))) / Double(span)
    }

    // MARK: - Day totals

    /// Differences smaller than this are not worth a write (float sums).
    static let totalTolerance: Double = 0.001

    /// What a day's stored water total (`DailyLog.waterOz`) should be, given
    /// the effective ounces of that day's HydrationEntry rows. Nil means leave
    /// the stored value alone.
    ///
    /// Why: every drink is its own HydrationEntry row. Rows are only ever
    /// added by the device that logged the drink, and the sync adds new rows
    /// without conflicts, so their sum is the real total. `waterOz` is one
    /// counter that the phone and the watch both add to; when both write it
    /// before they sync, the last writer wins and ounces disappear
    /// (or a deleted drink's ounces come back).
    ///
    /// - A day without entries is never rewritten: days logged before entries
    ///   existed, and days restored from a backup (which carries totals but not
    ///   entries), only have the counter.
    /// - Today follows the entry sum, up or down.
    /// - An older day is raised to the entry sum and never lowered, because
    ///   its counter can hold water logged before entries existed.
    static func reconciledWaterOz(stored: Double, entryEffectiveOz: [Double], isToday: Bool) -> Double? {
        guard !entryEffectiveOz.isEmpty else { return nil }
        let sum = cleanSum(entryEffectiveOz)
        let current = stored.isFinite ? max(0, stored) : 0
        let target = isToday ? sum : max(current, sum)
        if stored.isFinite, abs(target - stored) < totalTolerance { return nil }
        return target
    }

    /// The water total for a day whose duplicate DailyLog rows are merged into
    /// one. Without entries the rows are added up (each device counted only
    /// its own drinks, the old rule). With entries a row may already include
    /// the other device's drinks after reconciling, so adding would count
    /// them twice: the merged total is the entry sum, or the largest row when
    /// that is higher (an old row can hold water from before entries existed).
    static func mergedWaterOz(rowTotals: [Double], entryEffectiveOz: [Double]) -> Double {
        let rows = rowTotals.map { $0.isFinite ? max(0, $0) : 0 }
        guard !entryEffectiveOz.isEmpty else { return rows.reduce(0, +) }
        return max(cleanSum(entryEffectiveOz), rows.max() ?? 0)
    }

    private static func cleanSum(_ values: [Double]) -> Double {
        values.reduce(0) { $0 + ($1.isFinite ? max(0, $1) : 0) }
    }
}

/// Water amounts for display. Everything is stored in US fluid ounces; a
/// person who chose metric sees and types millilitres, converted here.
enum WaterUnits {
    static let mlPerOz = 29.5735295625

    static func unit(metric: Bool) -> String { metric ? "mL" : "oz" }

    /// The amount as a whole number in the person's unit.
    static func value(_ ounces: Double, metric: Bool) -> Int {
        guard ounces.isFinite else { return 0 }
        return Int((metric ? ounces * mlPerOz : ounces).rounded())
    }

    /// "500 mL" or "16 oz".
    static func text(_ ounces: Double, metric: Bool) -> String {
        "\(value(ounces, metric: metric)) \(unit(metric: metric))"
    }

    /// Ounces from an amount typed in the person's unit.
    static func ounces(fromDisplay amount: Double, metric: Bool) -> Double {
        metric ? amount / mlPerOz : amount
    }

    static func editAmount(_ ounces: Double, metric: Bool) -> Double {
        guard metric else { return ounces }
        return max(1, (ounces * mlPerOz).rounded())
    }

    /// A beverage-only edit must not change stored ounces due to display rounding.
    static func editedOunces(_ amount: Double, original: Double, metric: Bool) -> Double {
        if amount == editAmount(original, metric: metric) { return original }
        return ounces(fromDisplay: amount, metric: metric)
    }

    /// Quick-log presets for metric users whose preset list is still the
    /// imperial default: common glass and bottle sizes, in ounces.
    static let metricPresetsOz: [Double] = [100, 200, 250, 330, 500, 750, 1000].map { $0 / mlPerOz }
}
