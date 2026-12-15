import SwiftUI
import SwiftData
import WatchKit
import os

#if os(watchOS)

/// The workout screen for the router's destination.
struct WorkoutHostView: View {
    let destination: WatchWorkoutRouter.Destination
    let onClose: () -> Void

    var body: some View {
        switch destination {
        case .lift(let start):
            LiftWatchView(start: start, onClose: onClose)
        case .basketball(let resume):
            BasketballWatchView(resume: resume, onClose: onClose)
        case .swim(let resume):
            SwimWatchView(resume: resume, onClose: onClose)
        case .custom(let template, let resume):
            CustomActivityWatchView(template: template, resume: resume, onClose: onClose)
        case .recovered(let context):
            RecoveredWorkoutWatchView(context: context, onClose: onClose)
        }
    }
}

/// A workout watchOS kept running across a relaunch whose session row could
/// not be found. End saves the Health workout, a ledger entry and the effort
/// record (so the training load still counts it); Discard drops it.
struct RecoveredWorkoutWatchView: View {
    @Environment(\.modelContext) private var modelContext
    let context: LiveWorkoutContext
    let onClose: () -> Void

    @State private var flow: WatchWorkoutFlow
    @State private var didBegin = false

    init(context: LiveWorkoutContext, onClose: @escaping () -> Void) {
        self.context = context
        self.onClose = onClose
        let live = LiveWorkoutSessionService.shared
        _flow = State(initialValue: WatchWorkoutFlow(kind: context.kind,
                                                     title: context.title,
                                                     activityType: live.activityType,
                                                     locationType: .indoor))
    }

    var body: some View {
        WorkoutStageContainer(flow: flow,
                              onRetry: onClose,
                              onStartWithoutHealth: onClose,
                              onCancel: onClose,
                              onRate: { await flow.rate($0, modelContext: modelContext) },
                              onFinished: onClose) {
            ScrollView {
                VStack(spacing: 8) {
                    WorkoutStatsHeader(flow: flow)
                    Text("Workout restored after the app restarted.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    WorkoutControls(flow: flow,
                                    onEnd: { Task { await end() } },
                                    onDiscard: { Task { await flow.discard {} } })
                }
                .padding(.horizontal, 4)
            }
        }
        .task {
            guard !didBegin else { return }
            didBegin = true
            flow.attach(workoutID: context.workoutID, start: context.start)
        }
    }

    private func end() async {
        let kind = context.kind
        let title = context.title
        await flow.end(modelContext: modelContext) { summary, input in
            let calendar = UserCalendar.current(modelContext: modelContext)
            let start = summary.start
            let end = start.addingTimeInterval(TimeInterval(summary.durationMinutes) * 60)
            do {
                modelContext.insert(WorkoutEvent(date: calendar.startOfDay(for: start),
                                                 completed: true,
                                                 source: Self.source(for: kind),
                                                 sourceID: input.eventSourceID,
                                                 hkWorkoutUUID: input.hkWorkoutUUID))
                modelContext.insert(CompletionHistory(domain: .workout, timestamp: end))
                try WorkoutEffortService(modelContext: modelContext, calendar: calendar).record(
                    WorkoutEffortService.SessionInput(activity: Self.activity(for: kind),
                                                      title: title,
                                                      origin: .watch,
                                                      start: start,
                                                      end: end,
                                                      sessionRef: input.eventSourceID?.uuidString,
                                                      hkWorkoutUUID: input.hkWorkoutUUID,
                                                      activeKcal: input.measuredKcal,
                                                      averageHR: summary.averageHR,
                                                      maxHR: summary.maxHR,
                                                      zoneSeconds: summary.zoneSeconds),
                    saving: true)
            } catch {
                modelContext.rollback()
                throw error
            }
        }
    }

    private static func source(for kind: LiveWorkoutContext.Kind) -> WorkoutEventSource {
        switch kind {
        case .lift: return .lift
        case .basketball: return .basketball
        case .swim: return .swim
        case .custom: return .custom
        }
    }

    private static func activity(for kind: LiveWorkoutContext.Kind) -> WorkoutEffortActivity {
        switch kind {
        case .lift: return .lift
        case .basketball: return .basketball
        case .swim: return .swim
        case .custom: return .custom
        }
    }
}

#endif
