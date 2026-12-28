import SwiftUI
import SwiftData
import WatchKit

#if os(watchOS)

/// Basketball on the watch: live heart rate and energy, water during the
/// session and the Achilles check. End saves the session with the measured
/// average and max heart rate and zone minutes, then asks for effort.
///
/// Water is logged as it is drunk (one HydrationEntry per tap, through
/// HydrationService), so the Hydration page, the watch face and the phone see
/// it right away and the same drink is never logged twice. The count shown is
/// all water logged since the start, from any screen.
struct BasketballWatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.isLuminanceReduced) private var dimmed
    @Query private var profiles: [UserProfile]
    let resume: BasketballSession?
    let onClose: () -> Void

    @State private var flow = WatchWorkoutFlow(kind: .basketball, title: "Basketball",
                                               activityType: .basketball, locationType: .indoor)
    @State private var session: BasketballSession?
    @State private var service: BasketballService?
    @State private var hydrationService: HydrationService?
    @State private var sessionWater: Double = 0
    @State private var waterError: String?
    @State private var achilles: Int = 5
    @State private var didBegin = false

    var body: some View {
        WorkoutStageContainer(flow: flow,
                              onRetry: { Task { await begin(withHealth: true) } },
                              onStartWithoutHealth: { Task { await begin(withHealth: false) } },
                              onCancel: onClose,
                              onRate: { await flow.rate($0, modelContext: modelContext) },
                              onFinished: onClose) {
            if let session, let service {
                content(session: session, service: service)
            } else {
                ProgressView()
            }
        }
        .foregroundStyle(dimmed ? .secondary : .primary)
        .task {
            guard !didBegin else { return }
            didBegin = true
            await beginOrAttach()
        }
        .onAppear { refreshWater() }
    }

    private func content(session: BasketballSession, service: BasketballService) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                WorkoutStatsHeader(flow: flow)
                Stepper(WaterUnits.text(sessionWater, metric: metric),
                        onIncrement: { logWater(session: session, service: service) },
                        onDecrement: { undoWater(session: session, service: service) })
                    .font(.caption)
                    .accessibilityLabel("Water during the session")
                    .accessibilityValue(WaterUnits.text(sessionWater, metric: metric))
                    .accessibilityHint("Plus logs \(WaterUnits.text(waterStepOz, metric: metric)) now. Minus removes the last amount you logged here.")
                if let waterError {
                    Text(waterError)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Picker("Achilles", selection: $achilles) {
                    ForEach(1...10, id: \.self) { Text("\($0)").tag($0) }
                }
                .font(.caption2)
                .accessibilityLabel("Achilles pain rating")
                .accessibilityValue("\(achilles) out of 10")
                WorkoutControls(flow: flow,
                                onEnd: { Task { await end(session: session, service: service) } },
                                onDiscard: { Task { await discard(session: session, service: service) } })
            }
            .padding(.horizontal, 4)
        }
    }

    /// A reopened unfinished session attaches to the recovered workout (still
    /// recording, or ended and restored after a relaunch) under the stored
    /// context's id, the ledger and presence id it started with; starting
    /// would record a second Health workout and replace the result.
    private func beginOrAttach() async {
        let live = LiveWorkoutSessionService.shared
        if let resume, resume.startTime == resume.endTime, live.hasAttachableWorkout {
            session = resume
            service = BasketballService(modelContext: modelContext)
            flow.attach(workoutID: live.context?.workoutID ?? UUID(), start: resume.startTime)
            refreshWater()
            return
        }
        guard await flow.countdown() else { return }
        await begin(withHealth: true)
        refreshWater()
    }

    // MARK: - Water

    /// Millilitres for people who chose metric; storage stays in ounces.
    private var metric: Bool { profiles.first?.usesMetric == true }

    /// One tap of plus: 8 oz, or 250 mL for metric.
    private var waterStepOz: Double {
        metric ? WaterUnits.ounces(fromDisplay: 250, metric: true) : 8
    }

    private func hydration() -> HydrationService {
        if let hydrationService { return hydrationService }
        let created = HydrationService.forUser(modelContext: modelContext)
        hydrationService = created
        return created
    }

    private func refreshWater() {
        guard let session, let service else { return }
        sessionWater = service.sessionWaterOz(session, through: Date())
    }

    private func logWater(session: BasketballSession, service: BasketballService) {
        do {
            try service.logSessionWater(session, oz: waterStepOz, hydration: hydration())
        } catch {
            waterError = "Water not saved: \(error.localizedDescription)"
            WKInterfaceDevice.current().play(.failure)
            return
        }
        waterError = nil
        waterChanged(oz: waterStepOz)
    }

    private func undoWater(session: BasketballSession, service: BasketballService) {
        do {
            guard try service.undoSessionWater(session, hydration: hydration()) else { return }
        } catch {
            waterError = "Water not removed: \(error.localizedDescription)"
            WKInterfaceDevice.current().play(.failure)
            return
        }
        waterError = nil
        waterChanged(oz: -waterStepOz)
    }

    private func waterChanged(oz: Double) {
        refreshWater()
        WKInterfaceDevice.current().play(.click)
        WatchComplications.reloadAfterWaterLog()
        WatchConnectivityService.shared.send(
            WatchConnectivityEvent(kind: .waterLogged, payload: ["oz": "\(Int(oz))"])
        )
    }

    private func begin(withHealth: Bool) async {
        await flow.start(withHealth: withHealth, modelContext: modelContext) {
            let svc = BasketballService(modelContext: modelContext)
            let created: BasketballSession
            if let resume, resume.startTime == resume.endTime {
                created = resume
            } else {
                created = try svc.startSession(at: Date())
            }
            session = created
            service = svc
            return (UUID(), created.startTime)
        }
    }

    private func end(session: BasketballSession, service: BasketballService) async {
        await flow.end(modelContext: modelContext) { summary, input in
            let endTime = session.startTime.addingTimeInterval(TimeInterval(summary.durationMinutes) * 60)
            do {
                // Water was logged as it was drunk; the session total comes
                // from those entries, so nothing more is bridged here.
                _ = try service.endSession(session,
                                           endTime: endTime,
                                           achillesPostScore: achilles,
                                           hydrationOz: 0,
                                           estimatedCalories: summary.activeKcal,
                                           effort: input,
                                           waterWindowEnd: summary.end)
            } catch {
                modelContext.rollback()
                throw error
            }
        }
    }

    private func discard(session: BasketballSession, service: BasketballService) async {
        await flow.discard {
            try service.discardSession(session)
            self.session = nil
        }
    }
}

#endif
