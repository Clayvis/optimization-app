import SwiftUI
import SwiftData
import HealthKit

struct BasketballSessionView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]

    @State private var session: BasketballSession?
    @State private var service: BasketballService?
    @State private var startedAt = Date()
    /// Water logged since the start, from any screen (entries, not a draft).
    @State private var sessionWaterOz: Double = 0
    @State private var waterError: String?
    @State private var achillesScore: Int = 5
    @State private var ended = false
    /// True from the End tap until the screen closes or the save fails, so a
    /// second tap can't save the game twice.
    @State private var ending = false
    @State private var errorMessage: String?
    @State private var liveMetrics: LiveWorkoutMetrics?
    /// Optional 1-10 rating chosen before ending; nil means skipped.
    @State private var effortRating: Int?
    /// The most recent Health workout of this kind, loaded by the setup
    /// form (LastWorkoutRecapRow has nothing to show until it exists).
    @State private var lastRecap: WorkoutRecap?

    private var achillesCheckInEnabled: Bool {
        profiles.first?.achillesCheckInEnabled ?? false
    }

    var body: some View {
        Group {
            if let session, let service {
                content(session: session, service: service)
            } else {
                readyContent
            }
        }
        .navigationTitle("Basketball")
        .task { resumeIfActive() }
        .onAppear {
            // Water logged on the Hydration tab mid-game counts here too.
            if let session, let service { sessionWaterOz = service.sessionWaterOz(session, through: Date()) }
        }
        .liveWorkoutMetricsPolling(liveMetrics)
        .appHaptic(.success, sound: .complete, trigger: ended)
        .safeAreaInset(edge: .top) {
            if let errorMessage {
                ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    .padding(.horizontal)
            }
        }
    }

    // MARK: - Ready state (nothing inserted until the user starts)

    @ViewBuilder
    private var readyContent: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "basketball.fill")
                        .font(.title)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Court session")
                            .font(.headline)
                        Text("Timer, hydration, and Achilles check-in. Apple Health fills in calories and distance as you play.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                LastWorkoutRecapRow(recap: lastRecap)
            }

            if achillesCheckInEnabled {
                Section {
                    Label("You'll log an Achilles check-in when you finish.", systemImage: "figure.walk.motion")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    Task { await start() }
                } label: {
                    Label("Start session", systemImage: "play.circle.fill")
                        .frame(maxWidth: .infinity)
                        .font(.body.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("basketball.start")
            }
        }
        .task { lastRecap = await LastWorkoutRecapRow.latest(of: [.basketball]) }
    }

    @ViewBuilder
    private func content(session: BasketballSession, service: BasketballService) -> some View {
        Form {
            Section("Session") {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack {
                        Image(systemName: "basketball.fill").foregroundStyle(.orange)
                        Text(formatDuration(context.date.timeIntervalSince(startedAt)))
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                        Spacer()
                        Text("Live")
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
                Stepper("\(Int(sessionWaterOz)) oz",
                        onIncrement: { logWater(session: session, service: service) },
                        onDecrement: { undoWater(session: session, service: service) })
                    .accessibilityLabel("Water during the session")
                    .accessibilityValue("\(Int(sessionWaterOz)) ounces")
                    .accessibilityHint("Plus logs 8 ounces now. Minus removes the last 8 you logged here.")
                    .accessibilityIdentifier("basketball.water")
                if let waterError {
                    Text(waterError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            } header: {
                Text("Hydration during session")
            } footer: {
                Text("Each tap logs to Hydration right away. Water you log on the Hydration tab during the game counts here too.")
            }

            if achillesCheckInEnabled {
                Section("Achilles check-in (1-10)") {
                    // A menu, not ten segments: segments truncate at large text sizes.
                    Picker("Score", selection: $achillesScore) {
                        ForEach(1...10, id: \.self) { Text("\($0)").tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("basketball.achillesScore")
                }
            }

            EffortRatingSection(effort: $effortRating, identifier: "basketball.effort")

            Section {
                Button(role: .destructive) {
                    // Set before the first await to close the double-tap window.
                    guard !ending else { return }
                    ending = true
                    Task { await endWorkout(session: session, service: service) }
                } label: {
                    Label(ending ? "Saving…" : "End session", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .disabled(ending)
                .accessibilityIdentifier("basketball.end")
            }
        }
    }

    // MARK: - Lifecycle

    /// Adopts an in-progress session (user navigated away mid-game) without
    /// starting a new one. Fresh sessions wait for the Start button.
    private func resumeIfActive() {
        guard session == nil else { return }
        let svc = BasketballService(modelContext: modelContext, healthKit: LiveHealthKitService.shared)
        if let active = svc.currentSession(at: Date()) {
            session = active
            service = svc
            startedAt = active.startTime
            sessionWaterOz = svc.sessionWaterOz(active, through: Date())
            beginLiveMetrics(from: active.startTime)
        } else {
            service = svc
        }
    }

    private func start() async {
        let svc = service ?? BasketballService(modelContext: modelContext, healthKit: LiveHealthKitService.shared)
        do {
            let s = try svc.startSession(at: Date())
            startedAt = s.startTime
            session = s
            service = svc
            errorMessage = nil
            beginLiveMetrics(from: startedAt)
            _ = await WorkoutLiveActivityController.start(workoutType: "Basketball", startDate: startedAt)
        } catch {
            errorMessage = "Couldn't start your session. \(error.localizedDescription)"
        }
    }

    private func beginLiveMetrics(from start: Date) {
        WorkoutPresenceService.shared.start(type: "Basketball", at: start)
        liveMetrics?.end()
        let metrics = LiveWorkoutMetrics(
            healthKit: LiveHealthKitService.shared,
            sessionStart: start,
            activityType: .basketball
        )
        metrics.begin()
        liveMetrics = metrics
    }

    private func endWorkout(session: BasketballSession, service: BasketballService) async {
        let now = Date()
        // A game resumed on a later day is capped instead of saving the
        // whole time it sat open.
        let end = SessionElapsed.end(from: startedAt, to: now,
                                     calendar: UserCalendar.current(modelContext: modelContext))
        // Prefer HealthKit-measured energy for the Health workout row; fall
        // back to a MET estimate from body weight for phone-only sessions.
        // A slow Health answer can't hold the game open.
        await liveMetrics?.refreshOnce(atMost: .seconds(4))
        let elapsedMinutes = end.timeIntervalSince(startedAt) / 60
        let energy = liveMetrics?.closingEnergy(
            met: WorkoutMetrics.met(for: .basketball),
            weightLbs: profiles.first?.weightLbs,
            elapsedMinutes: elapsedMinutes
        )
        // Average and max heart rate and zone minutes come from Health's
        // readings for the whole game once the session saves.
        let effort = SessionEffortInput(userEffort: effortRating.map(Double.init), measuredKcal: energy?.measuredKcal)
        do {
            // Water was logged as it was drunk; the session total comes from
            // those entries, so nothing more is bridged here.
            try service.endSession(session,
                                   endTime: end,
                                   achillesPostScore: achillesCheckInEnabled ? achillesScore : nil,
                                   hydrationOz: 0,
                                   estimatedCalories: energy?.kcal,
                                   effort: effort,
                                   waterWindowEnd: now)
            liveMetrics?.end()
            WorkoutPresenceService.shared.end()
            await WorkoutLiveActivityController.endAll()
            ended = true
            LogFeedbackCenter.shared.confirm(IdentityCopy.workoutLogged)
            dismiss()
        } catch {
            ending = false
            errorMessage = "Your game hasn't saved yet. Try End session again. \(error.localizedDescription)"
        }
    }

    // MARK: - Water

    private static let waterStepOz: Double = 8

    private func logWater(session: BasketballSession, service: BasketballService) {
        do {
            try service.logSessionWater(session, oz: Self.waterStepOz,
                                        hydration: HydrationService.forUser(modelContext: modelContext))
            waterError = nil
            sessionWaterOz = service.sessionWaterOz(session, through: Date())
        } catch {
            waterError = "Water not saved: \(error.localizedDescription)"
        }
    }

    private func undoWater(session: BasketballSession, service: BasketballService) {
        do {
            try service.undoSessionWater(session, hydration: HydrationService.forUser(modelContext: modelContext))
            waterError = nil
            sessionWaterOz = service.sessionWaterOz(session, through: Date())
        } catch {
            waterError = "Water not removed: \(error.localizedDescription)"
        }
    }

    private func formatDuration(_ s: TimeInterval) -> String {
        let total = Int(s)
        return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }
}
