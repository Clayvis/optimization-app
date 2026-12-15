import Foundation
import SwiftData
import os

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

enum CoachServiceError: LocalizedError {
    case missingAPIKey
    case workoutAlreadyStarted
    case generationFailed(Error)

    var errorDescription: String? {
        switch self {
        case .workoutAlreadyStarted: return "Finish your current suggested workout before replacing its plan."
        case .missingAPIKey: return "Anthropic API key is not set. Add it in Settings."
        case .generationFailed(let underlying): return "Coach insight failed: \(underlying.localizedDescription)"
        }
    }
}

@MainActor
final class CoachService {
    private let modelContext: ModelContext
    private let timezone: TimeZone
    private let api: CoachAPIInvoking
    private let now: () -> Date
    private let logger = Logger.coach

    /// One day in seconds. Cache TTL.
    private let cacheTTL: TimeInterval = 24 * 60 * 60

    init(modelContext: ModelContext,
         timezone: TimeZone = TimeZone.current,
         api: CoachAPIInvoking = LiveCoachAPI(),
         now: @escaping () -> Date = Date.init) {
        self.modelContext = modelContext
        self.timezone = timezone
        self.api = api
        self.now = now
    }

    /// Returns a cached insight if one exists in the last 24h. Otherwise hits the
    /// Claude API and persists the result. Returns CoachInsight without throwing
    /// on cache hit; on API failure throws CoachServiceError.
    func todayInsight() async throws -> CoachInsight {
        if let cached = mostRecentInsight(), now().timeIntervalSince(cached.generatedAt) < cacheTTL {
            return cached
        }
        return try await generateAndPersist(refresh: false)
    }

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

    private func gatherFullContext(profile: UserProfile,
                                   historicalRange: DateRange?,
                                   planning: WorkoutPlanningContext?) -> CoachContextV2 {
        let today = gatherContext(profile: profile)
        let range = historicalRange ?? DateRange.lastNDays(30, asOf: now(), timezone: timezone)
        let trends = TrendAnalyticsService(
            modelContext: modelContext,
            timezone: timezone,
            // MARK: try? justified - bundled resource; nil falls back to defaults.
            hydrationTargets: try? ScheduleConfigLoader.loadCached().hydrationTargetsOz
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

    /// The note on a plan built locally because the coach failed or replied
    /// with something unusable.
    static let offlineNote = "Coach offline, built from your history"
    /// The note when the coach's plan had nothing left after the Achilles limits.
    static let restrictedNote = "Coach plan did not fit your limits, built from your history"

    /// Callers waiting for a plan request already in flight, per store and
    /// day. Today's hero and the plan card each make their own CoachService
    /// and can ask at the same moment; one coach call serves both.
    private struct PlanRequestKey: Hashable {
        let store: ObjectIdentifier
        let day: Date
    }
    private static var planRequestWaiters: [PlanRequestKey: [CheckedContinuation<Void, Never>]] = [:]

    /// Generates and persists today's PrescribedWorkout, idempotent per day:
    /// a second call returns the day's newest row, except that a plan still
    /// suggested (not started) is rebuilt when today's recovery verdict,
    /// time budget or Achilles limits no longer match what it was built for.
    ///
    /// With no API key the plan comes from LocalWorkoutPlanner (`modelUsed`
    /// "local-rules"). When the coach call fails, or its reply is not a JSON
    /// object with a known workout type, or a lift template fails validation,
    /// the local plan is saved with the note "Coach offline, built from your
    /// history" instead (never a silent rest day). Coach plans pass through
    /// PrescriptionGuard (recovery and Achilles limits) before saving. A rest
    /// verdict saves the local rest day without asking the coach (the guard
    /// would turn any reply into rest).
    ///
    /// One request per day runs at a time: a caller arriving while another
    /// builds today's plan waits for it, then decides again (it gets the
    /// saved plan unless the inputs changed meanwhile), so two cards never
    /// pay for two coach calls.
    /// - Throws: `CoachServiceError.workoutAlreadyStarted` when a started plan
    ///   would be replaced; `CancellationError` when the calling task was
    ///   cancelled during the coach call (nothing is saved) or while waiting;
    ///   SwiftData save errors.
    func prescribeTodaysWorkout(profile: UserProfile? = nil,
                                forceRefresh: Bool = false) async throws -> PrescribedWorkout {
        let key = PlanRequestKey(store: ObjectIdentifier(modelContext.container),
                                 day: jstCalendar().startOfDay(for: now()))
        while Self.planRequestWaiters[key] != nil {
            await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                Self.planRequestWaiters[key, default: []].append(waiter)
            }
        }
        try Task.checkCancellation()
        Self.planRequestWaiters[key] = []
        defer {
            for waiter in Self.planRequestWaiters.removeValue(forKey: key) ?? [] { waiter.resume() }
        }
        return try await buildTodaysWorkout(profile: profile, forceRefresh: forceRefresh)
    }

    /// The body of `prescribeTodaysWorkout`, run by one caller at a time.
    private func buildTodaysWorkout(profile: UserProfile?,
                                    forceRefresh: Bool) async throws -> PrescribedWorkout {
        let resolvedProfile = profile ?? ensureProfile()
        let cal = jstCalendar()
        let today = cal.startOfDay(for: now())
        var planning: WorkoutPlanningContext?

        if !forceRefresh, let existing = existingPrescription(for: today) {
            guard existing.status == .suggested, existing.sessionUUID == nil,
                  let built = WorkoutPlan.Template.read(existing.template).generatedWith else { return existing }
            let current = WorkoutPlanningContext.make(modelContext: modelContext, profile: resolvedProfile,
                                                      asOf: now(), calendar: cal)
            guard built != current.fingerprint else { return existing }
            logger.info("Rebuilding today's plan: recovery, time budget or Achilles limits changed")
            planning = current
        }
        if let existing = existingPrescription(for: today), existing.sessionUUID != nil, existing.status != .completed {
            throw CoachServiceError.workoutAlreadyStarted
        }

        let inputs = planning ?? WorkoutPlanningContext.make(modelContext: modelContext, profile: resolvedProfile,
                                                             asOf: now(), calendar: cal)
        if inputs.input.readiness == .rest {
            // PrescriptionGuard turns any plan into a rest day on a rest
            // verdict, so the coach is not asked (and not billed).
            return try saveLocalPlan(inputs, note: nil, tokens: 0, day: today)
        }
        let context = gatherFullContext(profile: resolvedProfile, historicalRange: nil, planning: inputs)
        let systemPrompt = CoachPrompts.system(
            for: .prescribeWorkout,
            style: resolvedProfile.motivationStyle,
            customStylePrompt: resolvedProfile.customStylePrompt
        )
        let response: ClaudeAPIClient.Response
        do {
            response = try await api.complete(
                model: resolvedProfile.anthropicModel,
                systemPrompt: systemPrompt,
                userPrompt: context.summaryForPrompt,
                maxTokens: CoachPrompts.defaultMaxTokens(for: .prescribeWorkout)
            )
        } catch ClaudeAPIError.missingAPIKey {
            return try saveLocalPlan(inputs, note: nil, tokens: 0, day: today)
        } catch {
            // A cancelled request (the screen went away, or a newer request
            // replaced it) saves nothing; the next request builds the plan.
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            logger.error("Coach prescription failed, using the local plan: \(error.localizedDescription, privacy: .public)")
            return try saveLocalPlan(inputs, note: Self.offlineNote, tokens: 0, day: today)
        }

        guard let coachPlan = Self.parsePrescription(response.text) else {
            logger.warning("Coach prescription unusable (malformed, truncated or invalid); using the local plan")
            return try saveLocalPlan(inputs, note: Self.offlineNote, tokens: response.totalTokens, day: today)
        }
        var guarded = PrescriptionGuard.apply(coachPlan, context: inputs.guardContext)
        if guarded.kind.isLift, (guarded.template.exercises ?? []).isEmpty {
            return try saveLocalPlan(inputs, note: Self.restrictedNote, tokens: response.totalTokens, day: today)
        }
        guarded.template.source = "coach"
        let saved = try save(guarded, fingerprint: inputs.fingerprint, model: resolvedProfile.anthropicModel,
                             tokens: response.totalTokens, day: today)
        logger.info("Prescription generated type=\(saved.workoutTypeRaw, privacy: .public) tokens=\(response.totalTokens, privacy: .public)")
        return saved
    }

    /// The local plan for today, saved like a coach plan. `note` marks a
    /// fallback (shown on the card and before the rationale).
    private func saveLocalPlan(_ planning: WorkoutPlanningContext, note: String?, tokens: Int,
                               day: Date) throws -> PrescribedWorkout {
        var plan = LocalWorkoutPlanner.plan(planning.input)
        if let note {
            plan.template.note = note
            plan.rationale = "\(note). \(plan.rationale)"
        }
        let saved = try save(plan, fingerprint: planning.fingerprint, model: LocalWorkoutPlanner.source,
                             tokens: tokens, day: day)
        logger.info("Local plan saved type=\(saved.workoutTypeRaw, privacy: .public) fallback=\(note != nil, privacy: .public)")
        return saved
    }

    /// Writes `plan` as the day's prescription. A finished plan keeps its row
    /// and workout link (a new row is added beside it); otherwise the day's
    /// row is updated. Rechecks the started-plan guard, since the coach call
    /// suspends and another screen may have started the plan meanwhile.
    private func save(_ plan: WorkoutPlan, fingerprint: WorkoutPlan.Fingerprint, model: String, tokens: Int,
                      day: Date) throws -> PrescribedWorkout {
        let current = existingPrescription(for: day)
        if let current, current.sessionUUID != nil, current.status != .completed {
            throw CoachServiceError.workoutAlreadyStarted
        }
        let type = PrescribedWorkoutType(rawValue: plan.kind.rawValue) ?? .rest
        var template = plan.template
        template.generatedWith = fingerprint
        let json = try template.jsonString()
        let prescription: PrescribedWorkout
        if current?.sessionUUID != nil {
            prescription = PrescribedWorkout(generatedAt: now(), forDate: day, workoutType: type)
            modelContext.insert(prescription)
        } else {
            prescription = upsertPrescription(for: day)
        }
        prescription.generatedAt = now()
        prescription.workoutTypeRaw = type.rawValue
        prescription.template = json
        prescription.rationale = plan.rationale
        prescription.creativeTitle = plan.title
        prescription.statusRaw = PrescribedWorkoutStatus.suggested.rawValue
        prescription.tokenUsage = tokens
        prescription.modelUsed = model
        try modelContext.save()
        return prescription
    }

    /// Generates 0-1 ScheduleSuggestion rows based on detected patterns. Returns the
    /// rows persisted this call. Skips API call entirely when no patterns clear the
    /// confidence threshold (saves cost on quiet weeks).
    func suggestScheduleOptimizations(profile: UserProfile? = nil,
                                      lookbackDays: Int = 30) async throws -> [ScheduleSuggestion] {
        let resolvedProfile = profile ?? ensureProfile()
        let range = DateRange.lastNDays(lookbackDays, asOf: now(), timezone: timezone)
        let trends = TrendAnalyticsService(
            modelContext: modelContext,
            timezone: timezone,
            // MARK: try? justified - bundled resource; nil falls back to defaults.
            hydrationTargets: try? ScheduleConfigLoader.loadCached().hydrationTargetsOz
        )
        let patterns = trends.patternsDetected(over: range, minConfidence: 0.5)
        guard !patterns.isEmpty else {
            logger.info("Schedule suggestions skipped — no patterns above threshold")
            return []
        }

        let context = gatherFullContext(profile: resolvedProfile, historicalRange: range)
        let patternsBlock = patterns.prefix(3).map {
            "- [\($0.patternType.rawValue) conf=\(String(format: "%.2f", $0.confidence))] \($0.summary)"
        }.joined(separator: "\n")

        // M4.1: feed rejected-proposal memory into the prompt so the same
        // bad suggestion never re-surfaces. CoachMemoryService auto-prunes
        // expired rows on read; empty list yields an empty rejection block.
        let memoryService = CoachMemoryService(modelContext: modelContext)
        let rejected = memoryService.active(asOf: now())
            .filter { $0.key.hasPrefix("rejected_suggestion_") }
            .prefix(8)
            .map { "- \($0.value)" }
            .joined(separator: "\n")
        let rejectedBlock: String
        if rejected.isEmpty {
            rejectedBlock = ""
        } else {
            rejectedBlock = "\n\n=== Previously rejected (do not repeat) ===\n\(rejected)"
        }

        let userPrompt = """
        \(context.summaryForPrompt)

        === Detected patterns ===
        \(patternsBlock)\(rejectedBlock)
        """

        let systemPrompt = CoachPrompts.system(
            for: .suggestSchedule,
            style: resolvedProfile.motivationStyle,
            customStylePrompt: resolvedProfile.customStylePrompt
        )
        let response: ClaudeAPIClient.Response
        do {
            response = try await api.complete(
                model: resolvedProfile.anthropicModel,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                maxTokens: CoachPrompts.defaultMaxTokens(for: .suggestSchedule)
            )
        } catch ClaudeAPIError.missingAPIKey {
            throw CoachServiceError.missingAPIKey
        } catch {
            throw CoachServiceError.generationFailed(error)
        }

        let parsed = parseSuggestion(jsonText: response.text)
        guard let parsed else {
            logger.warning("Schedule suggestion parse failed; skipping persistence")
            return []
        }
        let rationaleData = patterns.prefix(3).map { "\($0.patternType.rawValue):\(String(format: "%.2f", $0.confidence))" }.joined(separator: ",")
        let suggestion = ScheduleSuggestion(
            generatedAt: now(),
            summary: parsed.summary,
            detail: parsed.detail,
            changeType: parsed.changeType,
            changePayload: parsed.changePayloadJSON,
            rationaleData: rationaleData
        )
        modelContext.insert(suggestion)
        try? modelContext.save()  // MARK: try? save() is best-effort — failures surface via os_log; in-memory state already updated.
        logger.info("Schedule suggestion persisted change=\(parsed.changeType.rawValue, privacy: .public) tokens=\(response.totalTokens, privacy: .public)")
        return [suggestion]
    }

    /// Generates a WeeklyProgram for the upcoming week. Idempotent per
    /// `weekStartDate` (`programWeekStart`: next Monday on a Sunday, this
    /// week's Monday otherwise).
    func generateWeeklyProgrammingPass(profile: UserProfile? = nil,
                                       forceRefresh: Bool = false) async throws -> WeeklyProgram {
        let resolvedProfile = profile ?? ensureProfile()
        let weekStart = Self.programWeekStart(for: now(), calendar: jstCalendar())

        if !forceRefresh, let existing = existingWeeklyProgram(weekStart: weekStart) {
            return existing
        }

        let context = gatherFullContext(profile: resolvedProfile)
        let systemPrompt = CoachPrompts.system(
            for: .weeklyProgram,
            style: resolvedProfile.motivationStyle,
            customStylePrompt: resolvedProfile.customStylePrompt
        )
        let response: ClaudeAPIClient.Response
        do {
            response = try await api.complete(
                model: resolvedProfile.anthropicModel,
                systemPrompt: systemPrompt,
                userPrompt: context.summaryForPrompt,
                maxTokens: CoachPrompts.defaultMaxTokens(for: .weeklyProgram)
            )
        } catch ClaudeAPIError.missingAPIKey {
            throw CoachServiceError.missingAPIKey
        } catch {
            throw CoachServiceError.generationFailed(error)
        }

        let parsed = parseWeeklyProgram(jsonText: response.text)
        let program = upsertWeeklyProgram(weekStart: weekStart)
        program.generatedAt = now()
        program.programJSON = parsed.programJSON
        program.coachNarrative = parsed.narrative
        program.statusRaw = WeeklyProgramStatus.active.rawValue
        program.tokenUsage = response.totalTokens
        program.modelUsed = resolvedProfile.anthropicModel
        try? modelContext.save()  // MARK: try? save() is best-effort — failures surface via os_log; in-memory state already updated.
        logger.info("Weekly program generated weekStart=\(weekStart, privacy: .public) tokens=\(response.totalTokens, privacy: .public)")
        return program
    }

    /// Today's prescription if one exists (any status). Used by TrainView to render
    /// the prescribed-workout card.
    func todaysPrescription() -> PrescribedWorkout? {
        existingPrescription(for: jstCalendar().startOfDay(for: now()))
    }

    /// Pending schedule suggestions (status == .pending), newest first.
    func pendingScheduleSuggestions(limit: Int = 5) -> [ScheduleSuggestion] {
        var descriptor = FetchDescriptor<ScheduleSuggestion>(
            sortBy: [SortDescriptor(\.generatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit * 4
        let pendingRaw = ScheduleSuggestionStatus.pending.rawValue
        let all = modelContext.fetchOrEmpty(descriptor)
        return Array(all.filter { $0.statusRaw == pendingRaw }.prefix(limit))
    }

    /// The weekly program for the week `programWeekStart` names, if any.
    func activeWeeklyProgram() -> WeeklyProgram? {
        existingWeeklyProgram(weekStart: Self.programWeekStart(for: now(), calendar: jstCalendar()))
    }

    /// The Monday a weekly program covers: on Sunday the coming week (the
    /// Sunday pass plans ahead), on other days this week's Monday.
    static func programWeekStart(for date: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: date)
        let weekday = ProtocolRules.isoWeekday(for: today, calendar: calendar)
        let delta = weekday == 7 ? 1 : 1 - weekday
        return calendar.date(byAdding: .day, value: delta, to: today) ?? today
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

    /// The day's newest prescription, the same one the suggestion card shows.
    /// A completed suggestion keeps its row (and its workout link) when a new
    /// plan is generated, so a day can hold several; without the sort, the
    /// started-plan guard could check the finished row and replace a live one.
    private func existingPrescription(for day: Date) -> PrescribedWorkout? {
        var descriptor = FetchDescriptor<PrescribedWorkout>(
            predicate: #Predicate<PrescribedWorkout> { $0.forDate == day },
            sortBy: [SortDescriptor(\.generatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return modelContext.fetchFirstOrNil(descriptor)
    }

    private func upsertPrescription(for day: Date) -> PrescribedWorkout {
        if let existing = existingPrescription(for: day) { return existing }
        let new = PrescribedWorkout(generatedAt: now(), forDate: day, workoutType: .rest)
        modelContext.insert(new)
        return new
    }

    private func existingWeeklyProgram(weekStart: Date) -> WeeklyProgram? {
        let descriptor = FetchDescriptor<WeeklyProgram>(
            predicate: #Predicate<WeeklyProgram> { $0.weekStartDate == weekStart }
        )
        return modelContext.fetchFirstOrNil(descriptor)
    }

    private func upsertWeeklyProgram(weekStart: Date) -> WeeklyProgram {
        if let existing = existingWeeklyProgram(weekStart: weekStart) { return existing }
        let new = WeeklyProgram(weekStartDate: weekStart, generatedAt: now())
        modelContext.insert(new)
        return new
    }

    private func isoWeekday(for date: Date) -> Int {
        let raw = jstCalendar().component(.weekday, from: date)
        return raw == 1 ? 7 : raw - 1
    }

    // MARK: - JSON parsing (Coach v2 outputs)

    private struct ParsedSuggestion {
        var summary: String
        var detail: String
        var changeType: ScheduleSuggestionChangeType
        var changePayloadJSON: String
    }

    private struct ParsedWeeklyProgram {
        var narrative: String
        var programJSON: String
    }

    /// The JSON object in a coach reply: from the first "{" to the last "}",
    /// so a code fence or a sentence around it does not break parsing. Nil
    /// when there is no such span.
    static func jsonObjectText(_ text: String) -> String? {
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close else { return nil }
        return String(text[open...close])
    }

    /// A coach reply as a plan, or nil when it cannot be used: not a JSON
    /// object (including a reply cut off mid-object), an unknown workout
    /// type, or a lift whose template fails SuggestedLiftPlan's validation.
    /// "reasons" and "estimatedMinutes" are read at the top level or in the
    /// template.
    static func parsePrescription(_ text: String) -> WorkoutPlan? {
        guard let objectText = jsonObjectText(text), let data = objectText.data(using: .utf8),
              // MARK: try? justified - an unreadable reply is the expected failure; the caller falls back to the local plan.
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let typeRaw = object["workoutType"] as? String,
              let kind = WorkoutPlan.Kind(rawValue: typeRaw) else { return nil }
        let templateObject = object["template"] as? [String: Any] ?? [:]
        // MARK: try? justified - a dictionary from JSONSerialization always re-encodes; nil falls back to the local plan.
        guard let templateData = try? JSONSerialization.data(withJSONObject: templateObject),
              let templateText = String(data: templateData, encoding: .utf8) else { return nil }
        var template = WorkoutPlan.Template.read(templateText)
        if kind.isLift {
            // MARK: try? justified - a lift that fails validation is replaced by the local plan.
            guard let lift = try? SuggestedLiftPlan.decode(templateJSON: templateText) else { return nil }
            template.exercises = lift.exercises.map { exercise in
                WorkoutPlan.Exercise(name: exercise.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                     muscleGroup: exercise.muscleGroup ?? MuscleGroup.classify(exercise.name),
                                     sets: exercise.sets, repsMin: exercise.reps, repsMax: exercise.repsMax ?? exercise.reps,
                                     rir: exercise.rir, weightLbs: exercise.weightLbs, restSec: exercise.restSec,
                                     note: exercise.note)
            }
        } else {
            template.exercises = nil
        }
        let reasons = ((object["reasons"] as? [String]) ?? template.reasons ?? []).map(cleanReason).filter { !$0.isEmpty }
        template.reasons = reasons.isEmpty ? nil : Array(reasons.prefix(PrescriptionGuard.maxReasons))
        if let minutes = object["estimatedMinutes"] as? Int, minutes > 0 { template.estimatedMinutes = minutes }
        if template.estimatedMinutes == nil, let exercises = template.exercises {
            template.estimatedMinutes = WorkoutPlan.estimatedMinutes(for: exercises)
        }
        template.note = nil
        template.generatedWith = nil
        let title = ((object["creativeTitle"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rationale = ((object["rationale"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return WorkoutPlan(kind: kind, title: title, rationale: rationale, template: template)
    }

    /// One short reason line: trimmed, no em dashes.
    private static func cleanReason(_ text: String) -> String {
        text.replacingOccurrences(of: " \u{2014} ", with: ", ").replacingOccurrences(of: "\u{2014}", with: ", ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func parseSuggestion(jsonText: String) -> ParsedSuggestion? {
        let cleaned = stripCodeFences(jsonText)
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],  // MARK: try? justified - best-effort decode/fetch; nil result is acceptable.
              let summary = obj["summary"] as? String,
              let detail = obj["detail"] as? String,
              let typeRaw = obj["changeType"] as? String else {
            return nil
        }
        let changeType: ScheduleSuggestionChangeType = {
            switch typeRaw {
            case "shift_block": return .shiftBlock
            case "add_block":   return .addBlock
            case "remove_block": return .removeBlock
            case "merge":        return .mergeBlocks
            case "split":        return .splitBlock
            default:             return .shiftBlock
            }
        }()
        var payloadJSON = "{}"
        if let payload = obj["changePayload"],
           let payloadData = try? JSONSerialization.data(withJSONObject: payload),  // MARK: try? justified - best-effort decode/fetch; nil result is acceptable.
           let payloadString = String(data: payloadData, encoding: .utf8) {
            payloadJSON = payloadString
        }
        return ParsedSuggestion(
            summary: summary,
            detail: detail,
            changeType: changeType,
            changePayloadJSON: payloadJSON
        )
    }

    private func parseWeeklyProgram(jsonText: String) -> ParsedWeeklyProgram {
        let cleaned = stripCodeFences(jsonText)
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {  // MARK: try? justified - best-effort decode/fetch; nil result is acceptable.
            return ParsedWeeklyProgram(
                narrative: jsonText.trimmingCharacters(in: .whitespacesAndNewlines),
                programJSON: "{}"
            )
        }
        let narrative = (obj["narrative"] as? String) ?? ""
        var programJSON = "{}"
        if let days = obj["days"],
           let daysData = try? JSONSerialization.data(withJSONObject: days),  // MARK: try? justified - best-effort decode/fetch; nil result is acceptable.
           let daysString = String(data: daysData, encoding: .utf8) {
            programJSON = daysString
        }
        return ParsedWeeklyProgram(narrative: narrative, programJSON: programJSON)
    }

    private func stripCodeFences(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let fenceLeading = "```json"
        let fenceLeading2 = "```"
        if s.hasPrefix(fenceLeading) { s = String(s.dropFirst(fenceLeading.count)) }
        else if s.hasPrefix(fenceLeading2) { s = String(s.dropFirst(fenceLeading2.count)) }
        if s.hasSuffix("```") { s = String(s.dropLast(3)) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Forces a fresh API call, increments refreshCount on the existing cached row
    /// (or creates a new one if none yet today).
    func refresh() async throws -> CoachInsight {
        return try await generateAndPersist(refresh: true)
    }

    /// The latest cached insight if any, regardless of age. Used by views to render
    /// stale content with a "last updated X hours ago" hint while a refresh runs.
    func cachedInsight() -> CoachInsight? {
        mostRecentInsight()
    }

    // MARK: - Internals

    private func generateAndPersist(refresh: Bool) async throws -> CoachInsight {
        let profile = ensureProfile()
        let context = gatherContext(profile: profile)
        let style = profile.motivationStyle
        let customStylePrompt = profile.customStylePrompt
        let model = profile.anthropicModel
        let systemPrompt = Self.systemPrompt(style: style, customStylePrompt: customStylePrompt)

        let response: ClaudeAPIClient.Response
        do {
            response = try await api.complete(
                model: model,
                systemPrompt: systemPrompt,
                userPrompt: context.summaryForPrompt,
                maxTokens: 256
            )
        } catch ClaudeAPIError.missingAPIKey {
            throw CoachServiceError.missingAPIKey
        } catch {
            throw CoachServiceError.generationFailed(error)
        }

        let trimmed = response.text.trimmingCharacters(in: .whitespacesAndNewlines)

        let cal = jstCalendar()
        let today = cal.startOfDay(for: now())
        if refresh, let existing = mostRecentInsight(), cal.isDate(existing.generatedAt, inSameDayAs: today) {
            existing.generatedAt = now()
            existing.insightText = trimmed
            existing.contextSummary = context.summaryForPrompt
            existing.tokenUsage = response.totalTokens
            existing.refreshCount += 1
            try? modelContext.save()  // MARK: try? save() is best-effort — failures surface via os_log; in-memory state already updated.
            logger.info("Coach insight refreshed; tokens=\(response.totalTokens, privacy: .public) refreshCount=\(existing.refreshCount, privacy: .public)")
            return existing
        }

        let insight = CoachInsight(
            generatedAt: now(),
            insightText: trimmed,
            contextSummary: context.summaryForPrompt,
            tokenUsage: response.totalTokens,
            refreshCount: 0
        )
        modelContext.insert(insight)
        try? modelContext.save()  // MARK: try? save() is best-effort — failures surface via os_log; in-memory state already updated.
        logger.info("Coach insight generated; tokens=\(response.totalTokens, privacy: .public)")
        return insight
    }

    private func mostRecentInsight() -> CoachInsight? {
        var descriptor = FetchDescriptor<CoachInsight>(
            sortBy: [SortDescriptor(\.generatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return modelContext.fetchFirstOrNil(descriptor)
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
        let startMin = profile.fastWindowStartHour * 60
        let endMin = profile.fastWindowEndHour * 60
        let inFast: Bool = {
            if startMin > endMin {
                return nowMin >= startMin || nowMin < endMin
            }
            return nowMin >= startMin && nowMin < endMin
        }()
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

    private func ensureProfile() -> UserProfile {
        if let existing = modelContext.fetchFirstOrNil(FetchDescriptor<UserProfile>()) {
            return existing
        }
        let p = UserProfile()
        modelContext.insert(p)
        try? modelContext.save()  // MARK: try? save() is best-effort — failures surface via os_log; in-memory state already updated.
        return p
    }

    private func jstCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        return cal
    }

    /// System prompt is locked per M3.6_SPEC. Style placeholder is filled from profile.
    static func systemPrompt(style: String, customStylePrompt: String?) -> String {
        let resolvedStyle: String = {
            if style == "custom", let custom = customStylePrompt, !custom.isEmpty {
                return "custom: \(custom)"
            }
            return style
        }()
        return """
        You are a holistic optimizer combining the perspectives of a strength coach,
        nutritionist, and life coach. Read the user's day-in-context and produce
        ONE concise insight (max 80 words).

        Style: \(resolvedStyle).

        Rules:
        - No filler. No motivational platitudes. No em dashes.
        - Anchor advice to specific data points from the context.
        - Identity framing: speak to who they are, not what they did.
        - One actionable nudge, max.
        - If their data shows they need rest, prescribe rest.
        """
    }
}

// MARK: - API protocol for tests

protocol CoachAPIInvoking: Sendable {
    func complete(model: String,
                  systemPrompt: String,
                  userPrompt: String,
                  maxTokens: Int) async throws -> ClaudeAPIClient.Response
}

struct LiveCoachAPI: CoachAPIInvoking {
    func complete(model: String,
                  systemPrompt: String,
                  userPrompt: String,
                  maxTokens: Int) async throws -> ClaudeAPIClient.Response {
        try await ClaudeAPIClient.shared.complete(
            model: model,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            maxTokens: maxTokens
        )
    }
}
