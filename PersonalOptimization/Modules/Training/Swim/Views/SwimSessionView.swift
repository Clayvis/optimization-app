import SwiftUI
import SwiftData
import HealthKit

struct SwimSessionView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]

    /// When true (Training hub tile), the session starts immediately using the
    /// most recent session's water type, pool length, and location instead of
    /// stopping at the setup form. Resumes an in-progress session first.
    var autoStart: Bool = false

    @State private var session: SwimSession?
    @State private var service: SwimService?
    @State private var startedAt = Date()

    @State private var poolLengthMeters: Double = 25
    @State private var locationText: String = ""
    @State private var waterType: SwimWaterType = .pool

    @State private var lapsExact: Int = 0
    /// The exact-distance field's text, read when Set is tapped (a number
    /// pad has no Return key to commit a value-bound field).
    @State private var metersText: String = ""
    @FocusState private var metersFocused: Bool
    /// True from the End tap until the screen closes or the save fails, so a
    /// second tap can't save the swim twice.
    @State private var ending = false
    @State private var errorMessage: String?
    @State private var completionCount: Int = 0
    @State private var liveMetrics: LiveWorkoutMetrics?
    /// Optional 1-10 rating chosen before ending; nil means skipped.
    @State private var effortRating: Int?
    /// The most recent Health workout of this kind, loaded by the setup
    /// form (LastWorkoutRecapRow has nothing to show until it exists).
    @State private var lastRecap: WorkoutRecap?

    var body: some View {
        Group {
            if let session, let service {
                content(session: session, service: service)
            } else {
                setupContent
            }
        }
        .navigationTitle("Swim")
        .task { resumeIfNeeded() }
        .liveWorkoutMetricsPolling(liveMetrics)
        .appHaptic(.success, sound: .complete, trigger: completionCount)
        .keyboardDoneButton { metersFocused = false }
        .safeAreaInset(edge: .top) {
            if let errorMessage {
                ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                    .padding(.horizontal)
            }
        }
    }

    /// Resume an in-progress swim session that the user navigated away from.
    /// With `autoStart`, falls through to starting a fresh session seeded from
    /// the most recent session's settings when nothing is in progress.
    private func resumeIfNeeded() {
        guard session == nil else { return }
        let svc = SwimService(modelContext: modelContext, healthKit: LiveHealthKitService.shared)
        if let active = svc.currentSession(at: Date()) {
            session = active
            service = svc
            startedAt = active.date
            poolLengthMeters = active.poolLengthMeters
            locationText = active.location ?? ""
            waterType = active.waterType
            lapsExact = active.laps
            metersText = TypedNumber.text(active.totalMeters)
            beginLiveMetrics(from: active.date)
            return
        }
        if autoStart {
            prefillFromLastSession()
            start()
        }
    }

    /// Seeds the setup fields from the most recent SwimSession so an
    /// auto-started session lands at the user's usual pool.
    private func prefillFromLastSession() {
        let descriptor = FetchDescriptor<SwimSession>(
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        guard let last = modelContext.fetchOrEmpty(descriptor).first else { return }
        poolLengthMeters = last.poolLengthMeters
        locationText = last.location ?? ""
        waterType = last.waterType
    }

    @ViewBuilder
    private var setupContent: some View {
        Form {
            Section("Where") {
                Picker("Water type", selection: $waterType) {
                    ForEach(SwimWaterType.allCases, id: \.rawValue) { t in
                        Text(t.displayName).tag(t)
                    }
                }
                .pickerStyle(.segmented)

                TextField("Location", text: $locationText)
                    .autocapitalization(.words)
                    .accessibilityLabel("Location")

                let recents = recentLocations()
                if !recents.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(recents, id: \.self) { name in
                                Button {
                                    locationText = name
                                } label: {
                                    Text(name)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Theme.inkRaised)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .accessibilityLabel("Recent locations")
                }
            }

            if waterType == .pool {
                Section("Pool length") {
                    Stepper(value: $poolLengthMeters, in: 10...100, step: 5) {
                        Text("\(Int(poolLengthMeters)) m")
                    }
                    .accessibilityValue("\(Int(poolLengthMeters)) meters")
                }
            }

            Section {
                LastWorkoutRecapRow(recap: lastRecap)
                Button {
                    start()
                } label: {
                    Label("Start session", systemImage: "play.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("swim.start")
            }
        }
        .task { lastRecap = await LastWorkoutRecapRow.latest(of: [.swimming]) }
    }

    @ViewBuilder
    private func content(session: SwimSession, service: SwimService) -> some View {
        Form {
            Section("Session") {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack {
                        Image(systemName: "figure.pool.swim").foregroundStyle(.cyan)
                        Text(formatDuration(context.date.timeIntervalSince(startedAt)))
                            .font(.title3.weight(.semibold))
                            .monospacedDigit()
                        Spacer()
                        Text("\(session.laps) lap\(session.laps == 1 ? "" : "s") · \(Int(session.totalMeters)) m")
                            .font(.subheadline.weight(.medium))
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

            if session.waterType == .pool {
                poolEntrySection(session: session, service: service)
            } else {
                openWaterEntrySection(session: session, service: service)
            }

            EffortRatingSection(effort: $effortRating, identifier: "swim.effort")

            Section {
                Button(role: .destructive) {
                    // Set before the first await to close the double-tap window.
                    guard !ending else { return }
                    ending = true
                    metersFocused = false
                    Task { await end(service: service, session: session) }
                } label: {
                    Label(ending ? "Saving…" : "End session", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity)
                }
                .disabled(ending)
                .accessibilityIdentifier("swim.end")
            }
        }
        // Keep the exact-value controls on the logged totals, so Set never
        // writes back a stale number over laps added with the quick buttons.
        .onChange(of: session.laps) { _, laps in lapsExact = laps }
        .onChange(of: session.totalMeters) { _, meters in
            if !metersFocused { metersText = TypedNumber.text(meters) }
        }
    }

    @ViewBuilder
    private func poolEntrySection(session: SwimSession, service: SwimService) -> some View {
        Section("Add laps") {
            HStack(spacing: 8) {
                ForEach([1, 2, 5, 10], id: \.self) { count in
                    Button {
                        _ = try? service.logLap(in: session, count: count)  // MARK: try? justified - best-effort; failure logged inside the called function.
                    } label: {
                        Text("+\(count)")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .dojoCardSurface()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add \(count) lap\(count == 1 ? "" : "s")")
                }
            }
        }

        Section("Set exact laps") {
            HStack {
                Stepper("Laps: \(lapsExact)", value: $lapsExact, in: 0...500)
                Button("Set") {
                    _ = try? service.setExactLaps(in: session, laps: lapsExact)  // MARK: try? justified - best-effort; failure logged inside the called function.
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder
    private func openWaterEntrySection(session: SwimSession, service: SwimService) -> some View {
        Section("Add meters") {
            HStack(spacing: 8) {
                ForEach([100.0, 250.0, 500.0, 1000.0], id: \.self) { m in
                    Button {
                        _ = try? service.logMeters(in: session, meters: m)  // MARK: try? justified - best-effort; failure logged inside the called function.
                    } label: {
                        Text("+\(Int(m))")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .dojoCardSurface()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add \(Int(m)) meters")
                }
            }
        }

        Section("Set exact distance") {
            HStack {
                TextField("Meters", text: $metersText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.leading)
                    .focused($metersFocused)
                    .accessibilityLabel("Meters")
                Button("Set") {
                    metersFocused = false
                    guard let meters = TypedNumber.decimal(metersText), meters >= 0 else {
                        errorMessage = "Enter the distance in meters."
                        return
                    }
                    _ = try? service.setExactDistance(in: session, meters: meters)  // MARK: try? justified - best-effort; failure logged inside the called function.
                    metersText = TypedNumber.text(session.totalMeters)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func recentLocations() -> [String] {
        let svc = SwimService(modelContext: modelContext, healthKit: nil)
        return svc.recentLocations(limit: 5)
    }

    private func start() {
        let svc = SwimService(modelContext: modelContext, healthKit: LiveHealthKitService.shared)
        do {
            let trimmed = locationText.trimmingCharacters(in: .whitespaces)
            let s = try svc.startSession(
                at: Date(),
                poolLengthMeters: poolLengthMeters,
                location: trimmed.isEmpty ? nil : trimmed,
                waterType: waterType
            )
            startedAt = Date()
            session = s
            service = svc
            lapsExact = s.laps
            metersText = TypedNumber.text(s.totalMeters)
            errorMessage = nil
            beginLiveMetrics(from: startedAt)
            Task { _ = await WorkoutLiveActivityController.start(workoutType: "Swim", startDate: startedAt) }
        } catch {
            errorMessage = "Couldn't start your swim. \(error.localizedDescription)"
        }
    }

    private func beginLiveMetrics(from start: Date) {
        WorkoutPresenceService.shared.start(type: "Swim", at: start)
        liveMetrics?.end()
        let metrics = LiveWorkoutMetrics(
            healthKit: LiveHealthKitService.shared,
            sessionStart: start,
            activityType: .swimming
        )
        metrics.begin()
        liveMetrics = metrics
    }

    private func end(service: SwimService, session: SwimSession) async {
        // A swim resumed on a later day is capped instead of saving the
        // whole time it sat open.
        let mins = SessionElapsed.minutes(from: startedAt, to: Date(),
                                          calendar: UserCalendar.current(modelContext: modelContext))
        // Measured energy when available, MET fallback otherwise, so the
        // Health workout row carries calories for phone-only swims too. A
        // slow Health answer can't hold the swim open.
        await liveMetrics?.refreshOnce(atMost: .seconds(4))
        let energy = liveMetrics?.closingEnergy(
            met: WorkoutMetrics.met(for: .swim),
            weightLbs: profiles.first?.weightLbs,
            elapsedMinutes: Double(mins)
        )
        let effort = SessionEffortInput(userEffort: effortRating.map(Double.init), measuredKcal: energy?.measuredKcal)
        do {
            try service.endSession(session, durationMinutes: mins, estimatedCalories: energy?.kcal, effort: effort)
            liveMetrics?.end()
            WorkoutPresenceService.shared.end()
            await WorkoutLiveActivityController.endAll()
            completionCount &+= 1
            LogFeedbackCenter.shared.confirm(IdentityCopy.workoutLogged)
            dismiss()
        } catch {
            ending = false
            errorMessage = "Your swim hasn't saved yet. Try End session again. \(error.localizedDescription)"
        }
    }

    private func formatDuration(_ s: TimeInterval) -> String {
        let total = Int(s)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
