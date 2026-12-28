import SwiftUI
import SwiftData
import WatchKit
import HealthKit

#if os(watchOS)

/// A user-defined activity (Running, HIIT, Yoga...) on the watch. The Health
/// workout type comes from `WorkoutMetrics.hkActivityType(forTemplateNamed:)`,
/// the same mapping the phone uses. End saves the session with the measured
/// average heart rate, energy and (when tracked) distance, then asks for effort.
struct CustomActivityWatchView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.isLuminanceReduced) private var dimmed
    let template: CustomActivityTemplate
    let resume: CustomActivitySession?
    let onClose: () -> Void

    @State private var flow: WatchWorkoutFlow
    @State private var session: CustomActivitySession?
    @State private var service: CustomActivityService?
    @State private var intensity: String = "moderate"
    @State private var didBegin = false

    init(template: CustomActivityTemplate, resume: CustomActivitySession?, onClose: @escaping () -> Void) {
        self.template = template
        self.resume = resume
        self.onClose = onClose
        let activityType = WorkoutMetrics.hkActivityType(forTemplateNamed: template.name)
        _flow = State(initialValue: WatchWorkoutFlow(kind: .custom,
                                                     title: template.name,
                                                     activityType: activityType,
                                                     locationType: WorkoutMetrics.isOutdoor(activityType) ? .outdoor : .indoor))
    }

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

    private func content(session: CustomActivitySession, service: CustomActivityService) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                WorkoutStatsHeader(flow: flow)
                if template.trackDistance && flow.isRecordingHealth {
                    Text("\(Int(LiveWorkoutSessionService.shared.distanceMeters)) m")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Distance")
                        .accessibilityValue("\(Int(LiveWorkoutSessionService.shared.distanceMeters)) meters")
                }
                Picker("Intensity", selection: $intensity) {
                    Text("Easy").tag("easy")
                    Text("Moderate").tag("moderate")
                    Text("Hard").tag("hard")
                }
                .pickerStyle(.navigationLink)
                .font(.caption2)
                .accessibilityLabel("Workout intensity")
                .accessibilityValue(intensity)
                WorkoutControls(flow: flow,
                                onEnd: { Task { await end(session: session, service: service) } },
                                onDiscard: { Task { await discard(session: session, service: service) } })
            }
            .padding(.horizontal, 4)
        }
    }

    /// A reopened unfinished activity attaches to the recovered workout
    /// (still recording, or ended and restored after a relaunch) under the
    /// stored context's id, the ledger and presence id it started with;
    /// starting would record a second Health workout and replace the result.
    private func beginOrAttach() async {
        let live = LiveWorkoutSessionService.shared
        if let resume, resume.durationMinutes == 0, live.hasAttachableWorkout {
            session = resume
            service = CustomActivityService(modelContext: modelContext,
                                            timezone: UserCalendar.timezone(modelContext: modelContext))
            flow.attach(workoutID: live.context?.workoutID ?? UUID(), start: resume.date)
            return
        }
        guard await flow.countdown() else { return }
        await begin(withHealth: true)
    }

    private func begin(withHealth: Bool) async {
        await flow.start(withHealth: withHealth, modelContext: modelContext) {
            let svc = CustomActivityService(modelContext: modelContext,
                                            timezone: UserCalendar.timezone(modelContext: modelContext))
            let created = try svc.startSession(for: template)
            session = created
            service = svc
            return (UUID(), created.date)
        }
    }

    private func end(session: CustomActivitySession, service: CustomActivityService) async {
        let tracksDistance = template.trackDistance
        let chosenIntensity = intensity
        await flow.end(modelContext: modelContext) { summary, input in
            // The service restores the unfinished session itself on failure.
            _ = try service.endSession(session,
                                       durationMinutes: summary.durationMinutes,
                                       distanceMeters: tracksDistance ? summary.distanceMeters : nil,
                                       intensity: chosenIntensity,
                                       avgHR: summary.averageBPM,
                                       caloriesKcal: summary.activeKcal,
                                       notes: nil,
                                       effort: input)
        }
    }

    private func discard(session: CustomActivitySession, service: CustomActivityService) async {
        await flow.discard {
            try service.discardSession(session)
            self.session = nil
        }
    }
}

#endif
