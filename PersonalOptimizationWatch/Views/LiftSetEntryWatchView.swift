import SwiftUI
import WatchKit

#if os(watchOS)

/// Logs or edits one set. Tap Weight or Reps, then turn the Digital Crown
/// (or use minus and plus); reps in reserve is 0-5 or not set. Values start
/// from the suggestion (this workout's last set, the last workout, or the
/// plan) and are only saved when the user taps Log set or Save.
struct LiftSetEntryWatchView: View {
    enum Field: Hashable {
        case weight
        case reps
    }

    let exerciseName: String
    let source: String
    let isEditing: Bool
    /// Saves the values; returns an error message to show, nil on success.
    let onSave: (WatchSetEntry.Values) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var weight: Double
    @State private var reps: Int
    @State private var rirSelection: Int
    @State private var errorMessage: String?
    @FocusState private var field: Field?
    private let restSeconds: Int

    private static let noRIR = -1

    init(exerciseName: String,
         initial: WatchSetEntry.Values,
         source: String,
         isEditing: Bool,
         onSave: @escaping (WatchSetEntry.Values) -> String?) {
        self.exerciseName = exerciseName
        self.source = source
        self.isEditing = isEditing
        self.onSave = onSave
        self.restSeconds = initial.restSeconds
        _weight = State(initialValue: initial.weightLbs)
        _reps = State(initialValue: initial.reps)
        _rirSelection = State(initialValue: initial.repsInReserve ?? Self.noRIR)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text(exerciseName)
                    .font(.headline)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                if !source.isEmpty {
                    Text(source)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                stepperRow(title: "Weight", decrement: decreaseWeight, increment: increaseWeight) {
                    valueLabel(title: "Weight", value: "\(WatchSetEntry.weightText(weight)) lb", field: .weight,
                               decrement: decreaseWeight, increment: increaseWeight)
                        .digitalCrownRotation($weight,
                                              from: WatchSetEntry.weightRange.lowerBound,
                                              through: WatchSetEntry.weightRange.upperBound,
                                              by: WatchSetEntry.weightStep,
                                              sensitivity: .medium)
                }
                stepperRow(title: "Reps", decrement: decreaseReps, increment: increaseReps) {
                    valueLabel(title: "Reps", value: "\(reps)", field: .reps,
                               decrement: decreaseReps, increment: increaseReps)
                        .digitalCrownRotation(detent: $reps,
                                              from: WatchSetEntry.repsRange.lowerBound,
                                              through: WatchSetEntry.repsRange.upperBound,
                                              by: 1,
                                              sensitivity: .low)
                }
                Picker("Reps in reserve", selection: $rirSelection) {
                    Text("Not set").tag(Self.noRIR)
                    ForEach(Array(WatchSetEntry.rirRange), id: \.self) { value in
                        Text("\(value)").tag(value)
                    }
                }
                .pickerStyle(.navigationLink)
                .accessibilityHint("How many more reps you could have done")
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Button(isEditing ? "Save" : "Log set") {
                    let values = WatchSetEntry.Values(
                        weightLbs: WatchSetEntry.snapWeight(weight),
                        reps: WatchSetEntry.clampReps(reps),
                        repsInReserve: rirSelection == Self.noRIR ? nil : WatchSetEntry.clampRIR(rirSelection),
                        restSeconds: restSeconds
                    )
                    if let message = onSave(values) {
                        errorMessage = message
                        WKInterfaceDevice.current().play(.failure)
                    } else {
                        WKInterfaceDevice.current().play(.success)
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityHint(isEditing ? "Saves the corrected set" : "Records this set")
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle(isEditing ? "Edit set" : "Log set")
        .onAppear { field = .weight }
    }

    private func decreaseWeight() { weight = WatchSetEntry.snapWeight(weight - WatchSetEntry.weightStep) }
    private func increaseWeight() { weight = WatchSetEntry.snapWeight(weight + WatchSetEntry.weightStep) }
    private func decreaseReps() { reps = WatchSetEntry.clampReps(reps - 1) }
    private func increaseReps() { reps = WatchSetEntry.clampReps(reps + 1) }

    private func stepperRow<Center: View>(title: String,
                                          decrement: @escaping () -> Void,
                                          increment: @escaping () -> Void,
                                          @ViewBuilder center: () -> Center) -> some View {
        HStack(spacing: 4) {
            Button(action: decrement) {
                Image(systemName: "minus")
            }
            .frame(width: 32)
            .accessibilityLabel("Less \(title.lowercased())")
            center()
            Button(action: increment) {
                Image(systemName: "plus")
            }
            .frame(width: 32)
            .accessibilityLabel("More \(title.lowercased())")
        }
    }

    /// The value the Digital Crown moves once it has focus (tap to focus).
    private func valueLabel(title: String,
                            value: String,
                            field target: Field,
                            decrement: @escaping () -> Void,
                            increment: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
        .background(field == target ? Color.accentColor.opacity(0.25) : Color.gray.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: increment()
            case .decrement: decrement()
            @unknown default: break
            }
        }
        .focusable()
        .focused($field, equals: target)
        .onTapGesture { field = target }
    }
}

#endif
