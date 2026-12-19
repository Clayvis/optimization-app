import SwiftUI
import SwiftData

/// Form sections that set a fasting plan: whether the user fasts, when the
/// fast starts, how long it runs (14:10 to 20:4, or any length to the half
/// hour), and whether they ever train fasted. Used by setup, Settings and the
/// Fasting tab, so all three ask the same questions.
struct FastingPlanEditor: View {
    @Binding var plan: FastingPlan
    /// True once the user picks Custom, so stepping onto a whole preset
    /// length (14, 16, 18 or 20 hours) keeps the stepper instead of snapping
    /// the picker back to the preset and hiding it.
    @State private var isCustom: Bool

    /// Start times every half hour, as minutes after midnight.
    private static let startOptions = Array(stride(from: 0, to: 24 * 60, by: 30))

    init(plan: Binding<FastingPlan>) {
        _plan = plan
        _isCustom = State(initialValue: !Self.isPreset(plan.wrappedValue.lengthMinutes))
    }

    private static func isPreset(_ lengthMinutes: Int) -> Bool {
        lengthMinutes % 60 == 0 && FastingPlan.presetHours.contains(lengthMinutes / 60)
    }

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
                switch plan.trainsFasted {
                case true?:
                    Text("Workouts can land anywhere in your day.")
                case false?:
                    Text("Workout suggestions and your schedule keep training inside your eating window.")
                case nil:
                    Text("An answer is needed: choose No or Yes. Until you answer, workouts stay in your eating window.")
                        .accessibilityIdentifier("fasting.trainsFastedNeeded")
                }
            }
        }
    }

    /// The selected preset in hours, or 0 for a custom length. Custom stays
    /// selected (with its stepper) until the user taps a preset.
    private var presetBinding: Binding<Int> {
        Binding(
            get: {
                isCustom || !Self.isPreset(plan.lengthMinutes) ? 0 : plan.lengthMinutes / 60
            },
            set: { hours in
                if hours > 0 {
                    isCustom = false
                    plan.lengthMinutes = hours * 60
                } else {
                    isCustom = true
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
