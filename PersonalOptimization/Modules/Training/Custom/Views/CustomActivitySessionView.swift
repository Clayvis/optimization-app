import SwiftUI
import SwiftData
import HealthKit

/// Live session view for a user-defined activity. Prep screen with an
/// explicit Start (mirrors Lift/Swim/Basketball), live timer plus Apple
/// Health metrics while running, end button that writes duration + optional
/// distance + intensity + measured-or-estimated calories.
@MainActor
struct CustomActivitySessionView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]
    let template: CustomActivityTemplate
    var suggestedDurationMinutes: Int? = nil
    var startsImmediately = false
    /// An unfinished session to continue (the Training hub's In progress
    /// banner), which can be from an earlier day.
    var resumeSession: CustomActivitySession? = nil

    @State private var service: CustomActivityService?
    @State private var session: CustomActivitySession?
    @State private var startedAt = Date()
    @State private var durationMinutes: Int = 0
    /// The distance field's text, read when the session is saved (a number
    /// pad has no Return key to commit a value-bound field).
    @State private var distanceText: String = ""
    @FocusState private var distanceFocused: Bool
    @State private var intensity: String = "moderate"
    @State private var notes: String = ""
    @State private var completionCount: Int = 0
    @State private var liveMetrics: LiveWorkoutMetrics?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var detailsExpanded = false
    @State private var endedAt: Date?
    /// Optional 1-10 rating chosen before finishing; nil means skipped.
    @State private var effortRating: Int?
    /// The most recent Health workout of this kind, loaded by the setup
    /// form (LastWorkoutRecapRow has nothing to show until it exists).
    @State private var lastRecap: WorkoutRecap?

    private let intensities = ["easy", "moderate", "hard"]

    private var hkActivityType: HKWorkoutActivityType {
        WorkoutMetrics.hkActivityType(forTemplateNamed: template.name)
    }

    var body: some View {
        Group {
            if let session, let service {
                liveContent(session: session, service: service)
            } else {
                readyContent
            }
        }
        .navigationTitle(template.name)
        .task {
            resumeIfActive()
            if startsImmediately && session == nil { start() }
        }
        .liveWorkoutMetricsPolling(liveMetrics)
        .appHaptic(.success, sound: .complete, trigger: completionCount)
        .keyboardDoneButton { distanceFocused = false }
        .safeAreaInset(edge: .top) {
            if let errorMessage {
                ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    .padding(.horizontal)
            }
        }
    }

    // MARK: - Ready state

    @ViewBuilder
    private var readyContent: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: template.systemImageName)
                        .font(.title)
                        .foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.name)
                            .font(.headline)
                        Text(readySubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if hkActivityType != .other {
                    LastWorkoutRecapRow(recap: lastRecap)
                }
            }

            Section {
                Button {
                    start()
                } label: {
                    Label("Start session", systemImage: "play.circle.fill")
                        .frame(maxWidth: .infinity)
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("customActivity.start")
            }
        }
        .task {
            guard hkActivityType != .other else { return }
            lastRecap = await LastWorkoutRecapRow.latest(of: [hkActivityType])
        }
    }

    private var readySubtitle: String {
        var parts = ["\(suggestedDurationMinutes ?? template.defaultDurationMinutes) min goal · save the time you actually do"]
        if template.trackDistance { parts.append("tracks distance") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Live state

    @ViewBuilder
    private func liveContent(session: CustomActivitySession, service: CustomActivityService) -> some View {
        Form {
            Section {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack {
                        Image(systemName: template.systemImageName)
                            .foregroundStyle(.tint)
                        Text(formatDuration((endedAt ?? context.date).timeIntervalSince(startedAt)))
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                        Spacer()
                        Text(endedAt == nil ? "LIVE" : "FINISHED")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.green.opacity(0.2))
                            .clipShape(Capsule())
                    }
                }
                if SessionElapsed.startedOnEarlierDay(startedAt, now: Date(),
                                                      calendar: UserCalendar.current(modelContext: modelContext)) {
                    Text(SessionElapsed.staleNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let liveMetrics {
                LiveWorkoutStatsSection(metrics: liveMetrics)
            }

            Section {
                Text("Aim for \(suggestedDurationMinutes ?? template.defaultDurationMinutes) minutes. A shorter session counts too.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                EffortRatingPicker(effort: $effortRating, identifier: "customActivity.effort")
                Button {
                    // Set before the first await to close the double-tap window.
                    guard !isSaving else { return }
                    isSaving = true
                    distanceFocused = false
                    if endedAt == nil { endedAt = Date() }
                    Task { await end(service: service, session: session) }
                } label: {
                    Label(isSaving ? "Saving…" : "Finish & save", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving)
                .accessibilityIdentifier("customActivity.finish")
                Text("Elapsed time saves automatically. Effort and details are optional.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                DisclosureGroup("Add or adjust details", isExpanded: $detailsExpanded) {
                    Stepper(durationMinutes == 0 ? "Duration: automatic" : "\(durationMinutes) min",
                            value: $durationMinutes, in: 0...360)
                    if durationMinutes > 0 {
                        Button("Use elapsed time") { durationMinutes = 0 }
                    }

                    if template.trackDistance {
                        VStack(alignment: .leading) {
                            HStack {
                                TextField("Meters", text: $distanceText)
                                    .keyboardType(.decimalPad)
                                    .multilineTextAlignment(.leading)
                                    .focused($distanceFocused)
                                    .accessibilityLabel("Distance in meters")
                                Text("m").foregroundStyle(.secondary)
                            }
                            Stepper("Step by 100 m", value: distanceStepper, in: 0...100_000, step: 100)
                                .labelsHidden()
                            if let measured = liveMetrics?.distanceMeters, measured > 50 {
                                Button("Use Apple Health (\(WorkoutMetrics.milesText(meters: measured)))") {
                                    distanceText = TypedNumber.text(measured.rounded())
                                }
                            }
                        }
                    }

                    Picker("Intensity", selection: $intensity) {
                        ForEach(intensities, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField("Optional", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                }
            }
        }
    }

    /// The stepper adjusts the typed text, so the field stays the one value.
    private var distanceStepper: Binding<Double> {
        Binding(get: { TypedNumber.decimal(distanceText) ?? 0 },
                set: { distanceText = TypedNumber.text($0) })
    }

    /// Capped when the session started on an earlier day, so a session
    /// resumed later doesn't save the whole time it sat open.
    private var elapsedMinutes: Int {
        SessionElapsed.minutes(from: startedAt, to: endedAt ?? Date(),
                               calendar: UserCalendar.current(modelContext: modelContext))
    }

    private func formatDuration(_ s: TimeInterval) -> String {
        let total = Int(s)
        return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    // MARK: - Lifecycle

    /// Adopts an in-progress session; fresh ones wait for the Start button.
    private func resumeIfActive() {
        guard session == nil else { return }
        let svc = CustomActivityService(modelContext: modelContext, healthKit: LiveHealthKitService.shared)
        let resumable = resumeSession.flatMap { $0.durationMinutes == 0 ? $0 : nil }
        if let active = resumable ?? svc.currentSession(for: template) {
            service = svc
            session = active
            startedAt = active.date
            durationMinutes = 0
            beginLiveMetrics(from: active.date)
        } else {
            service = svc
        }
    }

    private func start() {
        let svc = service ?? CustomActivityService(modelContext: modelContext, healthKit: LiveHealthKitService.shared)
        do {
            let s = try svc.startSession(for: template)
            service = svc
            session = s
            startedAt = s.date
            durationMinutes = 0
            errorMessage = nil
            beginLiveMetrics(from: startedAt)
        } catch {
            errorMessage = "Couldn't start your workout. \(error.localizedDescription)"
        }
    }

    private func beginLiveMetrics(from start: Date) {
        WorkoutPresenceService.shared.start(type: template.name, at: start)
        // Like Lift, Swim and Basketball: the Lock Screen and Dynamic Island
        // show the running activity, so it can't run unseen after the app
        // closes. Asking again on resume keeps the same activity.
        let name = template.name
        Task { _ = await WorkoutLiveActivityController.start(workoutType: name, startDate: start) }
        liveMetrics?.end()
        let metrics = LiveWorkoutMetrics(
            healthKit: LiveHealthKitService.shared,
            sessionStart: start,
            activityType: hkActivityType
        )
        metrics.begin()
        liveMetrics = metrics
    }

    private func end(service: CustomActivityService, session: CustomActivitySession) async {
        defer { isSaving = false }
        let trimmedNotes = notes.trimmingCharacters(in: .whitespaces)
        // Save with the latest observed metrics. Waiting for another Health
        // query here can strand Finish & save when the Health daemon stalls.
        let minutes = durationMinutes == 0 ? elapsedMinutes : durationMinutes
        let energy = liveMetrics?.closingEnergy(
            met: WorkoutMetrics.met(forTemplateNamed: template.name),
            weightLbs: profiles.first?.weightLbs,
            elapsedMinutes: Double(minutes)
        )
        // Manual entry wins; otherwise take the HealthKit-measured distance.
        var meters: Double?
        if template.trackDistance {
            if let typed = TypedNumber.decimal(distanceText), typed > 0 {
                meters = typed
            } else if let measured = liveMetrics?.distanceMeters, measured > 50 {
                meters = measured.rounded()
            }
        }
        do {
            // The session keeps the measured or estimated calories as before;
            // the effort record takes only measured energy. avgHR comes from
            // Health's readings for the session after it saves.
            try service.endSession(
                session,
                durationMinutes: minutes,
                distanceMeters: meters,
                intensity: intensity,
                caloriesKcal: energy?.kcal,
                notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
                effort: SessionEffortInput(userEffort: effortRating.map(Double.init), measuredKcal: energy?.measuredKcal)
            )
            liveMetrics?.end()
            WorkoutPresenceService.shared.end()
            await WorkoutLiveActivityController.endAll()
            completionCount &+= 1
            LogFeedbackCenter.shared.confirm(IdentityCopy.workoutLogged)
            dismiss()
        } catch {
            errorMessage = "Your workout hasn't saved yet. Try Finish & save again. \(error.localizedDescription)"
        }
    }
}
