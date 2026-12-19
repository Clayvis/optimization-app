import SwiftUI
import SwiftData

/// Modal wrapper around `BodyInfoForm` for the Today prompt (profiles created
/// before the onboarding body step existed). Drafts locally; writes to the
/// profile only on Save.
struct BodyInfoSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]

    /// Starts unset (the profile's sentinel), so the date of birth toggle
    /// starts off instead of offering a made-up date.
    @State private var dob: Date = .distantPast
    @State private var sex: String = QuickProfileDraft.unspecifiedSex
    @State private var heightInches: Double = 70
    @State private var weightLbs: Double = 180
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Body") {
                    BodyInfoForm(
                        dob: $dob,
                        sex: $sex,
                        heightInches: $heightInches,
                        weightLbs: $weightLbs,
                        usesMetric: profiles.first?.usesMetric == true
                    )
                }
                Section {
                    Text("Powers calorie estimates for phone-only workouts, biological-age math, and Coach context. Stays on your devices.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("About you")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now") { notNow() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .task { seedFromProfile() }
        }
    }

    private func seedFromProfile() {
        guard !loaded, let profile = profiles.first else { return }
        loaded = true
        if profile.dob != .distantPast { dob = profile.dob }
        sex = profile.sex
        heightInches = profile.heightInches
        weightLbs = profile.weightLbs
    }

    /// Closing without saving hides the Today prompt for good; the same
    /// fields stay in Settings > Body.
    private func notNow() {
        if let profile = profiles.first {
            profile.setMetadata(Self.promptDismissedKey, value: true)
            modelContext.saveOrLog()
        }
        dismiss()
    }

    static let promptDismissedKey = "bodyInfo.promptDismissed"

    private func save() {
        guard let profile = profiles.first else {
            dismiss()
            return
        }
        profile.dob = dob
        profile.sex = sex
        profile.heightInches = heightInches
        profile.weightLbs = weightLbs
        modelContext.saveOrLog()
        dismiss()
    }
}

#Preview {
    BodyInfoSheet()
}
