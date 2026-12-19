import SwiftUI

/// Reads and writes decimal numbers the way the user types them: "5,2" on a
/// decimal-comma device and "5.2" everywhere, so a value typed with the
/// device's own separator is never silently dropped.
enum LocaleDecimal {
    /// The number in `text`, or nil when it holds none. Accepts the locale's
    /// decimal separator and also ".". A comma is a decimal point unless it
    /// reads as a thousands separator ("6,500", or "1,234.5").
    static func parse(_ text: String, locale: Locale = .autoupdatingCurrent) -> Double? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for space in [" ", "\u{00A0}", "\u{202F}", "'"] {
            s = s.replacingOccurrences(of: space, with: "")
        }
        guard !s.isEmpty else { return nil }
        let decimal = locale.decimalSeparator ?? "."
        let commas = s.filter { $0 == "," }.count
        let dots = s.filter { $0 == "." }.count
        if decimal == "," {
            if commas > 0 {
                // "1.234,5": dots group thousands, the comma is the point.
                s = s.replacingOccurrences(of: ".", with: "")
                guard commas == 1 else { return nil }
                s = s.replacingOccurrences(of: ",", with: ".")
            } else if dots > 1 {
                // "1.234.567": dots only group thousands.
                s = s.replacingOccurrences(of: ".", with: "")
            }
        } else if commas > 0 {
            let afterLastComma = s.split(separator: ",", omittingEmptySubsequences: false).last ?? ""
            let groupsThousands = dots > 0 || commas > 1
                || (afterLastComma.count == 3 && afterLastComma.allSatisfy(\.isNumber))
            if groupsThousands {
                s = s.replacingOccurrences(of: ",", with: "")
            } else {
                // "5,2": a decimal comma typed on a decimal-point device.
                s = s.replacingOccurrences(of: ",", with: ".")
            }
        }
        guard s.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-" || $0 == "+") }),
              let value = Double(s), value.isFinite else { return nil }
        return value
    }

    /// `value` with the locale's decimal separator and no grouping, so
    /// `parse` reads it back unchanged. Empty for nil.
    static func format(_ value: Double?, maxFractionDigits: Int = 6, locale: Locale = .autoupdatingCurrent) -> String {
        guard let value, value.isFinite else { return "" }
        return value.formatted(.number.grouping(.never)
            .precision(.fractionLength(0...max(0, maxFractionDigits)))
            .locale(locale))
    }
}

/// A number field that writes each keystroke to its binding. A
/// `TextField(value:format:)` only commits when it loses focus, so a Save,
/// Log or + button tapped with the keyboard up read the old number. Adds a
/// Done button above the keyboard (number pads have no return key).
struct DecimalField: View {
    private let title: String
    @Binding private var value: Double?
    private let maxFractionDigits: Int
    @State private var text: String
    @FocusState private var focused: Bool

    init(_ title: String, value: Binding<Double?>, maxFractionDigits: Int = 6) {
        self.title = title
        _value = value
        self.maxFractionDigits = maxFractionDigits
        _text = State(initialValue: LocaleDecimal.format(value.wrappedValue, maxFractionDigits: maxFractionDigits))
    }

    /// A non-optional number. With `zeroIsEmpty` a zero shows as an empty
    /// field (its placeholder), so typing never starts by deleting a digit.
    init(_ title: String, value: Binding<Double>, zeroIsEmpty: Bool = false, maxFractionDigits: Int = 6) {
        self.init(title,
                  value: Binding<Double?>(
                    get: { zeroIsEmpty && value.wrappedValue == 0 ? nil : value.wrappedValue },
                    set: { value.wrappedValue = $0 ?? 0 }),
                  maxFractionDigits: maxFractionDigits)
    }

    var body: some View {
        TextField(title, text: $text)
            .focused($focused)
            .onChange(of: text) { _, newText in
                let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    if value != nil { value = nil }
                } else if let parsed = LocaleDecimal.parse(trimmed), parsed != value {
                    // A half-typed number ("-" or ".") keeps the last value.
                    value = parsed
                }
            }
            .onChange(of: value) { _, newValue in
                // Set elsewhere (a stepper, a reset after logging): show it.
                let shown = LocaleDecimal.parse(text)
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, (newValue ?? 0) == 0 { return }
                if shown != newValue {
                    text = LocaleDecimal.format(newValue, maxFractionDigits: maxFractionDigits)
                }
            }
            .toolbar {
                if focused {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { focused = false }
                    }
                }
            }
    }
}
