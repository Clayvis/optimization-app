import SwiftUI
import SwiftData

struct FastingView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var service: FastingService?
    @State private var showingBreakSheet = false
    @State private var showingManualEndSheet = false
    @State private var actionFeedback: String?
    @State private var showingPlanSheet = false
    @State private var refresh = 0
    /// What the screen shows apart from the ticking clock, read from
    /// SwiftData once per change instead of on every 1 s tick.
    @State private var snapshot: FastingSnapshot?
    /// Bumped after a fast is started or ended, so the snapshot is reread
    /// at once rather than at its next scheduled refresh.
    @State private var snapshotRequest = 0

    var embedded = false

    private var screen: some View {
        content
            .navigationTitle(SkinWord.screenFasting.text)
            .scrollContentBackground(.hidden)
            .background(DojoBackground())
    }

    var body: some View {
        Group {
            if embedded { screen } else { NavigationStack { screen } }
        }
        .task {
            await loadService()
        }
    }

    @ViewBuilder
    private var content: some View {
        if let service, let profile = profiles.first {
            mainContent(service: service, profile: profile)
        } else {
            ProgressView()
                .task {
                    if profiles.isEmpty {
                        _ = ProfileService.currentOrCreate(modelContext: modelContext)
                    }
                }
        }
    }

    @ViewBuilder
    private func mainContent(service: FastingService, profile: UserProfile) -> some View {
        // The first render reads synchronously; the task below keeps it fresh.
        let snap = snapshot ?? FastingSnapshot.make(service: service, profile: profile, at: Date())
        let window = snap.window
        let plan = snap.plan
        let next = snap.next

        ScrollView {
            VStack(spacing: 24) {
                if plan.enabled || window != nil {
                    // Only the ring ticks each second; it reads the snapshot's
                    // fixed dates and runs no fetch.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let now = context.date
                        fastingRing(state: snap.state,
                                    elapsed: window.map { max(0, now.timeIntervalSince($0.start)) } ?? 0,
                                    remaining: snap.remainingEnd.map { max(0, $0.timeIntervalSince(now)) },
                                    window: window,
                                    untilNext: next.map { max(0, $0.start.timeIntervalSince(now)) })
                    }
                }

                planCard(plan: plan, fasting: snap.state == .fasting)

                if plan.enabled || window != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        if let window {
                            labelRow("Started", value: format(date: window.start))
                            if window.label == "manual" {
                                labelRow("Ends", value: "When you end it")
                            } else {
                                labelRow("You can eat at", value: format(date: window.end))
                            }
                        } else if let next {
                            labelRow("Eating now", value: "until \(format(date: next.start))")
                            labelRow("Next fast ends", value: format(date: next.end))
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .dojoCardSurface()
                    .accessibilityIdentifier("fasting.status")
                }

                manualControls(service: service, profile: profile, state: snap.state, window: window,
                               manualOpen: snap.manualOpen)

                if let actionFeedback {
                    Text(actionFeedback)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if snap.state == .fasting, let window {
                    let pinned = FastingLiveActivityController.isPinned(window: window)
                    Button {
                        // Read at the tap, in case the fast changed since the
                        // last snapshot.
                        guard let current = service.activeFastWindow(at: Date(), profile: profile) else { return }
                        Task {
                            switch await FastingLiveActivityController.pin(window: current) {
                            case .pinned, .alreadyPinned:
                                actionFeedback = "Your fast is on the Lock Screen."
                            case .disabled:
                                actionFeedback = "Live Activities are off for this app. Turn them on in Settings to pin your fast."
                            case .failed:
                                actionFeedback = "Could not pin your fast to the Lock Screen."
                            }
                            snapshotRequest &+= 1
                        }
                    } label: {
                        Label(pinned ? "Pinned to Lock Screen" : "Pin to Lock Screen",
                              systemImage: pinned ? "checkmark.circle" : "lock.iphone")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(pinned)
                }

                historyCard(fasts: snap.recentFasts)
            }
            .padding()
            .id(refresh)
        }
        .readableWidth()
        // Rereads the snapshot when asked, then again at the next moment the
        // state can change on its own (a scheduled fast starting or ending),
        // and at least once a minute for writes made elsewhere.
        .task(id: SnapshotKey(refresh: refresh, request: snapshotRequest)) {
            while !Task.isCancelled {
                let fresh = FastingSnapshot.make(service: service, profile: profile, at: Date())
                snapshot = fresh
                do { try await Task.sleep(for: .seconds(max(1, fresh.validUntil.timeIntervalSinceNow))) }
                catch { break }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .userStateChanged)) { _ in
            snapshotRequest &+= 1
        }
        .sheet(isPresented: $showingPlanSheet) {
            FastingPlanSheet(profile: profile) { refresh += 1 }
                .presentationSizing(.form)
        }
        .sheet(isPresented: $showingBreakSheet, onDismiss: { snapshotRequest &+= 1 }) {
            EarlyBreakSheet(service: service, profile: profile)
                .presentationSizing(.form)
        }
        .sheet(isPresented: $showingManualEndSheet, onDismiss: { snapshotRequest &+= 1 }) {
            ManualEndSheet(service: service) { reason in
                actionFeedback = "Fast ended" + (reason.map { " (\($0))." } ?? ".")
            }
            .presentationSizing(.form)
        }
    }

    /// Manual start/stop controls. Always visible. Identity-framed copy.
    @ViewBuilder
    private func manualControls(service: FastingService,
                                profile: UserProfile,
                                state: FastingState,
                                window: FastWindow?,
                                manualOpen: Bool) -> some View {
        let canStart = state == .eating && !manualOpen
        let canEnd = manualOpen || state == .fasting

        HStack(spacing: 12) {
            Button {
                Task {
                    do {
                        _ = try service.startManualFast(profile: profile)
                        actionFeedback = "Fast started."
                        snapshotRequest &+= 1
                    } catch FastingError.alreadyFasting {
                        actionFeedback = "A fast is already in progress."
                    } catch FastingError.alreadyLoggedToday {
                        actionFeedback = FastingError.alreadyLoggedToday.errorDescription
                    } catch {
                        actionFeedback = "Could not start fast: \(error.localizedDescription)"
                    }
                }
            } label: {
                Label("Start fast now", systemImage: "play.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.actionFill)
            .disabled(!canStart)

            Button(role: .destructive) {
                if window != nil && !manualOpen {
                    showingBreakSheet = true
                } else {
                    showingManualEndSheet = true
                }
            } label: {
                Label("End fast now", systemImage: "stop.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.orange)
            .disabled(!canEnd)
        }
    }

    /// The plan in plain words, the eating window, the fasted-training
    /// answer, and the way to change them.
    private func planCard(plan: FastingPlan, fasting: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if GrandLineSkin.isActive && (plan.enabled || fasting) {
                    SpriteAnimationView(slot: fasting ? .crew(.helmsman) : .crew(.cook))
                        .frame(width: 52, height: 52)
                        .accessibilityHidden(true)
                }
                Text("Your plan")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(plan.enabled ? "Edit" : "Set up") { showingPlanSheet = true }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("fasting.editPlan")
            }
            Text(plan.summary)
                .font(.headline)
                .accessibilityIdentifier("fasting.planSummary")
            if plan.enabled {
                Text("\(plan.ratioText) · \(plan.eatingWindowText)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(plan.trainsFasted == true
                     ? "You train during your fast sometimes."
                     : plan.trainsFasted == false
                        ? "You don't train fasted, so workouts stay in your eating window."
                        : "Tell me whether you ever train during your fast.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
    }

    /// The last 7 days of finished fasts: when each ran, how long, and
    /// whether it ended early, with the average length.
    @ViewBuilder
    private func historyCard(fasts: [FastRecord]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Last 7 days")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !fasts.isEmpty {
                    let average = fasts.map(\.hours).reduce(0, +) / Double(fasts.count)
                    Text("\(fasts.count) fast\(fasts.count == 1 ? "" : "s") · avg \(String(format: "%.1f", average)) h")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if fasts.isEmpty {
                Text("Finished fasts show here, including ones you end early.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(fasts) { fast in
                HStack {
                    Text(dayFormatter.string(from: fast.start))
                        .font(.subheadline)
                        .frame(width: 44, alignment: .leading)
                    Text("\(fast.start.formatted(date: .omitted, time: .shortened)) to \(fast.end.formatted(date: .omitted, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if fast.brokeEarly {
                        Text("Ended early")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    Text(String(format: "%.1f h", fast.hours))
                        .font(.subheadline.monospacedDigit().weight(.medium))
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .dojoCardSurface()
        .accessibilityIdentifier("fasting.history")
    }

    private var dayFormatter: DateFormatter {
        let f = DateFormatter()
        f.timeZone = TimeZone.current
        f.dateFormat = "EEE"
        return f
    }


    @ViewBuilder
    private func fastingRing(state: FastingState, elapsed: TimeInterval, remaining: TimeInterval?, window: FastWindow?,
                             untilNext: TimeInterval?) -> some View {
        let progress: Double = {
            // Manual fasts have no scheduled end; show a 16h reference ring so
            // the user gets a meaningful visual without divide-by-near-zero.
            if window?.label == "manual" {
                let referenceTotal: TimeInterval = 16 * 3600
                return min(1.0, max(0.0, elapsed / referenceTotal))
            }
            guard let window else { return 0 }
            let total = window.end.timeIntervalSince(window.start)
            return total > 0 ? min(1.0, max(0.0, elapsed / total)) : 0
        }()

        ZStack {
            if GrandLineSkin.isActive {
                Circle().fill(Theme.inkRaised)
                // A fixed compass scale, independent of the fast's elapsed time.
                Circle().inset(by: 18)
                    .stroke(Theme.textSecondary.opacity(0.5), style: StrokeStyle(lineWidth: 6, dash: [2, 8.68]))
                Circle().inset(by: 18)
                    .stroke(Theme.kin, style: StrokeStyle(lineWidth: 10, dash: [3, 50.4]))
            } else {
                Circle()
                    .fill(Theme.inkRaised)
                    .shadow(color: Theme.textPrimary.opacity(0.13), radius: 9, y: 4)
                Circle().inset(by: 14)
                    .stroke(Theme.kin.opacity(0.54), style: StrokeStyle(lineWidth: 5, dash: [2, 11.87]))
                Circle().inset(by: 20).stroke(Theme.kin.opacity(0.26), lineWidth: 1)
            }
            Circle()
                .stroke(GrandLineSkin.isActive ? SeaPalette.navy : Theme.kurenai.opacity(0.20), lineWidth: 16)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    state == .fasting
                        ? AnyShapeStyle(AngularGradient(
                            colors: [Theme.kurenaiDeep, Theme.kurenai, Theme.kin],
                            center: .center))
                        : AnyShapeStyle(Theme.textTertiary),
                    style: StrokeStyle(lineWidth: 16, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.5), value: progress)

            VStack(spacing: 4) {
                if GrandLineSkin.isActive && !typeSize.isAccessibilitySize {
                    SpriteAnimationView(slot: state == .fasting ? .captainHungry : .crew(.helmsman))
                        .frame(width: 60, height: 60)
                        .accessibilityHidden(true)
                } else if !GrandLineSkin.isActive && !typeSize.isAccessibilitySize {
                    if let profile = profiles.first, profile.mascotEnabled {
                        MascotView(state: state == .fasting ? .fasting : .recovering,
                                   variant: profile.dojoCompanion)
                            .frame(width: 68, height: 68)
                            .accessibilityHidden(true)
                    } else {
                        (state == .fasting ? DojoItem.hourglass : .tea).icon(56)
                    }
                }
                Text(state == .fasting ? "Fasting" : "Eating")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if state == .fasting, let remaining {
                    Text(formatDuration(remaining))
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("remaining")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if state == .eating, let untilNext {
                    Text(formatDuration(untilNext))
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("until your fast starts")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text(formatDuration(elapsed))
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("fasted so far")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 240, height: 240)
        .padding(.top, 16)
    }

    private func labelRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary).font(.subheadline)
            Spacer()
            Text(value).font(.subheadline.weight(.medium))
        }
    }

    private func loadService() async {
        FastingService.recordFinishedFast(modelContext: modelContext)
        service = FastingService(modelContext: modelContext)
    }

    /// "Mon 10:00 PM" or "Mon 22:00", following the device's 12 or 24-hour
    /// setting.
    private func format(date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let h = Int(seconds) / 3600
        let m = (Int(seconds) % 3600) / 60
        let s = Int(seconds) % 60
        return String(format: "%d:%02d:%02d", h, m, s)
    }
}

/// Task id for the snapshot refresh loop.
private struct SnapshotKey: Hashable {
    let refresh: Int
    let request: Int
}

/// The fasting screen's state at one moment, from the same FastingService
/// calls the screen used to make on every tick. Dates stay fixed until the
/// next snapshot, so the 1 s clock derives elapsed and remaining time from
/// them without touching SwiftData.
private struct FastingSnapshot {
    let state: FastingState
    let window: FastWindow?
    /// End of the scheduled fast in effect (`remainingInFast`); nil for a
    /// manual fast or when no scheduled fast is in effect.
    let remainingEnd: Date?
    let plan: FastingPlan
    let next: FastWindow?
    let manualOpen: Bool
    let recentFasts: [FastRecord]
    /// When to read again: just past the next scheduled start or end, and
    /// no later than a minute from now.
    let validUntil: Date

    @MainActor
    static func make(service: FastingService, profile: UserProfile, at now: Date) -> FastingSnapshot {
        let plan = FastingPlan.read(from: profile)
        let window = service.activeFastWindow(at: now, profile: profile)
        let remainingEnd = service.remainingInFast(at: now, profile: profile).map { now.addingTimeInterval($0) }
        let next: FastWindow? = plan.enabled ? service.nextWindow(after: now, profile: profile) : nil
        let scheduledEnd = window?.label == "manual" ? nil : window?.end
        let boundaries = [scheduledEnd, remainingEnd, next?.start].compactMap { $0 }.filter { $0 > now }
        let minuteLater = now.addingTimeInterval(60)
        let validUntil = min(minuteLater, boundaries.min().map { $0.addingTimeInterval(1) } ?? minuteLater)
        return FastingSnapshot(state: service.state(at: now, profile: profile),
                               window: window,
                               remainingEnd: remainingEnd,
                               plan: plan,
                               next: next,
                               manualOpen: service.hasManualFastInProgress(asOf: now),
                               recentFasts: service.recentFasts(days: 7, asOf: now),
                               validUntil: validUntil)
    }
}

private struct ManualEndSheet: View {
    let service: FastingService
    let onConfirm: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var note: String = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                }
                Section("Optional note") {
                    TextField("Why end now? (optional)", text: $note, axis: .vertical)
                        .lineLimit(2...4)
                }
                Section {
                    Text("Manual end logs your fast right now without judgement. Honest data > inflated streaks.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("End fast")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("End now") {
                        let reason = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        do {
                            _ = try service.endManualFast(reason: reason.isEmpty ? nil : reason)
                        } catch FastingError.noActiveFast {
                            errorMessage = "This fast has already ended."
                            return
                        } catch {
                            errorMessage = "Could not end the fast: \(error.localizedDescription)"
                            return
                        }
                        Task { await FastingLiveActivityController.endAll() }
                        onConfirm(reason.isEmpty ? nil : reason)
                        LogFeedbackCenter.shared.confirm(reason.isEmpty ? IdentityCopy.fastClosed : IdentityCopy.fastBrokeEarly)
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct EarlyBreakSheet: View {
    let service: FastingService
    let profile: UserProfile
    @Environment(\.dismiss) private var dismiss
    @State private var selectedReason = "Hunger"
    @State private var customReason = ""
    @State private var errorMessage: String?

    private let presetReasons = ["Hunger", "Social meal", "Travel", "Sick", "Custom"]

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    ErrorBanner(message: errorMessage) { self.errorMessage = nil }
                        .listRowInsets(EdgeInsets())
                }
                Section("Reason") {
                    Picker("Why are you breaking the fast?", selection: $selectedReason) {
                        ForEach(presetReasons, id: \.self) { reason in
                            Text(reason).tag(reason)
                        }
                    }
                    if selectedReason == "Custom" {
                        TextField("Describe", text: $customReason, axis: .vertical)
                            .lineLimit(2...4)
                    }
                }

                Section {
                    Button("Confirm break") {
                        confirm()
                    }
                }
            }
            .navigationTitle("End fast early")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func confirm() {
        let reason = selectedReason == "Custom" && !customReason.isEmpty ? customReason : selectedReason
        // A failure (the fast already ended while the sheet was open, or the
        // day already holds a fast) is shown here instead of a confirmation.
        do {
            try service.logEarlyBreak(at: Date(), reason: reason, profile: profile)
        } catch FastingError.noActiveFast {
            errorMessage = "This fast has already ended, so there is nothing to break."
            return
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        Task { await FastingLiveActivityController.endAll() }
        LogFeedbackCenter.shared.confirm(IdentityCopy.fastBrokeEarly)
        dismiss()
    }
}

#Preview {
    let schema = AppSchema.schema()
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try! ModelContainer(for: schema, configurations: [config])
    let profile = UserProfile(name: "Clay", dob: Date(timeIntervalSince1970: 764985600), sex: "male")
    container.mainContext.insert(profile)
    return FastingView().modelContainer(container)
}
