import SwiftUI
import SwiftData

/// Confirmation for Settings > Data and about > Reset. Typing RESET is required because
/// the erase cannot be undone from inside the app.
struct ResetAppSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var confirmation = ""
    @State private var errorText: String?
    @State private var working = false

    private var confirmed: Bool {
        confirmation.trimmingCharacters(in: .whitespaces).uppercased() == "RESET"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("This erases your profile, schedule, logs, workouts, streaks and coach history on this iPhone and your watch, then takes you to setup.")
                    if PartnerStore.shared.journal != nil {
                        Text("Reset disconnects your training partner and erases your local partnership. The backup excludes partner history.")
                    }
                    Text("Your API key and your Apple Health data stay. A backup is saved first in Files > On My iPhone > PersonalOptimization > Backups.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    TextField("Type RESET to confirm", text: $confirmation)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { if confirmed && !working { Task { await reset() } } }
                        .accessibilityIdentifier("reset.confirmation")
                } footer: {
                    if let errorText {
                        Text(errorText).foregroundStyle(.red)
                    }
                }
                Section {
                    Button(role: .destructive) {
                        Task { await reset() }
                    } label: {
                        HStack {
                            Text("Erase everything and start over")
                            if working {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(!confirmed || working)
                    .accessibilityIdentifier("reset.confirm")
                }
            }
            .navigationTitle("Reset app")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(working)
                }
            }
        }
        .interactiveDismissDisabled(working)
    }

    private func reset() async {
        guard !working else { return }
        working = true
        defer { working = false }
        await SettingsView.letSpinnerDraw()
        do {
            _ = try DataResetService.resetEverything(modelContext: modelContext)
            DataResetService.clearSystemState()
            dismiss()
        } catch {
            errorText = "Nothing was erased: \(error.localizedDescription)"
        }
    }
}
