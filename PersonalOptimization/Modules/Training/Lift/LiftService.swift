import Foundation
import SwiftData
import os

@MainActor
final class LiftService {
    private let modelContext: ModelContext
    private let templatesFile: LiftTemplatesFile
    private let healthKit: HealthKitServiceProtocol?
    private let logger = Logger.app

    init(modelContext: ModelContext,
         templatesFile: LiftTemplatesFile,
         healthKit: HealthKitServiceProtocol? = nil) {
        self.modelContext = modelContext
        self.templatesFile = templatesFile
        self.healthKit = healthKit
    }

    /// Starts a new LiftSession from the template and pre-populates exercises (no sets yet).
    func startSession(templateName: String, at date: Date = Date()) throws -> LiftSession {
        let template = try LiftTemplatesLoader.template(named: templateName, file: templatesFile)
        return try startSession(template: template, at: date)
    }

    /// Creates an explicit user-started workout from a reviewed suggestion.
    /// Targets are preserved; no suggested set is counted as completed.
    func startSession(template: LiftTemplate, at date: Date = Date(), prescription: PrescribedWorkout? = nil) throws -> LiftSession {
        if let prescription, let id = prescription.sessionUUID {
            let sessions = try modelContext.fetch(FetchDescriptor<LiftSession>())
            if let existing = sessions.first(where: { $0.sessionID == id }) { return existing }
            // The linked session may still be on its way from the Watch. Never duplicate it.
            throw LiftServiceError.linkedSessionUnavailable
        }
        guard !template.exercises.isEmpty,
              template.exercises.allSatisfy({ entry in
                  !entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      && (1...10).contains(entry.targetSets) && (1...40).contains(entry.targetReps)
                      && (entry.targetRepsMax.map { (entry.targetReps...40).contains($0) } ?? true) }) else {
            throw LiftServiceError.invalidPlan
        }
        let previous = try latestCompletedExercises(before: date)
        let session = LiftSession(date: date, template: template.name)
        try modelContext.transaction {
            modelContext.insert(session)
            session.exercises = template.exercises.map { entry in
                // History spelling keeps prefill, progression and quick picks
                // on one exercise ("back squat" from a plan is "Back Squat").
                let match = previous[entry.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
                let exercise = LiftExercise(name: match?.name ?? entry.name, orderIndex: entry.orderIndex)
                let range = Self.progressionRange(for: entry, previous: match)
                exercise.progressionSets = entry.targetSets
                exercise.progressionLowerReps = range.lowerBound
                exercise.progressionUpperReps = range.upperBound
                exercise.session = session
                return exercise
            }
            if let prescription {
                prescription.sessionUUID = session.sessionID
                prescription.status = .accepted
            }
            try modelContext.save()
        }
        logger.info("Started \(template.name, privacy: .public) with \(template.exercises.count, privacy: .public) exercises")
        return session
    }

    /// The plan's rep range when it gives one; otherwise the exercise's own
    /// range from history when the plan's single target falls inside it (a
    /// repeat keeps 10-15 instead of collapsing to 10-10); else the target.
    static func progressionRange(for entry: LiftTemplateExercise, previous: LiftExercise?) -> ClosedRange<Int> {
        if let top = entry.targetRepsMax, top > entry.targetReps { return entry.targetReps...top }
        if let previous {
            let lower = max(1, previous.progressionLowerReps)
            let upper = max(lower, previous.progressionUpperReps)
            if (lower...upper).contains(entry.targetReps) { return lower...upper }
        }
        return entry.targetReps...entry.targetReps
    }

    /// The newest finished-workout exercise per lowercased name, before `date`.
    private func latestCompletedExercises(before date: Date) throws -> [String: LiftExercise] {
        var result: [String: LiftExercise] = [:]
        for exercise in try modelContext.fetch(FetchDescriptor<LiftExercise>()) {
            guard let session = exercise.session, session.durationMinutes > 0, session.date < date else { continue }
            let key = exercise.name.lowercased()
            if let current = result[key], (current.session?.date ?? .distantPast) >= session.date { continue }
            result[key] = exercise
        }
        return result
    }

    /// Adds a custom exercise to the session inline. Marks `isCustom = true` so
    /// downstream analytics and history can distinguish ad-hoc additions from template
    /// exercises. Order index is appended after existing exercises.
    @discardableResult
    func addCustomExercise(in session: LiftSession, name: String) throws -> LiftExercise {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            throw LiftServiceError.invalidExerciseName
        }
        let nextIndex = (session.exercises ?? []).map { $0.orderIndex }.max().map { $0 + 1 } ?? 0
        // Reuse the spelling and targets from the last finished workout with this
        // exercise, so history, prefill and progression stay linked by name.
        let previous = try lastCompletedExercise(named: trimmed, before: session.date)
        let exercise = LiftExercise(name: previous?.name ?? trimmed, orderIndex: nextIndex, isCustom: true)
        if let previous {
            exercise.progressionSets = previous.progressionSets
            exercise.progressionLowerReps = previous.progressionLowerReps
            exercise.progressionUpperReps = previous.progressionUpperReps
        }
        modelContext.insert(exercise)
        var current = session.exercises ?? []
        current.append(exercise)
        session.exercises = current
        try modelContext.save()
        return exercise
    }

    // MARK: - Workouts that change from day to day

    /// Title for a workout built as you go when the user leaves the name blank.
    static let freestyleName = "Workout"

    /// Starts a workout with no exercises; the user adds them as they train.
    func startFreestyleSession(name: String, at date: Date = Date()) throws -> LiftSession {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = LiftSession(date: date, template: trimmed.isEmpty ? Self.freestyleName : trimmed)
        try modelContext.transaction {
            modelContext.insert(session)
            session.exercises = []
            try modelContext.save()
        }
        logger.info("Started \(session.template, privacy: .public) with no exercises")
        return session
    }

    /// Finished workouts with at least one exercise, newest first, one per
    /// title and exercise list so a repeated routine appears once.
    func recentWorkouts(limit: Int = 5, before date: Date = Date()) throws -> [LiftSession] {
        let sessions = try modelContext.fetch(FetchDescriptor<LiftSession>(
            predicate: #Predicate { $0.durationMinutes > 0 && $0.date <= date },
            sortBy: [SortDescriptor(\.date, order: .reverse)]))
        return Self.distinctRoutines(sessions, limit: limit)
    }

    /// From finished sessions sorted newest first: one per title and exercise
    /// list, skipping sessions without exercises, at most `limit`.
    static func distinctRoutines(_ sessions: [LiftSession], limit: Int) -> [LiftSession] {
        var seen = Set<String>()
        var result: [LiftSession] = []
        for session in sessions where result.count < limit {
            let names = (session.exercises ?? []).sorted { $0.orderIndex < $1.orderIndex }.map(\.name)
            guard !names.isEmpty, seen.insert(([session.template] + names).joined(separator: "\u{1F}")).inserted else {
                continue
            }
            result.append(session)
        }
        return result
    }

    /// The routine Train offers next: among recent distinct workouts, the one
    /// whose muscle groups were trained longest ago (RoutineRotation), from
    /// finished sessions sorted newest first.
    static func nextInRotation(_ sessions: [LiftSession], limit: Int = 6) -> LiftSession? {
        let routines = distinctRoutines(sessions, limit: limit)
        func routine(_ session: LiftSession) -> RoutineRotation.Routine {
            RoutineRotation.Routine(date: session.date, exerciseNames: (session.exercises ?? [])
                .filter { !($0.sets ?? []).isEmpty }.map(\.name))
        }
        let trained = RoutineRotation.lastTrained(sessions.prefix(40).map(routine))
        let candidates = routines.map { session in
            RoutineRotation.Routine(date: session.date, exerciseNames: (session.exercises ?? []).map(\.name))
        }
        return RoutineRotation.nextIndex(routines: candidates, lastTrained: trained).map { routines[$0] }
    }

    /// Exercise names with at least one logged set in a finished workout, most
    /// often trained first, then most recent. Feeds the quick picks.
    func recentExerciseNames(limit: Int = 12, excluding: Set<String> = []) throws -> [String] {
        let exercises = try modelContext.fetch(FetchDescriptor<LiftExercise>())
        var counts: [String: (count: Int, last: Date)] = [:]
        for exercise in exercises where !(exercise.sets ?? []).isEmpty {
            guard let session = exercise.session, session.durationMinutes > 0 else { continue }
            let entry = counts[exercise.name] ?? (0, .distantPast)
            counts[exercise.name] = (entry.count + 1, max(entry.last, session.date))
        }
        let excluded = Set(excluding.map { $0.lowercased() })
        return counts.filter { !excluded.contains($0.key.lowercased()) }
            .sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.value.last > $1.value.last }
            .prefix(limit).map(\.key)
    }

    /// A plan that repeats a finished workout: the same exercises in order,
    /// the number of sets performed and the most common rep count. Loads come
    /// from history when sets are added, so nothing performed is copied as done.
    static func template(repeating session: LiftSession) -> LiftTemplate? {
        let exercises = (session.exercises ?? []).sorted { $0.orderIndex < $1.orderIndex }
        guard !exercises.isEmpty else { return nil }
        var entries: [LiftTemplateExercise] = []
        for (index, exercise) in exercises.enumerated() {
            let sets: [LiftSet] = (exercise.sets ?? []).sorted { $0.orderIndex < $1.orderIndex }
            let performedSets: Int = sets.isEmpty ? exercise.progressionSets : sets.count
            let reps: Int = mostCommon(sets.map(\.reps)) ?? exercise.progressionLowerReps
            entries.append(LiftTemplateExercise(name: exercise.name, orderIndex: index,
                                                targetSets: min(10, max(1, performedSets)),
                                                targetReps: min(40, max(1, reps)),
                                                restSeconds: sets.compactMap(\.restSeconds).last))
        }
        return LiftTemplate(name: session.template, focus: "Repeats your \(session.template) workout.", exercises: entries)
    }

    /// The most frequent value; ties go to the larger one. Nil when empty.
    private static func mostCommon(_ values: [Int]) -> Int? {
        var counts: [Int: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        var best: (value: Int, count: Int)?
        for (value, count) in counts {
            if let current = best, current.count > count || (current.count == count && current.value >= value) { continue }
            best = (value, count)
        }
        return best?.value
    }

    /// Finished-workout exercises with this name (without case) before
    /// `date`, newest first.
    private func completedHistory(named name: String, before date: Date) throws -> [LiftExercise] {
        try modelContext.fetch(FetchDescriptor<LiftExercise>())
            .filter { $0.name.caseInsensitiveCompare(name) == .orderedSame
                && ($0.session?.durationMinutes ?? 0) > 0 && ($0.session?.date ?? .distantFuture) < date }
            .sorted { ($0.session?.date ?? .distantPast) > ($1.session?.date ?? .distantPast) }
    }

    /// LiftExercise's model defaults: the range an exercise added by name
    /// (New workout, the watch) has until a plan or the user sets one. Rows
    /// from before SchemaV12 got it from the migration, and a JSON restore
    /// gives it to rows whose export has no range.
    static let defaultRepRange = 10...15

    /// One exercise's sets and targets as ProgressionEngine reads them; nil
    /// without a finished session or a logged set. `lightened` marks a
    /// workout started from a plan lightened for a downgrade day
    /// (`lightenedSessionIDs`). `unchosenRange` marks a stored 10-15 default
    /// nobody chose (`unchosenRangeRows`); when the top set was under 10
    /// reps it gets a range from what was logged (5 x 5 reads as 4-6,
    /// `ProgressionEngine.derivedRange`), so the next target is not 10 reps
    /// at the 5-rep load.
    static func progressionSession(_ exercise: LiftExercise,
                                   lightened: Bool = false,
                                   unchosenRange: Bool = false) -> ProgressionEngine.ExerciseSession? {
        guard let date = exercise.session?.date else { return nil }
        let sets = loggedSets(exercise)
        guard !sets.isEmpty else { return nil }
        var range = storedRange(exercise)
        if unchosenRange, range == defaultRepRange,
           let derived = ProgressionEngine.derivedRange(fromSets: sets, below: defaultRepRange.lowerBound) {
            range = derived
        }
        return ProgressionEngine.ExerciseSession(date: date, sets: sets, plannedSets: max(1, exercise.progressionSets),
                                                 repsMin: range.lowerBound, repsMax: range.upperBound,
                                                 lightened: lightened)
    }

    private static func storedRange(_ exercise: LiftExercise) -> ClosedRange<Int> {
        let lower = max(1, exercise.progressionLowerReps)
        return lower...max(lower, exercise.progressionUpperReps)
    }

    private static func loggedSets(_ exercise: LiftExercise) -> [ProgressionEngine.LoggedSet] {
        (exercise.sets ?? []).map {
            ProgressionEngine.LoggedSet(weightLbs: $0.weightLbs, reps: $0.reps, rir: $0.repsInReserve,
                                        order: $0.orderIndex, restSeconds: $0.restSeconds)
        }
    }

    /// Finished-workout exercises (any names, any order) whose stored range
    /// is still the 10-15 default nobody chose
    /// (`ProgressionEngine.unchosenDefaultRanges`): no row with that name up
    /// to it chose a range. A plan's 10-15 (the row's session is in
    /// `planSessionIDs`, see `planSessionIDs(modelContext:)`), or a Repeat's
    /// 10-15 trained at 10 reps or more, is a choice that
    /// `addCustomExercise` copies forward; a row from before SchemaV12, or
    /// one restored from a JSON backup written before 2026-12-17 (no
    /// `isCustom`), that holds 10-15 but was trained below it
    /// (4 x 5) is not. Sets are read only for rows not added by name and
    /// not from a plan that hold the default, the only rows whose top set
    /// decides.
    static func unchosenRangeRows(_ exercises: [LiftExercise],
                                  planSessionIDs: Set<UUID> = []) -> Set<PersistentIdentifier> {
        var result = Set<PersistentIdentifier>()
        for rows in Dictionary(grouping: exercises, by: { $0.name.lowercased() }).values {
            let ordered = rows.sorted { ($0.session?.date ?? .distantPast) < ($1.session?.date ?? .distantPast) }
            let chain = ordered.map { row in
                let range = storedRange(row)
                let fromPlan = row.session?.sessionID.map(planSessionIDs.contains) ?? false
                let topReps = !row.isCustom && !fromPlan && range == defaultRepRange
                    ? ProgressionEngine.topSet(in: loggedSets(row))?.reps : nil
                return (addedByName: row.isCustom, fromPlan: fromPlan, range: range, topReps: topReps)
            }
            let unchosen = ProgressionEngine.unchosenDefaultRanges(chain, defaultRange: defaultRepRange)
            for (row, isUnchosen) in zip(ordered, unchosen) where isUnchosen { result.insert(row.persistentModelID) }
        }
        return result
    }

    /// Session IDs of workouts started from any coach or planner plan (a
    /// PrescribedWorkout linked to the session). A plan's rep range is a
    /// choice even when its first session missed the bottom of it
    /// (`unchosenRangeRows`). Reads the stored `sessionUUIDString`, which
    /// SwiftData can filter on.
    static func planSessionIDs(modelContext: ModelContext) -> Set<UUID> {
        let started = modelContext.fetchOrEmpty(FetchDescriptor<PrescribedWorkout>(
            predicate: #Predicate { $0.sessionUUIDString != nil }))
        return Set(started.compactMap(\.sessionUUID))
    }

    /// Session IDs of workouts started from a plan built on a downgrade day
    /// (the plan's recorded verdict), whose loads were lightened to 70%,
    /// from plans for `start` or later. Progression does not treat those
    /// sessions as the new baseline. The predicate reads the stored
    /// `sessionUUIDString`: SwiftData cannot read the computed `sessionUUID`
    /// in a predicate and stops the app.
    static func lightenedSessionIDs(modelContext: ModelContext, since start: Date = .distantPast) -> Set<UUID> {
        let started = modelContext.fetchOrEmpty(FetchDescriptor<PrescribedWorkout>(
            predicate: #Predicate { $0.sessionUUIDString != nil && $0.forDate >= start }))
        return Set(started.compactMap { prescription in
            WorkoutPlan.Template.read(prescription.template).generatedWith?.recovery == TrainingReadiness.downgrade.rawValue
                ? prescription.sessionUUID : nil
        })
    }

    /// Today's verdict as recorded on today's plan (its `generatedWith`
    /// fingerprint), normal without one. The watch has no recovery gate, so
    /// its set prefill reads the verdict the phone planned with.
    static func plannedReadiness(on date: Date, modelContext: ModelContext) -> TrainingReadiness {
        let calendar = UserCalendar.current(modelContext: modelContext)
        let day = calendar.startOfDay(for: date)
        let next = calendar.date(byAdding: .day, value: 1, to: day) ?? date
        var descriptor = FetchDescriptor<PrescribedWorkout>(
            predicate: #Predicate { $0.forDate >= day && $0.forDate < next },
            sortBy: [SortDescriptor(\.generatedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let plan = modelContext.fetchFirstOrNil(descriptor),
              let recorded = WorkoutPlan.Template.read(plan.template).generatedWith?.recovery else { return .normal }
        return TrainingReadiness(rawValue: recorded) ?? .normal
    }

    /// The newest finished-workout exercise with this name, compared without case.
    private func lastCompletedExercise(named name: String, before date: Date) throws -> LiftExercise? {
        let exercises = try modelContext.fetch(FetchDescriptor<LiftExercise>())
        return exercises
            .filter { $0.name.caseInsensitiveCompare(name) == .orderedSame
                && ($0.session?.durationMinutes ?? 0) > 0 && ($0.session?.date ?? .distantFuture) < date }
            .max { ($0.session?.date ?? .distantPast) < ($1.session?.date ?? .distantPast) }
    }

    /// Adds a set to the named exercise inside the session. Returns the new set.
    @discardableResult
    func logSet(in session: LiftSession, exerciseName: String, weightLbs: Double, reps: Int, restSeconds: Int? = nil, repsInReserve: Int? = nil) throws -> LiftSet {
        let matches = (session.exercises ?? []).filter { $0.name == exerciseName }
        guard matches.count == 1, let exercise = matches.first else {
            throw matches.isEmpty ? LiftServiceError.exerciseNotFound(exerciseName) : LiftServiceError.ambiguousExercise
        }
        return try logSet(in: session, exercise: exercise, weightLbs: weightLbs, reps: reps,
                          restSeconds: restSeconds, repsInReserve: repsInReserve)
    }

    /// Logs against the exact exercise, including repeated exercise names.
    /// Throws for invalid values, foreign exercises, completed sessions or save failures.
    @discardableResult
    func logSet(in session: LiftSession, exercise: LiftExercise, weightLbs: Double, reps: Int,
                restSeconds: Int? = nil, repsInReserve: Int? = nil) throws -> LiftSet {
        try validateSet(weightLbs: weightLbs, reps: reps, restSeconds: restSeconds, rir: repsInReserve)
        guard session.durationMinutes == 0 else { throw LiftServiceError.sessionFinished }
        guard (session.exercises ?? []).contains(where: { $0 === exercise }) else {
            throw LiftServiceError.exerciseNotFound(exercise.name)
        }
        let nextIndex = ((exercise.sets ?? []).map(\.orderIndex).max() ?? -1) + 1
        let set = LiftSet(weightLbs: weightLbs, reps: reps, orderIndex: nextIndex)
        set.restSeconds = restSeconds
        set.repsInReserve = repsInReserve
        try modelContext.transaction {
            modelContext.insert(set)
            set.exercise = exercise
            exercise.sets = (exercise.sets ?? []) + [set]
            try modelContext.save()
        }
        return set
    }

    /// Corrects a logged set in place. Invalid edits leave the original intact.
    func updateSet(_ set: LiftSet, in session: LiftSession, weightLbs: Double, reps: Int,
                   restSeconds: Int?, repsInReserve: Int?) throws {
        try validateSet(weightLbs: weightLbs, reps: reps, restSeconds: restSeconds, rir: repsInReserve)
        guard session.durationMinutes == 0 else { throw LiftServiceError.sessionFinished }
        guard (session.exercises ?? []).contains(where: { ($0.sets ?? []).contains(where: { $0 === set }) }) else {
            throw LiftServiceError.setNotFound
        }
        try modelContext.transaction {
            set.weightLbs = weightLbs
            set.reps = reps
            set.restSeconds = restSeconds
            set.repsInReserve = repsInReserve
            try modelContext.save()
        }
    }

    /// Removes a logged set from an unfinished workout (the watch's Undo, an
    /// explicit user action). Later sets keep their order.
    /// Throws when the workout already finished, the set is not in it, or the
    /// save fails.
    func deleteSet(_ set: LiftSet, in session: LiftSession) throws {
        guard session.durationMinutes == 0 else { throw LiftServiceError.sessionFinished }
        guard let exercise = (session.exercises ?? []).first(where: { ($0.sets ?? []).contains(where: { $0 === set }) }) else {
            throw LiftServiceError.setNotFound
        }
        try modelContext.transaction {
            exercise.sets = (exercise.sets ?? []).filter { $0 !== set }
            modelContext.delete(set)
            try modelContext.save()
        }
    }

    /// Discards an unfinished workout the user chose not to keep (the watch's
    /// Discard, confirmed by the user): the session and its sets are removed
    /// and a coach plan it was started from goes back to suggested, so it can
    /// be started again. A finished workout is never discarded.
    /// Throws `sessionFinished` for a finished workout, or the save error.
    func discardSession(_ session: LiftSession) throws {
        guard session.durationMinutes == 0 else { throw LiftServiceError.sessionFinished }
        let prescriptions = try modelContext.fetch(FetchDescriptor<PrescribedWorkout>())
        let title = session.template
        try modelContext.transaction {
            if let id = session.sessionID {
                for prescription in prescriptions where prescription.sessionUUID == id {
                    prescription.sessionUUID = nil
                    prescription.status = .suggested
                }
            }
            modelContext.delete(session)
            try modelContext.save()
        }
        logger.info("Discarded an unfinished \(title, privacy: .public) workout at the user's request")
    }

    private func validateSet(weightLbs: Double, reps: Int, restSeconds: Int?, rir: Int?) throws {
        guard weightLbs.isFinite, (0...10_000).contains(weightLbs), (1...1_000).contains(reps),
              restSeconds.map({ (0...3_600).contains($0) }) ?? true,
              rir.map({ (0...10).contains($0) }) ?? true else { throw LiftServiceError.invalidSet }
    }

    /// Prefills the last set in this session; then today's plan load when the
    /// plan gives one (plans are built from the same history and already
    /// lightened on a downgrade day); then the next target from finished
    /// sessions of this exercise (ProgressionEngine; names compared without
    /// case; `readiness` holds an increase on a downgrade or rest day, and a
    /// lightened downgrade-day session is not the baseline); then the
    /// exercise target. Never treats a suggested set as performed. Throws
    /// fetch errors rather than hiding missing history.
    func suggestedSet(for exercise: LiftExercise,
                      target: LiftTemplateExercise? = nil,
                      before date: Date = Date(),
                      readiness: TrainingReadiness = .normal) throws -> LiftSetDraft {
        if let previous = (exercise.sets ?? []).max(by: { $0.orderIndex < $1.orderIndex }) {
            return LiftSetDraft(set: previous, source: "Last set")
        }
        if let target, let weight = target.suggestedWeightLbs {
            return LiftSetDraft(weightLbs: weight, reps: max(1, exercise.progressionLowerReps),
                                restSeconds: target.restSeconds ?? 120, repsInReserve: nil,
                                source: target.note ?? "Coach suggestion · review the load")
        }
        let lightened = Self.lightenedSessionIDs(modelContext: modelContext)
        let rows = try completedHistory(named: exercise.name, before: date)
        let unchosen = Self.unchosenRangeRows(rows, planSessionIDs: Self.planSessionIDs(modelContext: modelContext))
        // The whole history: the engine leaves lightened sessions out before
        // it keeps the newest few.
        let history = rows.compactMap { row in
            Self.progressionSession(row, lightened: row.session?.sessionID.map(lightened.contains) ?? false,
                                    unchosenRange: unchosen.contains(row.persistentModelID))
        }
        if let next = ProgressionEngine.nextTarget(history: history,
                                                   muscleGroup: MuscleGroup.classify(exercise.name),
                                                   readiness: readiness) {
            return LiftSetDraft(weightLbs: next.weightLbs, reps: next.reps, restSeconds: next.restSeconds ?? 0,
                                repsInReserve: next.rir, source: next.sourceText)
        }
        return LiftSetDraft(weightLbs: 0, reps: max(1, exercise.progressionLowerReps),
                            restSeconds: target?.restSeconds ?? 120, repsInReserve: nil,
                            source: "Plan target · enter your weight")
    }

    /// Closes the session, recomputing totalVolumeLbs and writing duration/avgHR.
    /// HealthKit write is dispatched fire-and-forget via SessionLifecycleService;
    /// HK failures never propagate here so the UI can update cleanly.
    ///
    /// With `effort` (the phone and watch end flows), the session's
    /// WorkoutEffortRecord is saved with it, the user's rating goes to Health
    /// with the workout, and the returned task then reads the session's heart
    /// rate from Health and stores the real average in `avgHR` (it never waits
    /// on Health first). The watch passes the heart rate it measured live and
    /// its HKWorkout's UUID, which also goes on the ledger event.
    /// Tests await the task; production ignores it.
    @discardableResult
    func endSession(_ session: LiftSession,
                    durationMinutes: Int,
                    avgHR: Int? = nil,
                    estimatedCalories: Double? = nil,
                    effort: SessionEffortInput? = nil) throws -> Task<Void, Never>? {
        guard durationMinutes > 0 else { throw LiftServiceError.invalidSet }
        guard session.durationMinutes == 0 else { return nil }
        let prescriptions = try modelContext.fetch(FetchDescriptor<PrescribedWorkout>())
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let day = cal.startOfDay(for: session.date)
        let end = session.date.addingTimeInterval(TimeInterval(durationMinutes * 60))
        let recorder = SessionEffortRecorder(modelContext: modelContext, healthKit: healthKit)
        var window: SessionEffortWindow?
        try modelContext.transaction {
            session.totalVolumeLbs = LiftService.totalVolume(session: session)
            session.durationMinutes = durationMinutes
            session.avgHR = avgHR ?? effort?.measuredHeartRate?.averageBPM
            if let id = session.sessionID {
                for prescription in prescriptions where prescription.sessionUUID == id {
                    prescription.status = .completed
                }
            }
            if effort != nil, session.sessionID == nil {
                // Rows from before SchemaV13 get an identity so the record can point at them.
                session.sessionID = UUID()
            }
            modelContext.insert(WorkoutEvent(date: day, completed: true, source: .lift, sourceID: session.sessionID,
                                             hkWorkoutUUID: effort?.hkWorkoutUUID))
            if let effort, let ref = session.sessionID?.uuidString {
                let sessionWindow = SessionEffortWindow(activity: .lift, title: session.template,
                                                        start: session.date, end: end, sessionRef: ref)
                recorder.recordEnd(sessionWindow, input: effort)
                window = sessionWindow
            }
            try modelContext.save()
        }
        CompletionHistoryWriter.record(domain: .workout, at: session.date, modelContext: modelContext)
        logger.info("Ended \(session.template, privacy: .public) volume=\(session.totalVolumeLbs, privacy: .public) lbs duration=\(durationMinutes, privacy: .public) min")

        SessionLifecycleService.shared.dispatchHealthKitWorkout(
            activityType: .functionalStrengthTraining,
            start: session.date,
            end: end,
            totalEnergyKcal: estimatedCalories,
            totalDistanceMeters: nil,
            userEffort: effort?.userEffort,
            healthKit: healthKit,
            modelContainer: modelContext.container
        )
        #if os(iOS)
        WorkoutLiveActivityController.dismissAllSync()
        #endif
        guard let effort, let window else { return nil }
        return recorder.enrichLater(window, input: effort) { heartRate in
            if let average = heartRate.averageBPM { session.avgHR = average }
        }
    }

    /// Pure volume aggregator: sum of (weightLbs * reps) across all sets in all exercises.
    static func totalVolume(session: LiftSession) -> Double {
        let exercises = session.exercises ?? []
        return exercises.reduce(0.0) { running, exercise in
            let sets = exercise.sets ?? []
            return running + sets.reduce(0.0) { $0 + $1.weightLbs * Double($1.reps) }
        }
    }

    /// Active session is one whose totalVolumeLbs has not yet been finalized (durationMinutes == 0).
    /// Returns nil if none.
    func currentSession(at date: Date) -> LiftSession? {
        let descriptor = FetchDescriptor<LiftSession>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        let sessions = modelContext.fetchOrEmpty(descriptor)
        return sessions.first { $0.durationMinutes == 0 }
    }
}

enum LiftServiceError: LocalizedError {
    case exerciseNotFound(String)
    case invalidExerciseName
    case ambiguousExercise
    case invalidSet
    case setNotFound
    case sessionFinished
    case invalidPlan
    case linkedSessionUnavailable

    var errorDescription: String? {
        switch self {
        case .exerciseNotFound(let name): return "Exercise '\(name)' not found in active session"
        case .invalidExerciseName: return "Exercise name cannot be empty"
        case .ambiguousExercise: return "Select the exact exercise before logging a set."
        case .invalidSet: return "Enter a valid weight, positive reps, rest time, and RIR between 0 and 10."
        case .setNotFound: return "This set does not belong to the workout."
        case .sessionFinished: return "This workout has already finished."
        case .invalidPlan: return "The workout needs valid exercise names, sets, and rep targets. Generate a new suggestion."
        case .linkedSessionUnavailable: return "This workout is already linked to a session that is not available on this device yet. Let your iPhone and Apple Watch finish syncing before trying again."
        }
    }
}

/// Volume aggregator surface used by LiftSessionView to render concentric arcs and
/// the identity-framed completion line. Pure value type; computed from the session.
struct LiftVolumeSummary: Sendable {
    var totalLbs: Double
    var setCount: Int
    var repCount: Int

    static func from(session: LiftSession) -> LiftVolumeSummary {
        let exercises = session.exercises ?? []
        var totalLbs: Double = 0
        var setCount = 0
        var repCount = 0
        for ex in exercises {
            let sets = ex.sets ?? []
            setCount += sets.count
            for s in sets {
                totalLbs += s.weightLbs * Double(s.reps)
                repCount += s.reps
            }
        }
        return LiftVolumeSummary(totalLbs: totalLbs, setCount: setCount, repCount: repCount)
    }

    /// Identity-framed completion line. Spec: "12,400 lb moved. That's the work."
    var completionLine: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        let pretty = formatter.string(from: NSNumber(value: totalLbs)) ?? "\(Int(totalLbs))"
        return "\(pretty) lb moved. That's the work."
    }
}

/// Editable values only, not a logged performance or a prescription to lift a load.
struct LiftSetDraft {
    var weightLbs: Double
    var reps: Int
    var restSeconds: Int
    var repsInReserve: Int?
    var source: String

    init(weightLbs: Double, reps: Int, restSeconds: Int, repsInReserve: Int?, source: String) {
        self.weightLbs = weightLbs
        self.reps = reps
        self.restSeconds = restSeconds
        self.repsInReserve = repsInReserve
        self.source = source
    }

    init(set: LiftSet, source: String) {
        self.init(weightLbs: set.weightLbs, reps: set.reps, restSeconds: set.restSeconds ?? 0,
                  repsInReserve: set.repsInReserve, source: source)
    }
}
