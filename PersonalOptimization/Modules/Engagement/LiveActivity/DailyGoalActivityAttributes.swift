import Foundation
import ActivityKit

/// Live Activity attributes for the daily protocol goal (build sheet section 1+2:
/// the goal IS the visual). The completion shape lives on the lock screen and
/// Dynamic Island so the user reads today's state without opening the app or
/// reading a number. `dayStart` identifies the day so the controller can replace
/// a stale prior-day activity.
public struct DailyGoalActivityAttributes: ActivityAttributes {
    public typealias ContentState = State

    public let dayStart: Date

    public struct State: Codable, Hashable, Sendable {
        public let completedDomains: Int
        public let totalDomains: Int
        public let streak: Int
        public var statusMessage: String?
        public var updatedAt: Date?
        // Optional so an activity started by an older build still decodes.
        /// Short names of the tracks still open today ("Train", "Water").
        public var openTracks: [String]?
        /// The schedule block happening now, else the next one.
        public var focusTitle: String?
        public var focusStart: Date?
        public var focusEnd: Date?
        /// One Piece skin: the file name of the captain's frame the app
        /// copied into the App Group, nil with the skin off. The image is
        /// read from that folder when the status is drawn.
        public var spriteFile: String?

        public init(completedDomains: Int, totalDomains: Int, streak: Int, statusMessage: String? = nil,
                    updatedAt: Date? = nil, openTracks: [String]? = nil, focusTitle: String? = nil,
                    focusStart: Date? = nil, focusEnd: Date? = nil, spriteFile: String? = nil) {
            self.statusMessage = statusMessage
            self.updatedAt = updatedAt
            self.completedDomains = completedDomains
            self.totalDomains = totalDomains
            self.streak = streak
            self.openTracks = openTracks
            self.focusTitle = focusTitle
            self.focusStart = focusStart
            self.focusEnd = focusEnd
            self.spriteFile = spriteFile
        }

        /// 0...1 completion fraction, guarded against a zero denominator.
        public var progress: Double {
            totalDomains > 0 ? Double(completedDomains) / Double(totalDomains) : 0
        }

        public var isComplete: Bool {
            totalDomains > 0 && completedDomains >= totalDomains
        }

        public var remaining: Int { max(0, totalDomains - completedDomains) }

        /// One line that says what is left and why it matters, for the
        /// expanded Dynamic Island. Names the open track when only one is left.
        public var nudge: String {
            guard totalDomains > 0 else { return "Nothing to close today" }
            if isComplete {
                return streak > 0 ? "All closed. \(streak)-day streak" : "All closed today. Nice work"
            }
            let lastOne = remaining == 1 ? openTracks?.first : nil
            if streak > 0 {
                if let lastOne { return "Just \(lastOne) left to keep your \(streak)-day streak" }
                return "\(remaining) to go to keep your \(streak)-day streak"
            }
            if let lastOne { return "Just \(lastOne) left to close the day" }
            if completedDomains == 0 { return "Close one track to get rolling" }
            return "\(completedDomains) down, \(remaining) to go"
        }

        /// A few characters for the compact Dynamic Island when no block is
        /// close: the last open track by name, else how many are left.
        public var compactLabel: String {
            if isComplete { return "Done" }
            if remaining == 1, let lastOne = openTracks?.first { return lastOne }
            return "\(remaining) left"
        }

        /// The block worth counting down to: one under way, or one starting
        /// within `window` (an hour in the compact island, where width is
        /// tight). Nil otherwise.
        public func countdown(asOf now: Date, window: TimeInterval = 3600) -> (title: String, target: Date, isNow: Bool)? {
            guard let focusTitle else { return nil }
            if let start = focusStart, let end = focusEnd, start <= now, now < end {
                return (focusTitle, end, true)
            }
            if let start = focusStart, start > now, start.timeIntervalSince(now) <= window {
                return (focusTitle, start, false)
            }
            return nil
        }

        /// The words in front of the timer, so the Lock Screen says what it
        /// counts: "Deep work ends in" while the block runs, "Lift starts in"
        /// before it starts.
        public static func countdownLabel(title: String, isNow: Bool) -> String {
            isNow ? "\(title) ends in" : "\(title) starts in"
        }
    }

    public init(dayStart: Date) {
        self.dayStart = dayStart
    }
}
