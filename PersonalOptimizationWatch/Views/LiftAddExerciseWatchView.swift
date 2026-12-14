import SwiftUI
import WatchKit

#if os(watchOS)

/// Adds an exercise to the workout: one of the user's recent exercises (most
/// trained first) or a new name.
struct LiftAddExerciseWatchView: View {
    let names: [String]
    /// Adds the exercise; returns an error message to show, nil on success.
    let onAdd: (String) -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var errorMessage: String?

    var body: some View {
        List {
            Section {
                TextField("New exercise", text: $newName)
                    .onSubmit { add(newName) }
                    .accessibilityHint("Type or dictate a name, then submit")
            }
            if !names.isEmpty {
                Section("Recent") {
                    ForEach(names, id: \.self) { name in
                        Button(name) { add(name) }
                    }
                }
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .navigationTitle("Add exercise")
    }

    private func add(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let message = onAdd(trimmed) {
            errorMessage = message
            WKInterfaceDevice.current().play(.failure)
        } else {
            WKInterfaceDevice.current().play(.success)
            dismiss()
        }
    }
}

#endif
