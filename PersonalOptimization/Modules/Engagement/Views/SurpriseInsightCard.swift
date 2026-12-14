import SwiftUI
import SwiftData

/// Variable-reward surprise card. Shows the surprise SurpriseInsightService
/// picked for today on its unpredictable schedule. Deliberately styled unlike
/// the routine daily Coach card so it reads as an earned bonus, not a fixture.
///
/// The caller decides whether today has a surprise and inserts the card only
/// when it does. The card cannot decide for itself: with nothing to show it
/// would be an EmptyView, and SwiftUI never runs a task on one.
@MainActor
struct SurpriseInsightCard: View {
    @Environment(\.modelContext) private var modelContext

    let surprise: SurpriseInsight
    /// False for previews, which show a sample without touching the schedule.
    private let marksShown: Bool

    @State private var markedShown = false

    init(surprise: SurpriseInsight, marksShown: Bool = true) {
        self.surprise = surprise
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
        SurpriseInsightService(modelContext: modelContext).markShown(body: surprise.body)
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
                            marksShown: false)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
    }
    .modelContainer(container)
    // swiftlint:enable force_try
}
