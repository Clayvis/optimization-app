import SwiftUI
import SwiftData

/// Variable-reward surprise card. Shows the surprise SurpriseInsightService
/// picked for today on its unpredictable schedule. Deliberately styled unlike
/// the routine daily Coach card so it reads as an earned bonus, not a fixture.
///
/// The caller decides whether today has a surprise and inserts the card only
/// when it does. The card cannot decide for itself: with nothing to show it
/// would be an EmptyView, and SwiftUI never runs a task on one. The caller
/// also passes the day it decided for and shows the card only on that day.
@MainActor
struct SurpriseInsightCard: View {
    @Environment(\.modelContext) private var modelContext

    let surprise: SurpriseInsight
    /// Start of the day the surprise was decided for. A card still on screen
    /// after midnight marks this day, not the clock (`shownDate`), so it can
    /// never pin yesterday's surprise to today.
    let day: Date
    /// False for previews, which show a sample without touching the schedule.
    private let marksShown: Bool

    @State private var markedShown = false

    init(surprise: SurpriseInsight, day: Date, marksShown: Bool = true) {
        self.surprise = surprise
        self.day = day
        self.marksShown = marksShown
    }

    var body: some View {
        card(surprise)
            // Shown means seen: Today builds every card at once, so the
            // surprise is marked only once it is on screen.
            .onScrollVisibilityChange(threshold: 0.5) { visible in
                if visible { markShown() }
            }
    }

    private func markShown() {
        guard marksShown, !markedShown else { return }
        markedShown = true
        let shownAt = Self.shownDate(now: Date(), decidedDay: day,
                                     calendar: UserCalendar.current(modelContext: modelContext))
        SurpriseInsightService(modelContext: modelContext).markShown(asOf: shownAt, body: surprise.body)
    }

    /// When the card counts as shown: now on the day the surprise was decided
    /// for, otherwise that day itself. Marking a later day would make the
    /// service return the old text as that day's surprise and skip its
    /// cooldown.
    static func shownDate(now: Date, decidedDay: Date, calendar: Calendar) -> Date {
        calendar.isDate(now, inSameDayAs: decidedDay) ? now : decidedDay
    }

    private func card(_ s: SurpriseInsight) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.yellow)
                Text("A SURPRISE FOR YOU")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            Text(s.body)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color.purple.opacity(0.18), Color.blue.opacity(0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.purple.opacity(0.25), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Surprise insight: \(s.body)")
    }
}

#Preview {
    // swiftlint:disable force_try
    let container = try! ModelContainer(
        for: AppSchema.schema(),
        configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    )
    return List {
        SurpriseInsightCard(surprise: SurpriseInsight(body: "You move more on the days you sleep 7+ hours. The pattern is real, and it is yours."),
                            day: UserCalendar.deviceCalendar().startOfDay(for: Date()), marksShown: false)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }
    .modelContainer(container)
    // swiftlint:enable force_try
}
