import Foundation
import WidgetKit
import SwiftData

struct FastCountdownEntry: TimelineEntry, Sendable {
    let date: Date
    let label: String        // "FASTING" or "EATING"
    let primary: String      // big text like "12:34" remaining or "starts 22:00"
    let subtitle: String     // window label or eating-state caption
    let shortLabel: String   // "FAST" or "EAT"
    let compactDuration: String
    let progress: Double     // 0..1 for circular ring
}

struct FastCountdownTimelineProvider: TimelineProvider {

    func placeholder(in context: Context) -> FastCountdownEntry {
        FastCountdownEntry(
            date: Date(),
            label: "FASTING",
            primary: "8h 12m",
            subtitle: "training fast",
            shortLabel: "FAST",
            compactDuration: "8h 12m",
            progress: 0.4
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (FastCountdownEntry) -> Void) {
        let entry = MainActor.assumeIsolated { Self.makeEntry(at: Date()) }
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FastCountdownEntry>) -> Void) {
        let entries: [FastCountdownEntry] = MainActor.assumeIsolated {
            let now = Date()
            var collected: [FastCountdownEntry] = []
            let step: TimeInterval = 5 * 60
            for offset in stride(from: TimeInterval(0), through: 6 * 3600, by: step) {
                collected.append(Self.makeEntry(at: now.addingTimeInterval(offset)))
            }
            return collected
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    @MainActor
    static func makeEntry(at date: Date) -> FastCountdownEntry {
        guard let container = sharedContainer() else {
            return openPhoneEntry(at: date, subtitle: "Open Optimization")
        }

        let context = container.mainContext
        // Read only. A complication must never insert a profile: the profile
        // is the phone's and reaches the watch in its sync snapshot. Until it
        // arrives there is no fasting plan to count down, so the entry points
        // to the iPhone instead of a default plan's countdown.
        guard let profile = context.fetchFirstOrNil(FetchDescriptor<UserProfile>()) else {
            return openPhoneEntry(at: date, subtitle: "to finish setup")
        }
        let service = FastingService(modelContext: context)

        if let window = service.currentWindow(at: date, profile: profile) {
            let total = window.end.timeIntervalSince(window.start)
            let elapsed = service.elapsedFasting(at: date, profile: profile)
            let progress = total > 0 ? min(1.0, max(0.0, elapsed / total)) : 0
            let remaining = service.remainingInFast(at: date, profile: profile) ?? 0
            return FastCountdownEntry(
                date: date,
                label: "FASTING",
                primary: compact(remaining),
                subtitle: "\(window.label) fast",
                shortLabel: "FAST",
                compactDuration: compact(remaining),
                progress: progress
            )
        }

        let next = service.nextWindow(after: date, profile: profile)
        let formatter = DateFormatter()
        // Device/user timezone, not a hardcoded JST pin, so the eating-window
        // start time reads correctly while traveling.
        formatter.timeZone = UserCalendar.timezone(modelContext: context)
        formatter.dateFormat = "HH:mm"
        return FastCountdownEntry(
            date: date,
            label: "EATING",
            primary: "starts \(formatter.string(from: next.start))",
            subtitle: "\(next.label) fast next",
            shortLabel: "EAT",
            compactDuration: formatter.string(from: next.start),
            progress: 0
        )
    }

    /// No numbers to show: the store did not open, or no profile has come
    /// from the iPhone yet.
    private static func openPhoneEntry(at date: Date, subtitle: String) -> FastCountdownEntry {
        FastCountdownEntry(
            date: date,
            label: "OPTIMIZATION",
            primary: "Open iPhone",
            subtitle: subtitle,
            shortLabel: "Open",
            compactDuration: "iPhone",
            progress: 0
        )
    }

    private static func compact(_ seconds: TimeInterval) -> String {
        let mins = max(0, Int(seconds / 60))
        if mins >= 60 {
            let h = mins / 60
            let m = mins % 60
            return m == 0 ? "\(h)h" : "\(h)h \(m)m"
        }
        return "\(mins)m"
    }

    @MainActor
    private static func sharedContainer() -> ModelContainer? {
        ComplicationStore.container()
    }
}
