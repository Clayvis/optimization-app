import Foundation

/// How long a session ran when the user ends it, and how its start reads in
/// the In progress banner. A session left running and resumed on a later
/// day would otherwise save "now minus start" (a day or more) as its
/// duration, so a session that started on an earlier calendar day is capped.
///
/// Foundation only, so the rules are testable without a device.
enum SessionElapsed {
    /// The longest duration saved for a session that started on an earlier
    /// calendar day than the one it ends on.
    static let staleCapMinutes = 240

    /// Shown on a session screen when the session started on an earlier day.
    static let staleNote = "This session started on an earlier day. Ending it saves at most 4 hours."

    /// True when `start` falls on an earlier calendar day than `now`.
    static func startedOnEarlierDay(_ start: Date, now: Date, calendar: Calendar) -> Bool {
        calendar.startOfDay(for: start) < calendar.startOfDay(for: now)
    }

    /// Whole minutes from `start` to `now`, at least 1. Capped at
    /// `staleCapMinutes` when `start` is on an earlier calendar day.
    static func minutes(from start: Date, to now: Date, calendar: Calendar) -> Int {
        let raw = max(1, Int(now.timeIntervalSince(start) / 60))
        guard startedOnEarlierDay(start, now: now, calendar: calendar) else { return raw }
        return min(raw, staleCapMinutes)
    }

    /// The end time to save: `now`, or `start` plus the cap when the session
    /// started on an earlier day and ran past the cap.
    static func end(from start: Date, to now: Date, calendar: Calendar) -> Date {
        guard startedOnEarlierDay(start, now: now, calendar: calendar),
              now.timeIntervalSince(start) > TimeInterval(staleCapMinutes * 60) else { return now }
        return start.addingTimeInterval(TimeInterval(staleCapMinutes * 60))
    }

    /// "started 18:05" today, "started yesterday 18:05", or
    /// "started Dec 3, 18:05" for an earlier day.
    static func startedLabel(_ start: Date, now: Date, calendar: Calendar) -> String {
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.dateFormat = "HH:mm"
        let clock = time.string(from: start)
        let startDay = calendar.startOfDay(for: start)
        let today = calendar.startOfDay(for: now)
        if startDay >= today { return "started \(clock)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), startDay == yesterday {
            return "started yesterday \(clock)"
        }
        let day = DateFormatter()
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.setLocalizedDateFormatFromTemplate("MMMd")
        return "started \(day.string(from: start)), \(clock)"
    }
}
