import SwiftUI
import SwiftData
import WatchKit

#if os(watchOS)

/// Basketball on the watch: live heart rate and energy, water during the
/// session and the Achilles check. End saves the session with the measured
/// average and max heart rate and zone minutes, then asks for effort.
struct BasketballWatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.isLuminanceReduced) private var dimmed
    let resume: BasketballSession?
    let onClose: () -> Void

    @State private var flow = WatchWorkoutFlow(kind: .basketball, title: "Basketball",
                                               activityType: .basketball, locationType: .indoor)
    @State private var session: BasketballSession?
    @State private var service: BasketballService?
    @State private var hydration: Double = 0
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
    }

    private func content(session: BasketballSession, service: BasketballService) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                WorkoutStatsHeader(flow: flow)
                Stepper("\(Int(hydration)) oz", value: $hydration, in: 0...300, step: 8)
                    .font(.caption)
                    .accessibilityLabel("Water during the session")
                    .accessibilityValue("\(Int(hydration)) ounces")
                    .accessibilityHint("Adjust in 8 ounce steps")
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

    private func beginOrAttach() async {
        if let resume, LiveWorkoutSessionService.shared.isActive, resume.startTime == resume.endTime {
            session = resume
            service = BasketballService(modelContext: modelContext)
            flow.attach(workoutID: LiveWorkoutSessionService.shared.context?.workoutID ?? UUID(), start: resume.startTime)
            return
        }
        await begin(withHealth: true)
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
                _ = try service.endSession(session,
                                           endTime: endTime,
                                           achillesPostScore: achilles,
                                           hydrationOz: hydration,
                                           estimatedCalories: summary.activeKcal,
                                           effort: input)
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
