import SwiftUI
import WatchKit

#if os(watchOS)

/// After End: how hard was it, 1-10 on Apple's effort scale (Easy, Moderate,
/// Hard, All out). The Digital Crown or the minus and plus buttons move the
/// value; Save stores it on the workout's effort record and in Health, Skip
/// leaves the workout unrated (its load then comes from heart rate).
struct WorkoutEffortWatchView: View {
    let suggested: Int
    let notice: String?
    /// True when the rating step is done and only its notice remains.
    let settled: Bool
    let onSave: (Int) async -> Void
    let onSkip: () async -> Void
    let onDone: () -> Void

    @State private var effort: Int
    @State private var isSaving = false
    @FocusState private var dialFocused: Bool

    init(suggested: Int,
         notice: String?,
         settled: Bool,
         onSave: @escaping (Int) async -> Void,
         onSkip: @escaping () async -> Void,
         onDone: @escaping () -> Void) {
        self.suggested = suggested
        self.notice = notice
        self.settled = settled
        self.onSave = onSave
        self.onSkip = onSkip
        self.onDone = onDone
        _effort = State(initialValue: min(10, max(1, suggested)))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text("How hard was it?")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Button {
                        effort = max(1, effort - 1)
                    } label: {
                        Image(systemName: "minus")
                    }
                    .frame(width: 36)
                    .accessibilityLabel("Easier")
                    VStack(spacing: 0) {
                        Text("\(effort)")
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text(TrainingLoad.effortLabel(Double(effort)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .focusable()
                    .focused($dialFocused)
                    .digitalCrownRotation(detent: $effort, from: 1, through: 10, by: 1, sensitivity: .low)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Effort")
                    .accessibilityValue("\(effort) of 10, \(TrainingLoad.effortLabel(Double(effort)))")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: effort = min(10, effort + 1)
                        case .decrement: effort = max(1, effort - 1)
                        @unknown default: break
                        }
                    }
                    Button {
                        effort = min(10, effort + 1)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .frame(width: 36)
                    .accessibilityLabel("Harder")
                }
                if let notice {
                    Text(notice)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }
                if settled {
                    Button("Done", action: onDone)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(isSaving ? "Saving" : "Save") {
                        guard !isSaving else { return }
                        isSaving = true
                        let value = effort
                        Task {
                            await onSave(value)
                            isSaving = false
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSaving)
                    .accessibilityHint("Saves your effort rating for this workout")
                    Button("Skip") {
                        guard !isSaving else { return }
                        isSaving = true
                        Task {
                            await onSkip()
                            isSaving = false
                        }
                    }
                    .disabled(isSaving)
                    .accessibilityHint("Leaves this workout unrated")
                }
            }
            .padding(.horizontal, 4)
        }
        .onAppear { dialFocused = true }
    }
}

#endif
