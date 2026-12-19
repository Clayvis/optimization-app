import SwiftUI

/// Shared body-info rows (DOB, sex, height, weight) used by the onboarding
/// step, the Settings "Body" section, and the Today prompt sheet. Binding
/// driven so each host decides when values land on `UserProfile`.
///
/// Body data earns its keep in three places: MET calorie estimates for
/// phone-only workouts, PhenoAge inputs at M5, and Coach context.
struct BodyInfoForm: View {
    @Binding var dob: Date
    @Binding var sex: String
    @Binding var heightInches: Double
    @Binding var weightLbs: Double

    /// Centimetres and kilograms instead of feet, inches and pounds. Values
    /// stay in inches and pounds on the profile; this only converts on screen.
    var usesMetric: Bool = false

    /// Shows the "Fill from Apple Health" row (hosts hide it when HealthKit
    /// hasn't been requested yet).
    var showsHealthPrefill: Bool = true

    /// The host's focus for the weight field, so the host's keyboard Done
    /// button can close it. Nil leaves focus to the system.
    var weightFocus: FocusState<Bool>.Binding?

    @State private var prefillBusy = false
    @State private var prefillNote: String?

    /// Picker window shared with setup: 1920 to 13 years ago.
    static var birthDateRange: ClosedRange<Date> {
        let cal = Calendar.current
        let low = cal.date(from: DateComponents(year: 1920, month: 1, day: 1)) ?? .distantPast
        let high = cal.date(byAdding: .year, value: -13, to: Date()) ?? Date()
        return low...high
    }

    /// Where the picker opens when a date of birth is first added.
    static let defaultBirthDate: Date =
        Calendar.current.date(from: DateComponents(year: 1990, month: 1, day: 1)) ?? Date()

    /// The date of birth is optional: `.distantPast` on the profile means
    /// none was given, and the toggle shows it as off instead of a made-up
    /// date.
    private var hasBirthDate: Binding<Bool> {
        Binding(
            get: { dob != .distantPast },
            set: { dob = $0 ? (dob == .distantPast ? Self.defaultBirthDate : dob) : .distantPast }
        )
    }

    private var feet: Int { Int(heightInches.rounded()) / 12 }
    private var inches: Int { Int(heightInches.rounded()) % 12 }
    private var centimetres: Int { Int((heightInches * 2.54).rounded()) }

    /// The weight in the person's unit, one decimal place.
    private var weightBinding: Binding<Double> {
        Binding(
            get: { usesMetric ? ((weightLbs / 2.2046226218) * 10).rounded() / 10 : weightLbs },
            set: { weightLbs = usesMetric ? $0 * 2.2046226218 : $0 }
        )
    }

    var body: some View {
        Toggle("Add date of birth", isOn: hasBirthDate)
            .accessibilityIdentifier("body.addBirthDate")
        if dob != .distantPast {
            DatePicker("Date of birth", selection: $dob, in: Self.birthDateRange, displayedComponents: .date)

            if let age = Self.age(dob: dob) {
                LabeledContent("Age", value: "\(age)")
                    .foregroundStyle(.secondary)
            }
        }

        Picker("Sex", selection: $sex) {
            Text("Female").tag("female")
            Text("Male").tag("male")
            Text("Prefer not to say").tag(QuickProfileDraft.unspecifiedSex)
        }

        if usesMetric {
            Picker("Height", selection: Binding(
                get: { min(max(centimetres, 90), 250) },
                set: { heightInches = Double($0) / 2.54 }
            )) {
                ForEach(90...250, id: \.self) { Text("\($0) cm").tag($0) }
            }
            .pickerStyle(.menu)
        } else {
            HStack {
                Text("Height")
                Spacer()
                Picker("Feet", selection: Binding(
                    get: { feet },
                    set: { heightInches = Double($0 * 12 + inches) }
                )) {
                    ForEach(3...7, id: \.self) { Text("\($0) ft").tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                Picker("Inches", selection: Binding(
                    get: { inches },
                    set: { heightInches = Double(feet * 12 + $0) }
                )) {
                    ForEach(0...11, id: \.self) { Text("\($0) in").tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Height \(feet) feet \(inches) inches")
        }

        LabeledContent(usesMetric ? "Weight (kg)" : "Weight (lb)") {
            TextField("Weight", value: weightBinding, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 100)
                .modifier(OptionalFocus(binding: weightFocus))
                .accessibilityLabel(usesMetric ? "Weight in kilograms" : "Weight in pounds")
        }

        if showsHealthPrefill {
            Button {
                Task { await prefillFromHealth() }
            } label: {
                HStack {
                    Label("Fill from Apple Health", systemImage: "heart.text.square")
                    Spacer()
                    if prefillBusy { ProgressView() }
                }
            }
            .disabled(prefillBusy)
            if let prefillNote {
                Text(prefillNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Whole-year age from DOB; nil while DOB still holds the unset sentinel.
    static func age(dob: Date, at reference: Date = Date()) -> Int? {
        guard dob != .distantPast, dob < reference else { return nil }
        let years = Calendar.current.dateComponents([.year], from: dob, to: reference).year ?? 0
        return years > 0 && years < 130 ? years : nil
    }

    private func prefillFromHealth() async {
        prefillBusy = true
        defer { prefillBusy = false }
        let snapshot = await LiveHealthKitService.shared.fetchBodyProfile()

        var filled: [String] = []
        if let date = snapshot.dateOfBirth {
            dob = date
            filled.append("age")
        }
        if let s = snapshot.biologicalSex {
            sex = s
            filled.append("sex")
        }
        if let lbs = snapshot.weightLbs {
            weightLbs = (lbs * 10).rounded() / 10
            filled.append("weight")
        }
        if let inches = snapshot.heightInches {
            heightInches = inches.rounded()
            filled.append("height")
        }
        prefillNote = filled.isEmpty
            ? "Nothing found in Apple Health. Check Health access in Settings, or enter values manually."
            : "Filled \(filled.joined(separator: ", ")) from Apple Health."
    }
}

/// `.focused(_:)` when the host gave a focus binding, else nothing.
private struct OptionalFocus: ViewModifier {
    let binding: FocusState<Bool>.Binding?

    func body(content: Content) -> some View {
        if let binding {
            content.focused(binding)
        } else {
            content
        }
    }
}

#Preview {
    @Previewable @State var dob = Calendar.current.date(from: DateComponents(year: 1995, month: 3, day: 14)) ?? Date()
    @Previewable @State var sex = "male"
    @Previewable @State var height = 74.0
    @Previewable @State var weight = 205.0
    Form {
        Section("Body") {
            BodyInfoForm(dob: $dob, sex: $sex, heightInches: $height, weightLbs: $weight)
        }
    }
}
