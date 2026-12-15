import SwiftUI
import SwiftData

/// Form sections that set a fasting plan: whether the user fasts, when the
/// fast starts, how long it runs (14:10 to 20:4, or any length to the half
/// hour), and whether they ever train fasted. Used by setup, Settings and the
/// Fasting tab, so all three ask the same questions.
struct FastingPlanEditor: View {
    @Binding var plan: FastingPlan

    /// Start times every half hour, as minutes after midnight.
    private static let startOptions = Array(stride(from: 0, to: 24 * 60, by: 30))

    var body: some View {
        Section {
            Toggle("I fast", isOn: $plan.enabled)
                .accessibilityIdentifier("fasting.enabled")
        } footer: {
            Text(plan.enabled
                 ? "Your fast runs every day at the same time. You can break it early or change it any time."
                 : "No fast timer, reminders or fasting streak.")
        }
        if plan.enabled {
            Section {
                Picker("Fast starts", selection: $plan.startMinute) {
                    ForEach(Self.startOptions, id: \.self) { minute in
                        Text(FastingPlan.clockText(minute)).tag(minute)
                    }
                }
                .accessibilityIdentifier("fasting.start")
                Picker("Length", selection: presetBinding) {
                    ForEach(FastingPlan.presetHours, id: \.self) { hours in
                        Text("\(hours):\(24 - hours)").tag(hours)
                    }
                    Text("Custom").tag(0)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("fasting.preset")
                if presetBinding.wrappedValue == 0 {
                    Stepper(plan.lengthText, value: $plan.lengthMinutes,
                            in: FastingPlan.minLengthMinutes...FastingPlan.maxLengthMinutes, step: 30)
                        .accessibilityIdentifier("fasting.length")
                }
            } header: {
                Text("When and how long")
            } footer: {
                Text("\(plan.summary). \(plan.eatingWindowText).")
                    .accessibilityIdentifier("fasting.summary")
            }
            Section {
                Picker("Do you ever train during your fast?", selection: $plan.trainsFasted) {
                    Text("No").tag(Bool?.some(false))
                    Text("Yes").tag(Bool?.some(true))
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("fasting.trainsFasted")
            } header: {
                Text("Do you ever train during your fast?")
            } footer: {
                Text(plan.trainsFasted == true
                     ? "Workouts can land anywhere in your day."
                     : "Workout suggestions and your schedule keep training inside your eating window.")
            }
        }
    }

    /// The selected preset in hours, or 0 for a custom length.
    private var presetBinding: Binding<Int> {
        Binding(
            get: {
                let hours = plan.lengthMinutes / 60
                return plan.lengthMinutes % 60 == 0 && FastingPlan.presetHours.contains(hours) ? hours : 0
            },
            set: { hours in
                if hours > 0 {
                    plan.lengthMinutes = hours * 60
                } else if plan.lengthMinutes % 60 == 0, FastingPlan.presetHours.contains(plan.lengthMinutes / 60) {
                    // Custom starts half an hour past the chosen preset so the
                    // stepper shows and the picker stays on Custom.
                    plan.lengthMinutes += 30
                }
            }
        )
    }
}

/// The Fasting tab's and Settings' editor in a sheet: edits a copy and
/// writes it to the profile on Save.
struct FastingPlanSheet: View {
    let profile: UserProfile
    var onSave: () -> Void = {}
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var plan: FastingPlan
    @State private var error: String?

    init(profile: UserProfile, onSave: @escaping () -> Void = {}) {
        self.profile = profile
        self.onSave = onSave
        _plan = State(initialValue: FastingPlan.read(from: profile))
    }

    var body: some View {
        NavigationStack {
            Form {
                FastingPlanEditor(plan: $plan)
                if let error {
                    Section { Text(error).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("Fasting plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .accessibilityIdentifier("fasting.save")
                }
            }
        }
    }

    private func save() {
        plan.write(to: profile)
        do {
            try modelContext.save()
            NotificationCenter.default.post(name: .userStateChanged, object: nil)
            onSave()
            dismiss()
        } catch {
            self.error = "Could not save the plan: \(error.localizedDescription)"
        }
    }
}
