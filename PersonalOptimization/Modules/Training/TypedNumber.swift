import Foundation

/// Numbers typed into a text field on a session screen. The screens bind
/// their number fields to text and read it with these, because a
/// `TextField(value:format:)` only commits on Return or focus loss and the
/// number pads have no Return key, so a typed value could be ignored when
/// the user tapped Log set or Set straight after typing.
///
/// Foundation only, so the parsing is testable without a device.
enum TypedNumber {
    /// The number in `text`, read in `locale` ("1,5" in a comma locale),
    /// with a plain "1.5" accepted too. Nil when empty, unreadable or not finite.
    static func decimal(_ text: String, locale: Locale = .current) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        let value = formatter.number(from: trimmed)?.doubleValue ?? Double(trimmed)
        guard let value, value.isFinite else { return nil }
        return value
    }

    /// A whole number in `text`, nil when it has a fraction or can't be read.
    static func whole(_ text: String, locale: Locale = .current) -> Int? {
        guard let value = decimal(text, locale: locale), value.rounded() == value,
              abs(value) < 1_000_000_000 else { return nil }
        return Int(value)
    }

    /// `value` as editable text in `locale`: no grouping, up to two decimals.
    static func text(_ value: Double, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}
