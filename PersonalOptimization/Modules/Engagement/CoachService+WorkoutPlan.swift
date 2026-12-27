import Foundation
import SwiftData
import os

extension CoachService {
    // MARK: - Workout of the day (Coach v2)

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
        } catch ClaudeAPIError.missingAPIKey, ClaudeAPIError.consentRequired, ClaudeAPIError.budgetExceeded {
            // No key, sharing with Anthropic not allowed, or the day's AI
            // allowance is off or used up: the local plan is the plan, with
            // no "coach offline" note. Each is the person's own setting.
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

    /// Today's prescription if one exists (any status). Used by TrainView to render
    /// the prescribed-workout card.
    func todaysPrescription() -> PrescribedWorkout? {
        existingPrescription(for: jstCalendar().startOfDay(for: now()))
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

    // MARK: - JSON parsing (Coach v2 outputs)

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
}
