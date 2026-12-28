import SwiftUI
import SwiftData

/// Today's prescribed workout, surfaced on TodayView and TrainView. Identity-framed
/// copy ("Today's prescription for you" not "Generated workout"). One-tap accept,
/// modify, or skip. Tap card to expand full template + rationale.
@MainActor
struct PrescribedWorkoutCard: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    /// Recent prescriptions only, newest first. The card shows today's alone,
    /// and history grows by a row a day forever, so the query is bounded
    /// in init to rows for the last two days onward (slack for a time zone
    /// change or the card staying on screen past midnight).
    @Query private var prescriptions: [PrescribedWorkout]

    /// Set by parents that host `SuggestedWorkoutDestination` on their own
    /// scroll container (Today). SwiftUI does not support a navigation
    /// destination inside a lazy container, so a parent that may show this
    /// card in one hosts the destination itself and the card only reports
    /// which suggestion to open. Nil: the card navigates.
    var onOpenWorkout: ((PrescribedWorkout) -> Void)?

    @State private var loading = false
    @State private var showingWorkout = false
    @State private var selectedPrescription: PrescribedWorkout?
    @State private var errorMessage: String?
    @State private var apiKeyMissing = false
    /// The prescription whose detail sheet is open. A sheet bound to the
    /// model itself can never open blank, unlike a Bool flag read against
    /// `todays` at presentation time.
    @State private var detailPrescription: PrescribedWorkout?
    @State private var skipReason: String = ""
    @State private var showingSkipSheet = false
    @State private var showingAdaptSheet = false
    @State private var adaptation = "Make it shorter"
    @State private var customAdaptation = ""

    init(onOpenWorkout: ((PrescribedWorkout) -> Void)? = nil) {
        self.onOpenWorkout = onOpenWorkout
        // The environment is not readable in init; UserCalendar's context-free
        // twin bounds the query, `todays` decides the day on the context's.
        let cal = UserCalendar.deviceCalendar()
        let today = cal.startOfDay(for: Date())
        let since = cal.date(byAdding: .day, value: -2, to: today) ?? today
        _prescriptions = Query(filter: #Predicate<PrescribedWorkout> { $0.forDate >= since },
                               sort: [SortDescriptor(\PrescribedWorkout.generatedAt, order: .reverse)])
    }

    private var profile: UserProfile? { profiles.first }

    private var todays: PrescribedWorkout? {
        let cal = UserCalendar.current(modelContext: modelContext)
        let day = cal.startOfDay(for: Date())
        return prescriptions.first(where: { cal.isDate($0.forDate, inSameDayAs: day) })
    }

    var body: some View {
        // A container, not a Button: a Button label is one accessibility
        // element, so VoiceOver could not reach the action buttons inside.
        // Tapping the card still opens the details; VoiceOver opens them from
        // the title (see `cardBody`).
        cardBody
            .contentShape(Rectangle())
            .onTapGesture {
                if let p = todays { detailPrescription = p }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(accessibilityLabel)
            .task { await ensureLoaded() }
            .modifier(SuggestedWorkoutNavigation(enabled: onOpenWorkout == nil,
                                                 isPresented: $showingWorkout,
                                                 prescription: selectedPrescription))
            .onAppear {
                // Re-check the API key whenever the card surfaces so a Settings
                // change shows at once. Without a key the plan is built locally.
                apiKeyMissing = !keychainHasApiKey()
            }
            .sheet(item: $detailPrescription) { p in
                PrescribedWorkoutDetailSheet(prescription: p)
            }
            .sheet(isPresented: $showingSkipSheet) {
                skipSheet
                    .presentationSizing(.form)
            }
            .sheet(isPresented: $showingAdaptSheet) {
                adaptSheet
                    .presentationSizing(.form)
            }
    }

    private func keychainHasApiKey() -> Bool {
        do {
            let key = try KeychainService.shared.getApiKey()
            return !key.isEmpty
        } catch {
            return false
        }
    }

    @ViewBuilder
    private var cardBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if GrandLineSkin.isActive {
                    Image(systemName: "figure.run.circle.fill")
                        .foregroundStyle(.tint)
                    Text("TODAY'S PRESCRIPTION FOR YOU")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                } else {
                    DojoItem.weights.icon(32)
                    Text("TODAY’S WORKOUT")
                        .font(Theme.eyebrow).tracking(1.4)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if loading {
                    ProgressView().controlSize(.small)
                }
            }

            if let p = todays {
                let summary = WorkoutPlanSummary(workoutTypeRaw: p.workoutTypeRaw, title: p.creativeTitle,
                                                 rationale: p.rationale, template: p.template, modelUsed: p.modelUsed)
                Text(summary.title)
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Shows the plan details")
                    .accessibilityAction { detailPrescription = p }
                Text(summary.minutes.map { "\(summary.kindLabel.uppercased()) · ABOUT \($0) MIN" }
                     ?? summary.kindLabel.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                if let note = summary.note {
                    Label(note, systemImage: "wifi.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.kin)
                }
                if !p.rationale.isEmpty {
                    Text(p.rationale)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if summary.isLocal && apiKeyMissing && summary.note == nil {
                    Text("Built on your iPhone from your history. Add an Anthropic API key in Settings for coach-written plans.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                actionRow(prescription: p)
                if let errorMessage { ErrorBanner(message: errorMessage) { self.errorMessage = nil } }
            } else {
                // A failed request keeps Generate under the error so the
                // user can retry without leaving Today.
                if let errorMessage {
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Get today's suggested workout.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task { await generate(force: true) }
                } label: {
                    Label("Generate", systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent).tint(Theme.actionFill)
                .disabled(loading)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    @ViewBuilder
    private func actionRow(prescription: PrescribedWorkout) -> some View {
        HStack(spacing: 8) {
            if prescription.status == .suggested || prescription.status == .modified {
                actionButton(label: prescription.workoutType == .rest ? "View" : "Review",
                             systemImage: "checkmark",
                             role: nil,
                             prominent: true) {
                    accept(prescription: prescription)
                }
                actionButton(label: "Modify",
                             systemImage: "pencil",
                             role: nil,
                             prominent: false) {
                    showingAdaptSheet = true
                }
                actionButton(label: "Skip",
                             systemImage: "xmark",
                             role: .destructive,
                             prominent: false) {
                    skipReason = ""
                    showingSkipSheet = true
                }
                // A plan nobody started can be rebuilt with today's latest data.
                if prescription.status == .suggested {
                    actionButton(label: "Refresh",
                                 systemImage: "arrow.clockwise",
                                 role: nil,
                                 prominent: false) {
                        Task { await generate(force: true) }
                    }
                    .disabled(loading)
                    .accessibilityIdentifier("training.refreshSuggestion")
                }
            } else {
                Text(statusBadge(for: prescription.status))
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(badgeColor(for: prescription.status).opacity(0.18))
                    .clipShape(Capsule())
                Spacer()
                if prescription.status == .accepted, prescription.sessionUUID != nil {
                    Button("Resume") { accept(prescription: prescription) }
                        .buttonStyle(.borderedProminent).tint(Theme.actionFill)
                        .accessibilityIdentifier("training.resumeSuggestion")
                } else {
                Button {
                    Task { await generate(force: true) }
                } label: {
                    Label("Re-prescribe", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                }
            }
        }
    }

    /// Compact, equal-width action button. Icon stacked over a one-word label so
    /// nothing wraps awkwardly across narrow rows. Each button gets the same
    /// width via `frame(maxWidth: .infinity)`.
    @ViewBuilder
    private func actionButton(label: String,
                              systemImage: String,
                              role: ButtonRole?,
                              prominent: Bool,
                              action: @escaping () -> Void) -> some View {
        let button = Button(role: role, action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                    .font(.subheadline.weight(.semibold))
                Text(label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .accessibilityLabel(label)

        if prominent {
            button.buttonStyle(.borderedProminent).tint(Theme.actionFill)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    private var skipSheet: some View {
        NavigationStack {
            Form {
                Section("Why skip today?") {
                    TextField("Reason (optional)", text: $skipReason)
                }
                Section {
                    Text("Skipping logs your honest reason. We'll never fake a session to keep a streak.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Skip workout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingSkipSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Skip") {
                        if let p = todays { skip(prescription: p) }
                        showingSkipSheet = false
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var adaptSheet: some View {
        NavigationStack {
            Form {
                Section("Adapt today's session") {
                    Picker("Change", selection: $adaptation) {
                        Text("Make it shorter").tag("Make it shorter")
                        Text("Lower the intensity").tag("Lower the intensity")
                        Text("Swap the equipment").tag("Swap the equipment")
                        Text("Work around pain").tag("Work around pain")
                        Text("Something else").tag("Something else")
                    }
                    if adaptation == "Something else" {
                        TextField("What needs to change?", text: $customAdaptation, axis: .vertical)
                            .lineLimit(2...4)
                    }
                }
                Section {
                    Text("The Coach will keep your goal and recovery data, then rebuild the session around this constraint.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Adapt Workout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingAdaptSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Rebuild") {
                        Task { await adaptWorkout() }
                    }
                    .disabled(adaptation == "Something else" && customAdaptation.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func adaptWorkout() async {
        let request = adaptation == "Something else" ? customAdaptation : adaptation
        do {
            _ = try CoachMemoryService(modelContext: modelContext).add(
                value: "For today's workout: \(request). Use flexible RPE targets and substitutions.",
                key: "workout_adaptation_today",
                expiresIn: 1
            )
            showingAdaptSheet = false
            await generate(force: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func accept(prescription: PrescribedWorkout) {
        if prescription.workoutType == .rest {
            detailPrescription = prescription
        } else if let onOpenWorkout {
            onOpenWorkout(prescription)
        } else {
            selectedPrescription = prescription
            showingWorkout = true
        }
    }

    private func skip(prescription: PrescribedWorkout) {
        prescription.status = .skipped
        let reason = skipReason.trimmingCharacters(in: .whitespaces)
        if !reason.isEmpty {
            prescription.rationale = "[skipped: \(reason)] " + prescription.rationale
        }
        modelContext.saveOrLog()
    }

    private func generate(force: Bool = false) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let service = CoachService(modelContext: modelContext)
        do {
            // Without an API key, or when the coach fails, this saves the
            // local plan built from history (never throws for that).
            _ = try await service.prescribeTodaysWorkout(forceRefresh: force)
            errorMessage = nil
        } catch is CancellationError {
            // The card went away mid-request; the next appearance builds the plan.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func ensureLoaded() async {
        // Generates today's plan once, and rebuilds a plan nobody started
        // when today's recovery or time budget changed (CoachService decides).
        if !loading {
            await generate(force: false)
        }
    }

    private func statusBadge(for status: PrescribedWorkoutStatus) -> String {
        switch status {
        case .accepted: return "ACCEPTED"
        case .modified: return "MODIFIED"
        case .skipped: return "SKIPPED"
        case .completed: return "COMPLETED"
        case .suggested: return "SUGGESTED"
        }
    }

    private func badgeColor(for status: PrescribedWorkoutStatus) -> Color {
        switch status {
        case .accepted, .completed: return .green
        case .modified: return .blue
        case .skipped: return .orange
        case .suggested: return .gray
        }
    }

    private var accessibilityLabel: String {
        if let p = todays { return "Today's prescription: \(p.workoutType.displayName). \(p.rationale)" }
        return "Today's prescription pending"
    }
}

private struct PrescribedWorkoutDetailSheet: View {
    @Bindable var prescription: PrescribedWorkout
    @Environment(\.dismiss) private var dismiss

    private var summary: WorkoutPlanSummary {
        WorkoutPlanSummary(workoutTypeRaw: prescription.workoutTypeRaw, title: prescription.creativeTitle,
                           rationale: prescription.rationale, template: prescription.template,
                           modelUsed: prescription.modelUsed)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Type") {
                    Text(summary.kindLabel)
                        .font(.title3.weight(.semibold))
                    if let minutes = summary.minutes {
                        Text("About \(minutes) min")
                    }
                    if let note = summary.note {
                        Text(note).font(.caption).foregroundStyle(Theme.kin)
                    }
                }
                if !summary.reasons.isEmpty {
                    Section("Why today") {
                        ForEach(summary.reasons, id: \.self) { Text($0) }
                    }
                }
                Section("Rationale") {
                    Text(prescription.rationale)
                        .font(.body)
                }
                if !summary.details.isEmpty {
                    Section("Plan") {
                        ForEach(summary.details, id: \.self) { Text($0) }
                    }
                }
                if prescription.workoutType == .liftA || prescription.workoutType == .liftB {
                    if let plan = try? SuggestedLiftPlan.read(prescription) {
                        // MARK: try? justified: malformed plans show the explicit fallback below.
                        ForEach(Array(plan.exercises.enumerated()), id: \.offset) { _, exercise in
                            Section(exercise.name) {
                                Text(repsText(exercise))
                                if let weight = exercise.weightLbs {
                                    Text("Suggested load: \(weight.formatted()) lb. Adjust to your ability today.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                if let note = exercise.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                                if let rest = exercise.restSec { Text("Rest: \(rest) seconds") }
                                if let rir = exercise.rir { Text("Effort: \(rir) reps in reserve") }
                            }
                        }
                    } else {
                        Section { Text("This suggestion has no valid exercise plan. Generate a new suggestion before starting.") }
                    }
                }
                Section("Status") {
                    Text(prescription.status.rawValue.capitalized)
                    Text("Reviewing a plan does not log a workout. Completion comes from finishing the session.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Prescription")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func repsText(_ exercise: SuggestedLiftPlan.Exercise) -> String {
        if let top = exercise.repsMax, top > exercise.reps {
            return "\(exercise.sets) sets × \(exercise.reps)–\(top) reps"
        }
        return "\(exercise.sets) sets × \(exercise.reps) reps"
    }
}

/// The workout a suggestion opens. Shared by the card's own navigation, by
/// parents that host the destination outside a List, and by Today's Start
/// (`autoStart`: the session begins without the preview's Start button).
struct SuggestedWorkoutDestination: View {
    let prescription: PrescribedWorkout
    var autoStart: Bool = false

    var body: some View {
        switch prescription.workoutType {
        case .liftA, .liftB:
            LiftSessionView(templateName: prescription.creativeTitle.isEmpty
                                ? prescription.workoutType.displayName : prescription.creativeTitle,
                            autoStart: autoStart,
                            prescription: prescription)
        case .basketball: BasketballSessionView()
        case .swim: SwimSessionView(autoStart: autoStart)
        case .custom:
            let summary = WorkoutPlanSummary(workoutTypeRaw: prescription.workoutTypeRaw,
                                             title: prescription.creativeTitle, rationale: prescription.rationale,
                                             template: prescription.template, modelUsed: prescription.modelUsed)
            SuggestedActivityDestination(activityName: summary.activityName ?? summary.title,
                                         minutes: WorkoutPlan.Template.read(prescription.template).durationMin,
                                         autoStart: autoStart)
        case .rest: EmptyView()
        }
    }
}

/// A custom-activity plan: the user's activity with that name, timed for the
/// plan's minutes. Explains how to add it when the user has no such activity.
private struct SuggestedActivityDestination: View {
    let activityName: String
    let minutes: Int?
    let autoStart: Bool
    @Query(filter: #Predicate<CustomActivityTemplate> { !$0.archived }, sort: \CustomActivityTemplate.createdAt)
    private var templates: [CustomActivityTemplate]

    var body: some View {
        if let template = templates.first(where: { $0.name.caseInsensitiveCompare(activityName) == .orderedSame }) {
            CustomActivitySessionView(template: template, suggestedDurationMinutes: minutes,
                                      startsImmediately: autoStart)
        } else {
            ContentUnavailableView("No \(activityName) activity",
                                   systemImage: "figure.mixed.cardio",
                                   description: Text("Add \(activityName) under Train, Manage, then start it from there."))
        }
    }
}

/// Attaches the card's own destination only when no parent hosts it.
private struct SuggestedWorkoutNavigation: ViewModifier {
    let enabled: Bool
    @Binding var isPresented: Bool
    let prescription: PrescribedWorkout?

    func body(content: Content) -> some View {
        if enabled {
            content.navigationDestination(isPresented: $isPresented) {
                if let prescription { SuggestedWorkoutDestination(prescription: prescription) }
            }
        } else {
            content
        }
    }
}
