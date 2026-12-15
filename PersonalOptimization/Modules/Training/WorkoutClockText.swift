import Foundation

/// Elapsed and countdown text for workout screens. With seconds ("12:05",
/// "1:02:05") while the screen is awake; minutes only ("12 min", "1 h 2 min")
/// when Always On dims it, since the dimmed screen refreshes once a minute.
///
/// Foundation only, so the formats are testable without a watch.
enum WorkoutClockText {
    static func elapsed(_ seconds: TimeInterval, showSeconds: Bool) -> String {
        let total = wholeSeconds(seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if showSeconds {
            return hours > 0
                ? String(format: "%d:%02d:%02d", hours, minutes, secs)
                : String(format: "%d:%02d", minutes, secs)
        }
        return hours > 0 ? "\(hours) h \(minutes) min" : "\(minutes) min"
    }

    /// "1:30" for a rest countdown.
    static func countdown(_ seconds: Int) -> String {
        let total = max(0, seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private static func wholeSeconds(_ seconds: TimeInterval) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return Int(min(seconds, Double(Int32.max)))
    }
}
