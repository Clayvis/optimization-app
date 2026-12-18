import Foundation

/// A value worked out for one calendar day. `value(on:)` returns it only on
/// that day, so a view can keep it in @State across a collapsed section or an
/// overnight suspension without ever drawing it on a later day.
struct DayScoped<Value> {
    /// Start of the day the value belongs to.
    let day: Date
    var value: Value

    func value(on day: Date) -> Value? {
        self.day == day ? value : nil
    }
}

extension DayScoped: Equatable where Value: Equatable {}
extension DayScoped: Sendable where Value: Sendable {}
