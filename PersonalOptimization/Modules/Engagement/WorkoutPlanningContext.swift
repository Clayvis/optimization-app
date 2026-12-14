import Foundation
import SwiftData

/// Everything today's workout of the day is built from, read once from the
/// store: the recovery verdict (with training load), the time budget, today's
/// scheduled training block, 6 weeks of lifting history, the InBody focus
/// and the Achilles limits. Feeds LocalWorkoutPlanner, PrescriptionGuard and
/// the coach's context, so the local plan and the coach see the same inputs.
@MainActor
struct WorkoutPlanningContext {
    let input: LocalWorkoutPlanner.Input
    let recovery: RecoveryDetail
    let trainingLoad: TrainingLoad.Summary
    /// Stored with a plan; a still-suggested plan is rebuilt when it changes.
    let fingerprint: WorkoutPlan.Fingerprint
    /// "Recent training" for the coach (14 days).
    let historyBlock: String
    /// Exercise names the user logs, most used first.
    let vocabulary: [String]
    let weekdayText: String
    let scheduledText: String

    var guardContext: PrescriptionGuard.Context { input.guardContext }

    /// Profile metadata key for today's time budget (also the daily movement
    /// goal on Today), synced through iCloud.
    static let timeBudgetKey = "dailyWorkout.goalMinutes"
    static let defaultTimeBudgetMinutes = 10
    static let timeBudgetOptions = [10, 20, 30, 45, 60]

    /// The minutes the user chose: profile metadata, else this device's
    /// setting from before it synced, else 10. Older values (5) still count.
    static func timeBudgetMinutes(profile: UserProfile?, defaults: UserDefaults = .standard) -> Int {
        if let stored = profile?.metadata(timeBudgetKey, as: Int.self), stored > 0 { return stored }
        let local = defaults.integer(forKey: timeBudgetKey)
        return local > 0 ? local : defaultTimeBudgetMinutes
    }

    /// Today's verdict as the planners use it; no recovery data reads normal,
    /// as on Today's cards.
    static func readiness(_ detail: RecoveryDetail) -> TrainingReadiness {
        guard detail.hasData else { return .normal }
        return TrainingReadiness(rawValue: detail.recommendation.rawValue) ?? .normal
    }

    /// Today's verdict (recovery markers and training load) for the set
    /// prefill: normal without a profile.
    static func readiness(modelContext: ModelContext, asOf now: Date) -> TrainingReadiness {
        guard let profile = modelContext.fetchFirstOrNil(FetchDescriptor<UserProfile>()) else { return .normal }
        let timezone = UserCalendar.current(modelContext: modelContext).timeZone
        return readiness(RecoveryGate.withTrainingLoad(modelContext: modelContext, timezone: timezone, asOf: now)
            .evaluateDetailed(profile: profile, asOf: now))
    }

    static func make(modelContext: ModelContext,
                     profile: UserProfile?,
                     asOf now: Date,
                     calendar: Calendar,
                     trainingLoad: TrainingLoad.Summary? = nil,
                     defaults: UserDefaults = .standard) -> WorkoutPlanningContext {
        let today = calendar.startOfDay(for: now)
        let load = trainingLoad ?? WorkoutEffortService(modelContext: modelContext, calendar: calendar)
            .summary(asOf: now, includeToday: false)
        let gate = RecoveryGate(modelContext: modelContext, timezone: calendar.timeZone, trainingLoad: load)
        let recovery: RecoveryDetail
        if let profile {
            recovery = gate.evaluateDetailed(profile: profile, asOf: now)
        } else {
            recovery = RecoveryDetail(recommendation: .normal, headline: "Recovered", reason: "", components: [],
                                      loadAdjustment: "Full training load", loadMultiplier: 1, hasData: false)
        }
        let readiness = readiness(recovery)
        let block = scheduledBlock(modelContext: modelContext, asOf: now, calendar: calendar)
        let history = liftHistory(modelContext: modelContext, asOf: now, calendar: calendar)
        let budget = timeBudgetMinutes(profile: profile, defaults: defaults)
        let focus = InBodyService.focus(profile: profile)

        var input = LocalWorkoutPlanner.Input(date: now, calendar: calendar, scheduled: block?.plannerBlock,
                                              timeBudgetMinutes: budget)
        input.readiness = readiness
        input.readinessReason = readiness == .normal ? "" : recovery.reason
        input.load = LocalWorkoutPlanner.LoadFlags(spike: load.isSpike, heavyYesterday: load.heavyYesterday,
                                                   detraining: load.isDetraining)
        input.history = history
        input.trainingDaysThisWeek = trainingDaysThisWeek(modelContext: modelContext, asOf: now, calendar: calendar)
        input.weeklyTargetDays = min(7, max(1, profile?.metadata("dailyWorkout.weeklyGoal", as: Int.self)
                                                    ?? profile?.weeklyTrainingTargetSessions ?? 3))
        input.focusAreas = focus.enabled ? focus.priorities : []
        input.achillesRestricted = profile?.restrictionsCSV.lowercased().contains("achilles") == true
        input.achillesPain = recentAchillesPain(modelContext: modelContext, asOf: today, calendar: calendar)

        let others = otherWorkouts(modelContext: modelContext, asOf: now, calendar: calendar)
        return WorkoutPlanningContext(
            input: input,
            recovery: recovery,
            trainingLoad: load,
            fingerprint: WorkoutPlan.Fingerprint(recovery: readiness.rawValue, minutes: budget,
                                                 achillesRestricted: input.achillesRestricted,
                                                 painScore: input.achillesPain),
            historyBlock: TrainingHistorySummary.text(sessions: history, otherWorkouts: others, asOf: now,
                                                      calendar: calendar),
            vocabulary: vocabulary(history),
            weekdayText: weekdayText(now, calendar: calendar),
            scheduledText: block?.text ?? "No training block on today's schedule."
        )
    }

    // MARK: - Reads

    /// Days of DailyLog rows the Achilles pain score is read from (today and
    /// the two before).
    static let achillesPainDays = 3

    /// The newest Achilles pain score from today or the two days before. The
    /// score is logged after a basketball game (BasketballService), so
    /// today's row has none until today's game is over; Wednesday's plan
    /// needs Monday evening's score.
    static func recentAchillesPain(modelContext: ModelContext, asOf today: Date, calendar: Calendar) -> Int? {
        let since = calendar.date(byAdding: .day, value: -(achillesPainDays - 1), to: today) ?? today
        let logs = modelContext.fetchOrEmpty(FetchDescriptor<DailyLog>(
            predicate: #Predicate { $0.date >= since && $0.date <= today && $0.supersededAt == nil && $0.achillesPain != nil },
            sortBy: [SortDescriptor(\.date, order: .reverse)]))
        return logs.first?.achillesPain
    }

    private struct Block {
        let plannerBlock: LocalWorkoutPlanner.ScheduledBlock?
        let text: String
    }

    /// Today's first training block, preferring one with a module.
    private static func scheduledBlock(modelContext: ModelContext, asOf now: Date, calendar: Calendar) -> Block? {
        let training = ScheduleService(modelContext: modelContext, timezone: calendar.timeZone)
            .todayBlocks(for: now).filter { $0.type == .training }
        guard let block = training.first(where: { !($0.module ?? "").isEmpty }) ?? training.first else { return nil }
        var minutes: Int?
        if let start = ScheduleService.parseTimeToMinutes(block.startTime),
           let end = ScheduleService.parseTimeToMinutes(block.endTime), end > start {
            minutes = end - start
        }
        let module = block.module ?? ""
        let label = block.activity.isEmpty ? module : block.activity
        let text = "Scheduled training today: \(label)\(module.isEmpty ? "" : " (\(module))"), "
            + "\(block.startTime)-\(block.endTime)."
        return Block(plannerBlock: module.isEmpty ? nil
                        : LocalWorkoutPlanner.ScheduledBlock(module: module, activity: block.activity, minutes: minutes),
                     text: text)
    }

    /// Finished lifting sessions of the last 6 weeks, newest first. Sessions
    /// started from a plan lightened for a downgrade day are marked, so
    /// progression and the coach do not read them as the new baseline.
    /// Whether a stored 10-15 range was ever chosen is read from all
    /// finished workouts, since it can come from a plan older than 6 weeks.
    static func liftHistory(modelContext: ModelContext, asOf now: Date,
                            calendar: Calendar) -> [LocalWorkoutPlanner.HistorySession] {
        let start = calendar.date(byAdding: .day, value: -LocalWorkoutPlanner.historyDays,
                                  to: calendar.startOfDay(for: now)) ?? now
        let sessions = modelContext.fetchOrEmpty(FetchDescriptor<LiftSession>(
            predicate: #Predicate { $0.durationMinutes > 0 && $0.date >= start && $0.date <= now },
            sortBy: [SortDescriptor(\.date, order: .reverse)]))
        // A plan is started on its own day; one day earlier covers a start
        // just after midnight.
        let plansSince = calendar.date(byAdding: .day, value: -1, to: start) ?? start
        let lightened = LiftService.lightenedSessionIDs(modelContext: modelContext, since: plansSince)
        let finished = modelContext.fetchOrEmpty(FetchDescriptor<LiftExercise>())
            .filter { ($0.session?.durationMinutes ?? 0) > 0 }
        let unchosen = LiftService.unchosenRangeRows(finished,
                                                     planSessionIDs: LiftService.planSessionIDs(modelContext: modelContext))
        return sessions.map { session in
            let exercises = (session.exercises ?? []).sorted { $0.orderIndex < $1.orderIndex }.compactMap { exercise in
                LiftService.progressionSession(exercise, unchosenRange: unchosen.contains(exercise.persistentModelID)).map {
                    LocalWorkoutPlanner.HistoryExercise(name: exercise.name, plannedSets: $0.plannedSets,
                                                        repsMin: $0.repsMin, repsMax: $0.repsMax, sets: $0.sets)
                }
            }
            return LocalWorkoutPlanner.HistorySession(date: session.date, title: session.template, exercises: exercises,
                                                      minutes: session.durationMinutes,
                                                      averageHeartRate: session.avgHR,
                                                      lightened: session.sessionID.map(lightened.contains) ?? false)
        }
    }

    /// Distinct days with a real workout (lift, basketball, swim, custom)
    /// from Monday through today.
    private static func trainingDaysThisWeek(modelContext: ModelContext, asOf now: Date, calendar: Calendar) -> Int {
        let today = calendar.startOfDay(for: now)
        let monday = calendar.date(byAdding: .day, value: 1 - ProtocolRules.isoWeekday(for: today, calendar: calendar),
                                   to: today) ?? today
        let events = modelContext.fetchOrEmpty(FetchDescriptor<WorkoutEvent>(
            predicate: #Predicate { $0.completed && $0.date >= monday && $0.date <= now }))
        return Set(events.filter { DailyWorkoutProgress.earnsWorkoutCredit(source: $0.source) }
            .map { calendar.startOfDay(for: $0.date) }).count
    }

    /// Non-lifting workouts with an effort record in the last 14 days.
    private static func otherWorkouts(modelContext: ModelContext, asOf now: Date,
                                      calendar: Calendar) -> [TrainingHistorySummary.OtherWorkout] {
        let start = calendar.date(byAdding: .day, value: -TrainingHistorySummary.days,
                                  to: calendar.startOfDay(for: now)) ?? now
        guard start < now else { return [] }
        return WorkoutEffortService(modelContext: modelContext, calendar: calendar)
            .liveRecords(in: DateInterval(start: start, end: now))
            .filter { $0.activity != .lift }
            .map { record in
                let minutes = max(1, Int((record.durationSeconds / 60).rounded()))
                let title = record.title.isEmpty ? record.activity.rawValue.capitalized : record.title
                let effort = record.userEffort ?? record.estimatedEffort ?? (record.load > 0 ? record.load / Double(minutes) : nil)
                return TrainingHistorySummary.OtherWorkout(date: record.startDate, title: title, minutes: minutes,
                                                           effort: effort)
            }
    }

    /// Up to 30 names, most often logged first, then most recent.
    private static func vocabulary(_ history: [LocalWorkoutPlanner.HistorySession]) -> [String] {
        var counts: [String: (name: String, count: Int, last: Date)] = [:]
        for session in history {
            for exercise in session.exercises {
                let key = exercise.name.lowercased()
                let entry = counts[key] ?? (exercise.name, 0, .distantPast)
                counts[key] = (entry.name, entry.count + 1, max(entry.last, session.date))
            }
        }
        return counts.values
            .sorted { $0.count != $1.count ? $0.count > $1.count : ($0.last != $1.last ? $0.last > $1.last : $0.name < $1.name) }
            .prefix(30).map(\.name)
    }

    /// "Today is Monday, December 14."
    private static func weekdayText(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEEE, MMMM d"
        return "Today is \(formatter.string(from: date))."
    }
}
