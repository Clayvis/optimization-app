import Foundation
import SwiftData

/// Turns recorded workouts (WorkoutEffortRecord rows, SchemaV14) into the
/// hydration target's training adjustment (HydrationRules). Shared by the
/// phone, the watch and the watch complications, so every surface raises the
/// same day by the same ounces.
///
/// Only live records count, duplicates of one workout count once, and a
/// record counts for its day only when it was stored before that day ended
/// (HydrationRules.TrainingSession.recordedAt). Days without records keep
/// their weekday target, so streak and trend history do not move.
enum HydrationTrainingAdjustment {

    /// Hydration sessions for live `records`, duplicates collapsed.
    static func sessions(from records: [WorkoutEffortRecord]) -> [HydrationRules.TrainingSession] {
        WorkoutEffortRecord.collapsingDuplicates(records.filter(\.isLive)).map { record in
            HydrationRules.TrainingSession(start: record.startDate,
                                           minutes: record.minutes,
                                           effort: record.effortScore,
                                           recordedAt: record.createdAt)
        }
    }

    /// Live records starting in [start, end), oldest first.
    static func liveRecords(from start: Date, to end: Date, modelContext: ModelContext) -> [WorkoutEffortRecord] {
        modelContext.fetchOrEmpty(FetchDescriptor<WorkoutEffortRecord>(
            predicate: #Predicate { $0.supersededAt == nil && $0.startDate >= start && $0.startDate < end },
            sortBy: [SortDescriptor(\.startDate)]
        ))
    }

    /// Ounces training adds to the day containing `date` (0 without records).
    static func adjustmentOz(for date: Date, modelContext: ModelContext, calendar: Calendar) -> Double {
        let day = calendar.startOfDay(for: date)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { return 0 }
        let records = liveRecords(from: day, to: nextDay, modelContext: modelContext)
        return adjustmentOz(for: date, records: records, calendar: calendar)
    }

    /// Same, from records a view already holds (for example a `@Query`).
    static func adjustmentOz(for date: Date, records: [WorkoutEffortRecord], calendar: Calendar) -> Double {
        let day = calendar.startOfDay(for: date)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { return 0 }
        let todays = records.filter { $0.startDate >= day && $0.startDate < nextDay }
        return HydrationRules.trainingAdjustmentOz(for: date, sessions: sessions(from: todays), calendar: calendar)
    }

    /// Adjustment per day from `start` (start of day on `calendar`) through
    /// the end of time, for history callers that walk many days. One fetch.
    static func dailyAdjustments(from start: Date, modelContext: ModelContext, calendar: Calendar) -> [Date: Double] {
        let records = liveRecords(from: calendar.startOfDay(for: start), to: .distantFuture, modelContext: modelContext)
        return HydrationRules.dailyTrainingAdjustments(sessions(from: records), calendar: calendar)
    }
}

extension ProtocolRules {
    /// The day's minimum hydration target with the day's recorded training
    /// (HydrationTrainingAdjustment). Identical to the weekday target when the
    /// day has no records.
    static func hydrationTargetMin(for date: Date, targets: HydrationTargetsOz?, calendar: Calendar,
                                   modelContext: ModelContext) -> Double {
        hydrationTargetMin(for: date, targets: targets, calendar: calendar,
                           trainingAdjustmentOz: HydrationTrainingAdjustment.adjustmentOz(
                               for: date, modelContext: modelContext, calendar: calendar))
    }
}

/// The hydration day types from the user's own weekly schedule, not the
/// weekday table bundled with the app. A weekday whose schedule has a
/// basketball block is a basketball day, a swim block a swim day, any other
/// training block a lift day, and no training block a rest day. The ranges
/// (ounces) still come from the bundled table; only the weekdays change.
extension HydrationTargetsOz {

    /// The day type for one weekday's training modules (empty: rest).
    static func dayType(forTrainingModules modules: [String]) -> DayType {
        let names = modules.map { $0.lowercased() }
        if names.contains(where: { $0.contains("basketball") }) { return .basketball }
        if names.contains(where: { $0.contains("swim") }) { return .swim }
        return names.isEmpty ? .rest : .lift
    }

    /// These ranges with their weekdays set from `blocks` (weekly blocks only;
    /// one-day overrides do not move the weekly target).
    func followingSchedule(blocks: [ScheduleBlock]) -> HydrationTargetsOz {
        var weekdays: [DayType: [Int]] = [:]
        for weekday in 1...7 {
            let modules = blocks
                .filter { $0.dayOfWeek == weekday && !$0.isOverride && $0.type == .training }
                .map { $0.module ?? "training" }
            weekdays[Self.dayType(forTrainingModules: modules), default: []].append(weekday)
        }
        func target(_ range: HydrationTarget, _ type: DayType) -> HydrationTarget {
            HydrationTarget(min: range.min, max: range.max, appliesTo: weekdays[type] ?? [])
        }
        return HydrationTargetsOz(rest: target(rest, .rest), lift: target(lift, .lift),
                                  basketball: target(basketball, .basketball), swim: target(swim, .swim))
    }

    /// These ranges with their weekdays set from the user's stored schedule,
    /// and the person's own daily goal (HydrationGoal) when they have one.
    func followingSchedule(modelContext: ModelContext) -> HydrationTargetsOz {
        let profile = modelContext.fetchFirstOrNil(FetchDescriptor<UserProfile>())
        return followingSchedule(blocks: modelContext.fetchOrEmpty(FetchDescriptor<ScheduleBlock>(
            predicate: #Predicate { $0.isOverride == false })))
            .personalized(dailyOz: profile.flatMap { HydrationGoal.dailyOz(for: $0) })
    }

    /// Every day type set to one daily goal (`dailyOz` up to
    /// `dailyOz + HydrationGoal.rangeWidthOz`), weekdays unchanged. Training
    /// still raises a day through the recorded-workout adjustment
    /// (HydrationRules.targetMin), so the day types need no extra margin.
    /// Nil keeps the bundled table.
    func personalized(dailyOz: Double?) -> HydrationTargetsOz {
        guard let dailyOz, dailyOz.isFinite, dailyOz > 0 else { return self }
        func flat(_ target: HydrationTarget) -> HydrationTarget {
            HydrationTarget(min: dailyOz, max: dailyOz + HydrationGoal.rangeWidthOz, appliesTo: target.appliesTo)
        }
        return HydrationTargetsOz(rest: flat(rest), lift: flat(lift), basketball: flat(basketball), swim: flat(swim))
    }
}

/// The person's own daily water goal. Profiles set up in quick setup follow
/// body weight (about 35 ml per kg, a common starting rule, clamped to 1.5 to
/// 4 litres); anyone can set their own number in Settings. Profiles from
/// before quick setup keep the bundled weekday table until they set one.
/// Stored in profile metadata (no schema change), in ounces like every other
/// hydration value; screens convert to millilitres for metric users.
enum HydrationGoal {
    static let modeKey = "hydration.goalMode"
    static let bodyWeightMode = "bodyWeight"
    /// A number the person chose in Settings, in ounces. Wins over body weight.
    static let customDailyOzKey = "hydration.customDailyOz"

    static let mlPerKg = 35.0
    static let mlPerOz = 29.5735295625
    static let kgPerLb = 0.45359237
    /// 1.5 and 4 litres in ounces.
    static let minDailyOz = 1500 / mlPerOz
    static let maxDailyOz = 4000 / mlPerOz
    /// Accepted range for a goal typed in Settings (0.5 to 8 litres).
    static let customRangeOz: ClosedRange<Double> = (500 / mlPerOz)...(8000 / mlPerOz)
    static let rangeWidthOz = 16.0

    /// About 35 ml per kg of `weightLbs`, in whole ounces, clamped to 1.5-4 L.
    /// Nil for a weight that is not a positive finite number.
    static func bodyWeightOz(weightLbs: Double) -> Double? {
        guard weightLbs.isFinite, weightLbs > 0 else { return nil }
        let ounces = weightLbs * kgPerLb * mlPerKg / mlPerOz
        return min(max(ounces, minDailyOz), maxDailyOz).rounded()
    }

    /// Water reminders stop an hour before bedtime ("HH:mm").
    /// Nil for a time that does not parse, or for a cutoff before noon (a
    /// bedtime after 1 AM puts the cutoff past midnight), where the reminder
    /// plan's same-day window would not make sense; callers then keep the
    /// bundled cutoff. A 12:30 AM bedtime still gives a 23:30 cutoff.
    static func cutoffHHMM(bedtimeHHMM: String) -> String? {
        let parts = bedtimeHHMM.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        let cutoff = (hour * 60 + minute - 60 + 1440) % 1440
        guard cutoff >= 12 * 60 else { return nil }
        return String(format: "%02d:%02d", cutoff / 60, cutoff % 60)
    }

    /// The profile's own daily minimum in ounces: the number chosen in
    /// Settings, else the body-weight goal for quick-setup profiles, else nil
    /// (the bundled weekday table stays).
    static func dailyOz(for profile: UserProfile) -> Double? {
        if let custom = profile.metadata(customDailyOzKey, as: Double.self),
           custom.isFinite, customRangeOz.contains(custom) {
            return custom
        }
        guard profile.metadata(modeKey, as: String.self) == bodyWeightMode else { return nil }
        return bodyWeightOz(weightLbs: profile.weightLbs)
    }
}
