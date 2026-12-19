import Foundation
import WidgetKit
import SwiftData

struct CurrentBlockEntry: TimelineEntry, Sendable {
    let date: Date
    let label: String       // "NOW" or "NEXT"
    let title: String       // full activity
    let subtitle: String    // "09:30 – 11:00" or "starts 09:00"; empty for none
    let short: String       // 10-char fallback
    let compactTime: String // "10:30" or "1h 30m"; empty for none
}

struct CurrentBlockTimelineProvider: TimelineProvider {

    func placeholder(in context: Context) -> CurrentBlockEntry {
        Self.staticPlaceholder()
    }

    func getSnapshot(in context: Context, completion: @escaping (CurrentBlockEntry) -> Void) {
        let entry = MainActor.assumeIsolated { Self.makeEntry(at: Date()) }
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CurrentBlockEntry>) -> Void) {
        let entries: [CurrentBlockEntry] = MainActor.assumeIsolated {
            let now = Date()
            var collected: [CurrentBlockEntry] = []
            let step: TimeInterval = 15 * 60
            for offset in stride(from: TimeInterval(0), through: 6 * 3600, by: step) {
                collected.append(Self.makeEntry(at: now.addingTimeInterval(offset)))
            }
            return collected
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }

    static func staticPlaceholder() -> CurrentBlockEntry {
        CurrentBlockEntry(
            date: Date(),
            label: "NOW",
            title: "Study",
            subtitle: "13:00 – 14:30",
            short: "Study",
            compactTime: "1h 30m"
        )
    }

    /// Blocks with a set time drive Now, Next and the time left. A
    /// suggested workout (a training block) is a suggestion for the day, so
    /// it never gets a start time or a countdown: it shows by name only, and
    /// only when no set block is under way or still ahead.
    @MainActor
    static func makeEntry(at date: Date) -> CurrentBlockEntry {
        guard let container = sharedContainer() else {
            return openPhoneEntry(at: date, subtitle: "Open Optimization")
        }
        let context = container.mainContext
        // No profile yet: the iPhone's first snapshot (which brings the
        // schedule too) has not arrived, so "Day complete" would be wrong.
        guard context.fetchFirstOrNil(FetchDescriptor<UserProfile>()) != nil else {
            return openPhoneEntry(at: date, subtitle: "to finish setup")
        }

        let service = ScheduleService(modelContext: context)
        let today = service.todayBlocks(for: date)
        let timed = ScheduleService.timedBlocks(in: today)

        if let current = service.currentBlock(in: timed, at: date) {
            let remaining = service.timeUntilNextTransition(in: timed, from: date) ?? 0
            return CurrentBlockEntry(
                date: date,
                label: "NOW",
                title: current.activity,
                subtitle: "\(current.startTime) – \(current.endTime)",
                short: shortLabel(for: current),
                compactTime: compactDuration(remaining)
            )
        }

        if let next = service.nextBlock(in: timed, after: date) {
            return CurrentBlockEntry(
                date: date,
                label: "NEXT",
                title: next.activity,
                subtitle: "starts \(next.startTime)",
                short: shortLabel(for: next),
                compactTime: next.startTime
            )
        }

        if let workout = ScheduleService.suggestedWorkout(in: today),
           ProtocolGoalSnapshot.make(modelContext: context, asOf: date).openTracks.contains("Train") {
            return CurrentBlockEntry(
                date: date,
                label: "SUGGESTED",
                title: workout.activity,
                subtitle: "Any time today",
                short: String(workout.activity.prefix(10)),
                compactTime: ""
            )
        }

        return CurrentBlockEntry(
            date: date,
            label: "DONE",
            title: "Day complete",
            subtitle: "",
            short: "Done",
            compactTime: ""
        )
    }

    /// No schedule to show: the store did not open, or no profile has come
    /// from the iPhone yet.
    private static func openPhoneEntry(at date: Date, subtitle: String) -> CurrentBlockEntry {
        CurrentBlockEntry(
            date: date,
            label: "OPTIMIZATION",
            title: "Open iPhone",
            subtitle: subtitle,
            short: "Open",
            compactTime: "iPhone"
        )
    }

    private static func shortLabel(for block: ScheduleBlock) -> String {
        if let module = block.module, !module.isEmpty {
            return module.replacingOccurrences(of: "_", with: " ").capitalized
        }
        return String(block.activity.prefix(10))
    }

    private static func compactDuration(_ seconds: TimeInterval) -> String {
        let mins = Int(seconds / 60)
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
