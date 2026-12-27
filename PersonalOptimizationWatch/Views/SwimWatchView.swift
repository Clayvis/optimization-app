import SwiftUI
import SwiftData
import WatchKit

#if os(watchOS)

/// Pool swim on the watch: laps by tap, live heart rate and energy. End saves
/// the session with the measured average heart rate, then asks for effort.
struct SwimWatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.isLuminanceReduced) private var dimmed
    let resume: SwimSession?
    let onClose: () -> Void

    @State private var flow = WatchWorkoutFlow(kind: .swim, title: "Swim",
                                               activityType: .swimming, locationType: .indoor)
    @State private var session: SwimSession?
    @State private var service: SwimService?
    @State private var lapError: String?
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

    private func content(session: SwimSession, service: SwimService) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                WorkoutStatsHeader(flow: flow)
                Text("\(session.laps) laps · \(Int(session.totalMeters)) m")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(session.laps) laps, \(Int(session.totalMeters)) meters")
                Button {
                    do {
                        try service.logLap(in: session, count: 1)
                        lapError = nil
                        WKInterfaceDevice.current().play(.success)
                    } catch {
                        lapError = "Lap not saved. \(error.localizedDescription)"
                        WKInterfaceDevice.current().play(.failure)
                    }
                } label: {
                    Label("+1 lap", systemImage: "plus.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel("Add one lap")
                if let lapError {
                    Text(lapError)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                WorkoutControls(flow: flow,
                                onEnd: { Task { await end(session: session, service: service) } },
                                onDiscard: { Task { await discard(session: session, service: service) } })
            }
            .padding(.horizontal, 4)
        }
    }

    /// A reopened unfinished swim attaches to the recovered workout (still
    /// recording, or ended and restored after a relaunch) under the stored
    /// context's id, the ledger and presence id it started with; starting
    /// would record a second Health workout and replace the result.
    private func beginOrAttach() async {
        let live = LiveWorkoutSessionService.shared
        if let resume, resume.durationMinutes == 0, live.hasAttachableWorkout {
            session = resume
            service = SwimService(modelContext: modelContext)
            flow.attach(workoutID: live.context?.workoutID ?? UUID(), start: resume.date)
            return
        }
        guard await flow.countdown() else { return }
        await begin(withHealth: true)
    }

    private func begin(withHealth: Bool) async {
        await flow.start(withHealth: withHealth, modelContext: modelContext) {
            let svc = SwimService(modelContext: modelContext)
            let created: SwimSession
            if let resume, resume.durationMinutes == 0 {
                created = resume
            } else {
                // The pool from the person's last swim (the phone remembers
                // it the same way); 25 m and no location for a first swim.
                var lastSwim = FetchDescriptor<SwimSession>(sortBy: [SortDescriptor(\.date, order: .reverse)])
                lastSwim.fetchLimit = 1
                let last = modelContext.fetchFirstOrNil(lastSwim)
                created = try svc.startSession(at: Date(), poolLengthMeters: last?.poolLengthMeters ?? 25,
                                               location: last?.location)
            }
            session = created
            service = svc
            return (UUID(), created.date)
        }
    }

    private func end(session: SwimSession, service: SwimService) async {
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

    private func discard(session: SwimSession, service: SwimService) async {
        await flow.discard {
            try service.discardSession(session)
            self.session = nil
        }
    }
}

#endif
