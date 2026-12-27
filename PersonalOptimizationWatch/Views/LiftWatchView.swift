import SwiftUI
import SwiftData
import WatchKit
import os

#if os(watchOS)

/// A strength workout on the watch: today's plan, a new workout built as you
/// go, a repeat of a finished one, or one reopened after a relaunch. Sets are
/// logged with real weight, reps and reps in reserve (prefilled from this
/// workout's last set, the last workout or the plan), the last set can be
/// edited or undone, exercises come from recent names or a new name, and a
/// rest timer runs after each set. Heart rate, energy and zone time come from
/// the live Health workout.
struct LiftWatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.isLuminanceReduced) private var dimmed
    let start: LiftWatchStart
    let onClose: () -> Void

    @State private var flow: WatchWorkoutFlow
    @State private var session: LiftSession?
    @State private var service: LiftService?
    @State private var plan: LiftTemplate?
    @State private var currentIndex = 0
    @State private var route: Route?
    @State private var restEndsAt: Date?
    @State private var restTask: Task<Void, Never>?
    @State private var message: String?
    @State private var confirmUndo = false
    @State private var didBegin = false

    enum Route: Hashable, Identifiable {
        case logSet
        case editLastSet
        case addExercise

        var id: Self { self }
    }

    init(start: LiftWatchStart, onClose: @escaping () -> Void) {
        self.start = start
        self.onClose = onClose
        _flow = State(initialValue: WatchWorkoutFlow(kind: .lift,
                                                     title: Self.title(for: start),
                                                     activityType: .functionalStrengthTraining,
                                                     locationType: .indoor))
    }

    static func title(for start: LiftWatchStart) -> String {
        switch start {
        case .plan(let prescription):
            return prescription.creativeTitle.isEmpty ? prescription.workoutType.displayName : prescription.creativeTitle
        case .freestyle:
            return LiftService.freestyleName
        case .repeating(let session), .resume(let session):
            return session.template
        }
    }

    var body: some View {
        WorkoutStageContainer(flow: flow,
                              onRetry: { Task { await begin(withHealth: true) } },
                              onStartWithoutHealth: { Task { await begin(withHealth: false) } },
                              onCancel: onClose,
                              onRate: { await flow.rate($0, modelContext: modelContext) },
                              onFinished: onClose) {
            if let session, let service {
                activeContent(session: session, service: service)
            } else {
                ProgressView()
            }
        }
        .navigationDestination(item: $route) { route in
            destination(for: route)
        }
        .foregroundStyle(dimmed ? .secondary : .primary)
        .task {
            guard !didBegin else { return }
            didBegin = true
            await beginOrAttach()
        }
    }

    // MARK: - Workout screen

    @ViewBuilder
    private func activeContent(session: LiftSession, service: LiftService) -> some View {
        let exercises = Self.sortedExercises(session)
        ScrollView {
            VStack(spacing: 8) {
                WorkoutStatsHeader(flow: flow)
                if let restEndsAt {
                    restRow(endsAt: restEndsAt)
                }
                if exercises.isEmpty {
                    Text("Add your first exercise.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    let index = min(max(0, currentIndex), exercises.count - 1)
                    exerciseCard(exercises[index], index: index, count: exercises.count)
                }
                Button {
                    route = .addExercise
                } label: {
                    Label("Add exercise", systemImage: "plus")
                }
                .accessibilityHint("Pick a recent exercise or name a new one")
                if let message {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
                WorkoutControls(flow: flow,
                                onEnd: { Task { await end(session: session, service: service) } },
                                onDiscard: { Task { await discard(session: session, service: service) } })
            }
            .padding(.horizontal, 4)
        }
        .confirmationDialog("Delete the last set?", isPresented: $confirmUndo, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { undoLastSet() }
            Button("Keep", role: .cancel) {}
        }
    }

    private func exerciseCard(_ exercise: LiftExercise, index: Int, count: Int) -> some View {
        let sets = Self.sortedSets(exercise)
        let target = target(for: exercise)
        return VStack(spacing: 4) {
            Text(exercise.name)
                .font(.headline)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text(progressText(logged: sets.count, target: target))
                .font(.caption2)
                .foregroundStyle(.secondary)
            if let last = sets.last {
                Text("Last: " + WatchSetEntry.setLine(weightLbs: last.weightLbs, reps: last.reps,
                                                      repsInReserve: last.repsInReserve))
                    .font(.caption2)
            }
            Button {
                route = .logSet
            } label: {
                Label("Log set", systemImage: "plus.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint("Opens weight, reps and reps in reserve for the next set")
            if !sets.isEmpty {
                HStack(spacing: 4) {
                    Button("Edit last") { route = .editLastSet }
                        .accessibilityHint("Corrects the last set of this exercise")
                    Button("Undo") { confirmUndo = true }
                        .accessibilityHint("Deletes the last set of this exercise")
                }
                .font(.caption)
            }
            if count > 1 {
                HStack {
                    Button {
                        currentIndex = max(0, index - 1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(index == 0)
                    .accessibilityLabel("Previous exercise")
                    Spacer()
                    Text("\(index + 1) / \(count)")
                        .font(.caption2)
                        .accessibilityLabel("Exercise \(index + 1) of \(count)")
                    Spacer()
                    Button {
                        currentIndex = min(count - 1, index + 1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(index >= count - 1)
                    .accessibilityLabel("Next exercise")
                }
            }
        }
    }

    private func restRow(endsAt: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = WatchSetEntry.restRemaining(endsAt: endsAt, now: context.date)
            HStack {
                Label("Rest \(WorkoutClockText.countdown(remaining))", systemImage: "timer")
                    .font(.caption.monospacedDigit())
                Spacer()
                Button("Skip") { cancelRest() }
                    .font(.caption2)
                    .accessibilityHint("Ends the rest timer")
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func progressText(logged: Int, target: LiftTemplateExercise?) -> String {
        if let target {
            return "\(logged) of \(target.targetSets) sets · \(target.targetReps) reps"
        }
        return logged == 1 ? "1 set logged" : "\(logged) sets logged"
    }

    // MARK: - Pushed screens

    @ViewBuilder
    private func destination(for route: Route) -> some View {
        if let session, let service {
            switch route {
            case .logSet:
                if let exercise = currentExercise(session) {
                    let suggestion = suggestion(for: exercise, session: session, service: service)
                    LiftSetEntryWatchView(exerciseName: exercise.name,
                                          initial: suggestion.values,
                                          source: suggestion.source,
                                          isEditing: false) { values in
                        logSet(values, exercise: exercise, session: session, service: service)
                    }
                }
            case .editLastSet:
                if let exercise = currentExercise(session), let last = Self.sortedSets(exercise).last {
                    LiftSetEntryWatchView(exerciseName: exercise.name,
                                          initial: WatchSetEntry.initialValues(weightLbs: last.weightLbs,
                                                                               reps: last.reps,
                                                                               repsInReserve: last.repsInReserve,
                                                                               restSeconds: last.restSeconds),
                                          source: "",
                                          isEditing: true) { values in
                        update(last, values: values, session: session, service: service)
                    }
                }
            case .addExercise:
                LiftAddExerciseWatchView(names: recentNames(session: session, service: service)) { name in
                    addExercise(name, session: session, service: service)
                }
            }
        }
    }

    // MARK: - Start

    /// A reopened unfinished lift attaches to the recovered workout (still
    /// recording, or ended and restored after a relaunch) under its own id;
    /// starting would record a second Health workout and replace the result.
    private func beginOrAttach() async {
        if case .resume(let resumed) = start, resumed.durationMinutes == 0,
           LiveWorkoutSessionService.shared.hasAttachableWorkout {
            service = makeService(templates: [])
            session = resumed
            let id: UUID
            do {
                id = try ensureSessionID(resumed)
            } catch {
                Logger.app.error("Resumed lift has no id: \(error.localizedDescription, privacy: .public)")
                id = LiveWorkoutSessionService.shared.context?.workoutID ?? UUID()
            }
            flow.attach(workoutID: id, start: resumed.date)
            return
        }
        guard await flow.countdown() else { return }
        await begin(withHealth: true)
    }

    private func begin(withHealth: Bool) async {
        await flow.start(withHealth: withHealth, modelContext: modelContext) {
            try createSession()
        }
    }

    private func createSession() throws -> (workoutID: UUID, start: Date) {
        let created: LiftSession
        switch start {
        case .plan(let prescription):
            let suggested = try SuggestedLiftPlan.read(prescription)
                .template(title: flow.title, rationale: prescription.rationale)
            let svc = makeService(templates: [suggested])
            created = try svc.startSession(template: suggested, prescription: prescription)
            plan = suggested
            service = svc
        case .freestyle:
            let svc = makeService(templates: [])
            created = try svc.startFreestyleSession(name: "")
            service = svc
        case .repeating(let previous):
            guard let repeated = LiftService.template(repeating: previous) else { throw LiftServiceError.invalidPlan }
            let svc = makeService(templates: [repeated])
            created = try svc.startSession(template: repeated)
            plan = repeated
            service = svc
        case .resume(let resumed):
            service = makeService(templates: [])
            created = resumed
        }
        guard created.durationMinutes == 0 else { throw LiftServiceError.sessionFinished }
        let id = try ensureSessionID(created)
        session = created
        currentIndex = 0
        return (id, created.date)
    }

    private func makeService(templates: [LiftTemplate]) -> LiftService {
        LiftService(modelContext: modelContext, templatesFile: LiftTemplatesFile(version: 1, templates: templates))
    }

    /// Sessions from before SchemaV13 get an id so the effort record and the
    /// phone can point at them.
    private func ensureSessionID(_ session: LiftSession) throws -> UUID {
        if let id = session.sessionID { return id }
        let id = UUID()
        session.sessionID = id
        try modelContext.save()
        return id
    }

    // MARK: - Sets and exercises

    private func suggestion(for exercise: LiftExercise,
                            session: LiftSession,
                            service: LiftService) -> (values: WatchSetEntry.Values, source: String) {
        let target = target(for: exercise)
        do {
            // The watch has no recovery gate: today's plan records the verdict.
            let readiness = LiftService.plannedReadiness(on: session.date, modelContext: modelContext)
            let draft = try service.suggestedSet(for: exercise, target: target, before: session.date, readiness: readiness)
            return (WatchSetEntry.initialValues(weightLbs: draft.weightLbs, reps: draft.reps,
                                                repsInReserve: draft.repsInReserve, restSeconds: draft.restSeconds),
                    draft.source)
        } catch {
            Logger.app.error("Set suggestion failed: \(error.localizedDescription, privacy: .public)")
            return (WatchSetEntry.initialValues(weightLbs: target?.suggestedWeightLbs ?? 0,
                                                reps: max(1, exercise.progressionLowerReps),
                                                repsInReserve: target?.targetRIR,
                                                restSeconds: target?.restSeconds),
                    "History unavailable. Check the weight.")
        }
    }

    private func logSet(_ values: WatchSetEntry.Values,
                        exercise: LiftExercise,
                        session: LiftSession,
                        service: LiftService) -> String? {
        do {
            try service.logSet(in: session, exercise: exercise, weightLbs: values.weightLbs, reps: values.reps,
                               restSeconds: values.restSeconds, repsInReserve: values.repsInReserve)
        } catch {
            return error.localizedDescription
        }
        message = nil
        startRest(seconds: values.restSeconds)
        return nil
    }

    private func update(_ set: LiftSet,
                        values: WatchSetEntry.Values,
                        session: LiftSession,
                        service: LiftService) -> String? {
        do {
            try service.updateSet(set, in: session, weightLbs: values.weightLbs, reps: values.reps,
                                  restSeconds: set.restSeconds, repsInReserve: values.repsInReserve)
        } catch {
            return error.localizedDescription
        }
        message = nil
        return nil
    }

    private func undoLastSet() {
        guard let session, let service, let exercise = currentExercise(session),
              let last = Self.sortedSets(exercise).last else { return }
        do {
            try service.deleteSet(last, in: session)
            cancelRest()
            message = nil
            WKInterfaceDevice.current().play(.click)
        } catch {
            message = error.localizedDescription
            WKInterfaceDevice.current().play(.failure)
        }
    }

    private func addExercise(_ name: String, session: LiftSession, service: LiftService) -> String? {
        do {
            try service.addCustomExercise(in: session, name: name)
        } catch {
            return error.localizedDescription
        }
        currentIndex = max(0, Self.sortedExercises(session).count - 1)
        message = nil
        return nil
    }

    private func recentNames(session: LiftSession, service: LiftService) -> [String] {
        let current = Set((session.exercises ?? []).map(\.name))
        do {
            return try service.recentExerciseNames(limit: 12, excluding: current)
        } catch {
            Logger.app.error("Recent exercises unavailable: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func currentExercise(_ session: LiftSession) -> LiftExercise? {
        let exercises = Self.sortedExercises(session)
        guard !exercises.isEmpty else { return nil }
        return exercises[min(max(0, currentIndex), exercises.count - 1)]
    }

    private func target(for exercise: LiftExercise) -> LiftTemplateExercise? {
        guard let plan else { return nil }
        return plan.exercises.first { $0.orderIndex == exercise.orderIndex && $0.name == exercise.name }
            ?? plan.exercises.first { $0.name.caseInsensitiveCompare(exercise.name) == .orderedSame }
    }

    private static func sortedExercises(_ session: LiftSession) -> [LiftExercise] {
        (session.exercises ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }

    private static func sortedSets(_ exercise: LiftExercise) -> [LiftSet] {
        (exercise.sets ?? []).sorted { $0.orderIndex < $1.orderIndex }
    }

    // MARK: - Rest timer

    private func startRest(seconds: Int) {
        restTask?.cancel()
        guard seconds > 0 else {
            restEndsAt = nil
            return
        }
        let endsAt = Date().addingTimeInterval(TimeInterval(seconds))
        restEndsAt = endsAt
        restTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                return
            }
            guard restEndsAt == endsAt else { return }
            restEndsAt = nil
            WKInterfaceDevice.current().play(.stop)
        }
    }

    private func cancelRest() {
        restTask?.cancel()
        restTask = nil
        restEndsAt = nil
    }

    // MARK: - End and discard

    private func end(session: LiftSession, service: LiftService) async {
        cancelRest()
        await flow.end(modelContext: modelContext) { summary, input in
            do {
                _ = try service.endSession(session,
                                           durationMinutes: summary.durationMinutes,
                                           avgHR: summary.averageBPM,
                                           estimatedCalories: summary.activeKcal,
                                           effort: input)
            } catch {
                modelContext.rollback()
                throw error
            }
        }
    }

    private func discard(session: LiftSession, service: LiftService) async {
        cancelRest()
        await flow.discard {
            try service.discardSession(session)
            self.session = nil
        }
    }
}

#endif
