import SwiftUI
import WatchKit

#if os(watchOS)

/// Elapsed time with live heart rate and energy. The elapsed time comes from
/// the live builder (pauses excluded) through a TimelineView that ticks every
/// second, and once a minute (minutes only) while Always On dims the screen.
struct WorkoutStatsHeader: View {
    let flow: WatchWorkoutFlow
    @State private var live = LiveWorkoutSessionService.shared
    @Environment(\.isLuminanceReduced) private var dimmed

    var body: some View {
        TimelineView(.periodic(from: .now, by: dimmed ? 60 : 1)) { context in
            let elapsed = WorkoutClockText.elapsed(flow.elapsed(at: context.date), showSeconds: !dimmed)
            VStack(spacing: 2) {
                Text(elapsed)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                if flow.isRecordingHealth {
                    HStack(spacing: 6) {
                        Label("\(Int(live.heartRate))", systemImage: "heart.fill")
                            .foregroundStyle(.red)
                        Spacer()
                        Label("\(Int(live.activeCaloriesKcal))", systemImage: "flame.fill")
                            .foregroundStyle(.orange)
                    }
                    .font(.caption2.monospacedDigit())
                }
                if live.isPaused {
                    Text("Paused")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.yellow)
                }
                if !flow.isRecordingHealth, let interruption = live.interruption {
                    Text(interruption)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(Color.gray.opacity(0.18))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText(elapsed: elapsed))
        }
    }

    private func accessibilityText(elapsed: String) -> String {
        var parts = ["Elapsed \(elapsed)"]
        if flow.isRecordingHealth {
            parts.append("heart rate \(Int(live.heartRate))")
            parts.append("\(Int(live.activeCaloriesKcal)) calories")
        }
        if live.isPaused { parts.append("paused") }
        return parts.joined(separator: ", ")
    }
}

/// Pause or Resume (with a live Health session), End, and Discard (confirmed).
/// Also asks "Still working out?" when `ForgottenWorkoutMonitor` thinks the
/// workout was forgotten: End workout ends it the same way as End (and so
/// does End workout on the notification), Keep going closes the question.
struct WorkoutControls: View {
    let flow: WatchWorkoutFlow
    let onEnd: () -> Void
    let onDiscard: () -> Void
    @State private var live = LiveWorkoutSessionService.shared
    @State private var monitor = ForgottenWorkoutMonitor.shared
    @State private var confirmDiscard = false

    var body: some View {
        VStack(spacing: 6) {
            if let notice = flow.notice {
                Text(notice)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            if flow.isRecordingHealth {
                Button {
                    if live.isPaused { flow.resume() } else { flow.pause() }
                } label: {
                    Label(live.isPaused ? "Resume" : "Pause", systemImage: live.isPaused ? "play.fill" : "pause.fill")
                }
                .accessibilityHint(live.isPaused ? "Continues recording the workout" : "Pauses the workout timer and heart rate")
            }
            Button(action: onEnd) {
                Label("End", systemImage: "stop.circle.fill")
            }
            .tint(.red)
            .accessibilityLabel("End workout")
            .accessibilityHint("Saves the workout, then asks how hard it was")
            if flow.canDiscard {
                Button {
                    confirmDiscard = true
                } label: {
                    Label("Discard", systemImage: "trash")
                }
                .accessibilityHint("Asks before deleting this workout")
                .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                    Button("Discard", role: .destructive, action: onDiscard)
                    Button("Keep", role: .cancel) {}
                } message: {
                    Text("Nothing from it is saved.")
                }
            } else {
                Text("Health already has this workout. End saves it here too.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .alert(monitor.prompt?.title ?? "",
               isPresented: Binding(get: { monitor.prompt != nil }, set: { _ in }),
               presenting: monitor.prompt) { _ in
            Button(GrandLineSkin.isActive ? "Drop anchor" : "End workout", role: .destructive) {
                monitor.requestEnd()
            }
            .accessibilityHint("Saves the workout, then asks how hard it was")
            Button(GrandLineSkin.isActive ? "Keep sailing" : "Keep going", role: .cancel) {
                monitor.keepGoing()
            }
            .accessibilityHint("Keeps recording. You're asked again later only if it still looks over.")
        } message: { prompt in
            Text(prompt.body)
        }
        .onChange(of: monitor.endRequested, initial: true) { _, requested in
            guard requested else { return }
            monitor.consumeEndRequest()
            onEnd()
        }
    }
}

/// Shows the screen for the flow's stage: starting, a start failure with
/// Retry, the workout itself, saving, the effort rating.
struct WorkoutStageContainer<Content: View>: View {
    let flow: WatchWorkoutFlow
    let onRetry: () -> Void
    let onStartWithoutHealth: () -> Void
    let onCancel: () -> Void
    let onRate: (Int?) async -> Void
    let onFinished: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            switch flow.stage {
            case .countdown(let seconds):
                WorkoutCountdownView(seconds: seconds, onCancel: onCancel)
            case .starting:
                ProgressView("Starting")
            case .failed(let message, let canStartWithoutHealth):
                WorkoutStartFailureView(message: message,
                                        canStartWithoutHealth: canStartWithoutHealth,
                                        onRetry: onRetry,
                                        onStartWithoutHealth: onStartWithoutHealth,
                                        onCancel: onCancel)
            case .active:
                content()
            case .ending:
                ProgressView("Saving")
            case .rating:
                WorkoutEffortWatchView(suggested: flow.suggestedEffort,
                                       notice: flow.notice,
                                       settled: flow.ratingSettled,
                                       onSave: { await onRate($0) },
                                       onSkip: { await onRate(nil) },
                                       onDone: { flow.finish() })
            case .finished:
                ProgressView()
            }
        }
        .navigationTitle(flow.title)
        .navigationBarBackButtonHidden(true)
        .onChange(of: flow.stage) { _, stage in
            if stage == .finished { onFinished() }
        }
    }
}

/// 3, 2, 1 before a workout starts recording, with Cancel.
struct WorkoutCountdownView: View {
    let seconds: Int
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text("\(seconds)")
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.tint)
                .contentTransition(.numericText())
                .accessibilityLabel("Starting in \(seconds)")
            Button("Cancel", role: .cancel, action: onCancel)
                .accessibilityHint("Closes without starting the workout")
        }
    }
}

/// Why a workout did not start, with Retry, Start without Health (when only
/// Health failed) and Cancel.
struct WorkoutStartFailureView: View {
    let message: String
    let canStartWithoutHealth: Bool
    let onRetry: () -> Void
    let onStartWithoutHealth: () -> Void
    let onCancel: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                Button("Retry", action: onRetry)
                    .buttonStyle(.borderedProminent)
                if canStartWithoutHealth {
                    Button("Start without Health", action: onStartWithoutHealth)
                        .accessibilityHint("Logs the workout without heart rate or calories")
                }
                Button("Cancel", role: .cancel, action: onCancel)
            }
            .padding(.horizontal, 4)
        }
    }
}

#endif
