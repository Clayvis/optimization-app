import SwiftUI
import SwiftData

/// V11 daily-launch polish. Foregrounds "the next thing" on TodayView so the
/// user lands on a clear next-action instead of a wall of cards. Three
/// read-only states:
///
/// 1. In a block right now: the current activity and the minutes left.
/// 2. Next block today: the upcoming activity and the minutes until it starts.
/// 3. No more blocks today: "Nothing else scheduled today".
///
/// The caller passes the current and next block, picked from the day's
/// blocks it already fetched (ScheduleService.currentBlock(in:at:) and
/// nextBlock(in:after:)), and the minutes since midnight. The card runs no
/// fetch and no timer of its own; it refreshes when the caller's clock
/// (TodayView's 60 s tick) changes those inputs.
///
/// Training blocks never reach this card: a suggested workout is a
/// suggestion for the day, never a fixed start time or a countdown. Callers
/// pick current/next from `timedBlocks(_:)`.
struct NextBlockCard: View {
    let current: ScheduleBlock?
    let next: ScheduleBlock?
    /// Minutes since local midnight at the caller's `now`.
    let nowMinutes: Int

    /// The blocks that keep a clock time on Today: every block except
    /// training ones (the day's suggested workout).
    static func timedBlocks(_ blocks: [ScheduleBlock]) -> [ScheduleBlock] {
        blocks.filter { $0.type != .training }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let current, current.type != .training {
                inProgressView(block: current)
            } else if let next, next.type != .training {
                upcomingView(block: next)
            } else {
                emptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .dojoCardSurface()
    }

    @ViewBuilder
    private func inProgressView(block: ScheduleBlock) -> some View {
        let endMinutes = ScheduleService.parseTimeToMinutes(block.endTime) ?? 0
        let remaining = max(0, endMinutes - nowMinutes)
        VStack(alignment: .leading, spacing: 4) {
            Text("In progress")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
            Text(block.activity)
                .font(.headline)
            Text("Ends at \(block.endTime), \(remaining)m left")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func upcomingView(block: ScheduleBlock) -> some View {
        let startMinutes = ScheduleService.parseTimeToMinutes(block.startTime) ?? 0
        let untilStart = max(0, startMinutes - nowMinutes)
        VStack(alignment: .leading, spacing: 4) {
            Text("Up next")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
            Text(block.activity)
                .font(.headline)
            Text("Starts at \(block.startTime), in \(untilStart)m")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func emptyView() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("All clear")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
            Text("Nothing else scheduled today.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

#if DEBUG
#Preview {
    NextBlockCard(current: nil, next: nil, nowMinutes: 0)
        .modelContainer(for: [ScheduleBlock.self], inMemory: true)
        .padding()
}
#endif
