import Foundation
import SwiftData
import os

extension CoachService {
    // MARK: - Coach v2 (M3.7)

    /// Builds the full v2 context (M3.6 today snapshot + historical summary + goals
    /// + equipment + restrictions + minutes-available + temperature stub), plus
    /// the workout-of-the-day inputs: weekday, today's scheduled training, the
    /// time budget, 14 days of training with top sets and muscle recency, and
    /// the user's exercise names.
    func gatherFullContext(profile: UserProfile,
                           historicalRange: DateRange? = nil) -> CoachContextV2 {
        gatherFullContext(profile: profile, historicalRange: historicalRange, planning: nil)
    }

    func gatherFullContext(profile: UserProfile,
                                   historicalRange: DateRange?,
                                   planning: WorkoutPlanningContext?) -> CoachContextV2 {
        let today = gatherContext(profile: profile)
        let range = historicalRange ?? DateRange.lastNDays(30, asOf: now(), timezone: timezone)
        let trends = TrendAnalyticsService(
            modelContext: modelContext,
            timezone: timezone,
            // MARK: try? justified - bundled resource; nil falls back to defaults.
            hydrationTargets: try? ScheduleConfigLoader.loadCached().hydrationTargetsOz
                .followingSchedule(modelContext: modelContext)
        )
        let historical = trends.summaryForCoach(over: range)

        let secondary = profile.secondaryGoalsCSV
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let restrictions = profile.restrictionsCSV
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        let memoryService = CoachMemoryService(modelContext: modelContext)
        let userMemoryBlock = memoryService.summaryForCoach() + "\n"
            + InBodyService.coachContext(context: modelContext, profile: profile, asOf: now())
        let recentInsightsBlock = recentInsightsSummary()
        let lapseNote = lapseStateNote()
        // One load summary (before today) feeds the coach line, the recovery
        // verdict and the workout planner, so the prompt and the gate agree.
        let planning = planning ?? WorkoutPlanningContext.make(modelContext: modelContext, profile: profile,
                                                               asOf: now(), calendar: jstCalendar())
        let trainingLoad = planning.trainingLoad
        let recoveryNote = recoveryStateNote(planning.recovery)
        let personaBlock = PersonaService(modelContext: modelContext).promptContextBlock()

        var context = CoachContextV2(
            today: today,
            historical: historical,
            primaryGoal: profile.primaryGoal,
            secondaryGoals: secondary,
            equipmentAccess: profile.equipmentAccess,
            weeklyTrainingTargetSessions: profile.weeklyTrainingTargetSessions,
            restrictions: restrictions,
            minutesAvailableToday: minutesAvailableToday(),
            temperatureF: nil,
            userMemoryBlock: userMemoryBlock,
            recentInsightsBlock: recentInsightsBlock,
            lapseStateNote: lapseNote,
            recoveryNote: recoveryNote,
            activeWorkoutNote: WorkoutPresenceService.shared.coachSummary,
            personaBlock: personaBlock,
            trainingLoadNote: Self.trainingLoadLine(trainingLoad)
        )
        context.weekdayText = planning.weekdayText
        context.scheduledTrainingNote = planning.scheduledText
        context.workoutTimeBudgetMinutes = planning.input.timeBudgetMinutes
        context.trainingHistoryBlock = planning.historyBlock
        context.exerciseVocabulary = planning.vocabulary
        context.fastingPlanNote = FastingPlan.read(from: profile).coachLine
        context.hydrationNote = HydrationService.forUser(modelContext: modelContext).coachSummary(asOf: now())
        return context
    }

    /// One context line: the 7-day load, the 4-week weekly average, the ratio
    /// and its flag, yesterday's load, plus today's when the user already
    /// trained. Empty when no workout has an effort record in the last 4 weeks
    /// and none today.
    static func trainingLoadLine(_ summary: TrainingLoad.Summary) -> String {
        guard summary.hasHistory || summary.todayLoad > 0 else { return "" }
        var line = TrainingLoad.coachSummary(summary)
        if summary.todayLoad > 0 {
            line += " Today so far \(TrainingLoad.loadText(summary.todayLoad))."
        }
        return line
    }

    /// Pulls the 3 most recent persisted CoachInsight rows and compresses
    /// each into a one-line bullet so the Coach prompt can reference them.
    /// Empty when there's no history yet.
    private func recentInsightsSummary() -> String {
        var descriptor = FetchDescriptor<CoachInsight>(
            sortBy: [SortDescriptor(\.generatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 3
        let rows = modelContext.fetchOrEmpty(descriptor)
        guard !rows.isEmpty else { return "" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return rows.reversed().map { insight in
            let date = formatter.string(from: insight.generatedAt)
            // Keep each bullet under ~140 chars to avoid blowing the prompt.
            let trimmed = String(insight.insightText.prefix(140))
            return "- (\(date)) \(trimmed)"
        }.joined(separator: "\n")
    }

    /// Composes a short note about today's lapse status, if any, so the
    /// Coach can warm the message rather than scolding a returning user.
    private func lapseStateNote() -> String {
        let descriptor = FetchDescriptor<LapseEvent>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        let recent = modelContext.fetchOrEmpty(descriptor)
        guard let active = recent.first(where: { $0.resolvedAt == nil }) else { return "" }
        switch active.severity {
        case .soft:
            return "User just had a soft slip (2 days low). Welcome warmly; suggest one small win."
        case .hard:
            return "User is returning from a 5+ day lapse. Soften the message; celebrate showing up. No volume pressure."
        case .crisis:
            return "User has been low-engagement 14+ days. Ask, don't prescribe. Offer to simplify the schedule."
        }
    }

    /// Composes a recovery note when the RecoveryGate flagged a downgrade or
    /// rest day. Lets the prescribe/dailyInsight prompts honor recovery
    /// without each prompt re-deriving the rules.
    private func recoveryStateNote(_ status: RecoveryDetail) -> String {
        switch status.recommendation {
        case .normal:
            return ""
        case .downgrade:
            return "Recovery flag: downgrade today. Reason: \(status.reason). Prescribe deload variant."
        case .rest:
            return "Recovery flag: rest day mandatory. Reason: \(status.reason). Honor the rest; prescribe rest as the work."
        }
    }

    // MARK: - Internal helpers (v2)

    private func minutesAvailableToday() -> Int {
        // Naive heuristic: total minutes of un-blocked time between 06:00 and 22:00,
        // i.e. (16h * 60) minus sum of training/study block durations from today.
        let weekday = isoWeekday(for: now())
        let blocks = (modelContext.fetchOrEmpty(FetchDescriptor<ScheduleBlock>()))
            .filter { $0.dayOfWeek == weekday && !$0.isOverride }
        let blocked = blocks.reduce(0) { acc, block in
            guard let s = ScheduleService.parseTimeToMinutes(block.startTime),
                  let e = ScheduleService.parseTimeToMinutes(block.endTime) else { return acc }
            return acc + max(0, e - s)
        }
        let waking = 16 * 60
        return max(0, waking - blocked)
    }

    private func isoWeekday(for date: Date) -> Int {
        let raw = jstCalendar().component(.weekday, from: date)
        return raw == 1 ? 7 : raw - 1
    }

    func gatherContext(profile: UserProfile) -> CoachContext {
        let cal = jstCalendar()
        let asOf = now()
        let today = cal.startOfDay(for: asOf)

        let summary = DailySummaryService(modelContext: modelContext).todayProtocol(asOf: asOf)
        let counters = modelContext.fetchOrEmpty(FetchDescriptor<StreakCounter>())
        let workout = counters.first { $0.domain == StreakDomain.workout.rawValue }?.currentStreak ?? 0
        let hydration = counters.first { $0.domain == StreakDomain.hydration.rawValue }?.currentStreak ?? 0
        let fasting = counters.first { $0.domain == StreakDomain.fasting.rawValue }?.currentStreak ?? 0
        let learning = counters.first { $0.domain == StreakDomain.learning.rawValue }?.currentStreak ?? 0

        let todayLog = modelContext.fetchOrEmpty(FetchDescriptor<DailyLog>()).first {
            cal.isDate($0.date, inSameDayAs: today)
        }

        let nowMin = (cal.component(.hour, from: asOf)) * 60 + cal.component(.minute, from: asOf)
        let inFast = FastingPlan.read(from: profile).isFasting(atMinute: nowMin)
        let lastFastEnded: Double? = {
            guard let end = todayLog?.fastEnd else { return nil }
            return asOf.timeIntervalSince(end) / 3600
        }()

        let workoutEvents = modelContext.fetchOrEmpty(FetchDescriptor<WorkoutEvent>())
        let weekAgo = cal.date(byAdding: .day, value: -7, to: today) ?? today
        let recentWorkouts = workoutEvents.filter { $0.completed && $0.date >= weekAgo }.count

        let liftSessions = modelContext.fetchOrEmpty(FetchDescriptor<LiftSession>())
        let todaysLifts = liftSessions.filter { cal.isDate($0.date, inSameDayAs: today) }
        let priorMaxLiftVolume = liftSessions.filter { !cal.isDate($0.date, inSameDayAs: today) }
            .map { $0.totalVolumeLbs }.max() ?? 0
        let liftPR = !todaysLifts.isEmpty
            && (todaysLifts.map { $0.totalVolumeLbs }.max() ?? 0) > priorMaxLiftVolume
            && priorMaxLiftVolume > 0

        let swimSessions = modelContext.fetchOrEmpty(FetchDescriptor<SwimSession>())
        let todaysSwims = swimSessions.filter { cal.isDate($0.date, inSameDayAs: today) }
        let priorMaxSwimDist = swimSessions.filter { !cal.isDate($0.date, inSameDayAs: today) }
            .map { $0.totalMeters }.max() ?? 0
        let swimPR = !todaysSwims.isEmpty
            && (todaysSwims.map { $0.totalMeters }.max() ?? 0) > priorMaxSwimDist
            && priorMaxSwimDist > 0

        let mascotState = CharacterStateService.shared.currentState.rawValue

        // Hydration target floor for today: the shared rule (weekday target,
        // raised by today's recorded training), not a local copy of it.
        // MARK: try? justified - best-effort; nil falls back to the 64 oz floor inside ProtocolRules.
        let hydrationTargets = try? ScheduleConfigLoader.loadCached().hydrationTargetsOz
            .followingSchedule(modelContext: modelContext)
        let hydrationTargetMin = ProtocolRules.hydrationTargetMin(for: asOf, targets: hydrationTargets, calendar: cal,
                                                                  modelContext: modelContext)

        let focuses = [OptimizationFocus].fromCSV(profile.optimizationFocusesCSV)
            .map(\.displayName)
        return CoachContext(
            protocolAdherenceText: summary.displayText,
            workoutStreakDays: workout,
            hydrationStreakDays: hydration,
            fastingStreakDays: fasting,
            learningStreakDays: learning,
            fastingActive: inFast,
            lastFastEndedAgoHours: lastFastEnded,
            hydrationOzToday: todayLog?.waterOz ?? 0,
            hydrationTargetMin: hydrationTargetMin,
            sevenDayWorkoutCount: recentWorkouts,
            liftPRSetToday: liftPR,
            swimPRSetToday: swimPR,
            basketballAchillesScore: todayLog?.achillesPain,
            sleepHoursLastNight: todayLog?.sleepHours,
            restingHRToday: todayLog?.restingHR,
            hrvRmssdToday: todayLog?.hrvRmssd,
            stepsToday: todayLog?.stepCount,
            mascotState: mascotState,
            motivationStyle: profile.motivationStyle,
            customStylePrompt: profile.customStylePrompt,
            heartRateRecovery1minBpm: todayLog?.heartRateRecovery1minBpm,
            respiratoryRateToday: todayLog?.respiratoryRate,
            mindfulMinutesToday: todayLog?.mindfulMinutes,
            dietaryKcalToday: todayLog?.dietaryKcal,
            caffeineMgToday: todayLog?.caffeineMg,
            timeInDaylightMinutesToday: todayLog?.timeInDaylightMinutes,
            appleExerciseMinutesToday: todayLog?.appleExerciseMinutes,
            bodyFatPercentage: todayLog?.bodyFatPercentage,
            optimizationFocuses: focuses
        )
    }
}
