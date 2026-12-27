import SwiftData
import SwiftUI

/// The Grand Line at a glance (One Piece skin), on Today and on the Ship tab:
/// a small wanted poster, rank, island and the three Haki levels. Opens the
/// Grand Line screen. When every goal of the day is done it plays the owner's
/// victory clip once that day, if one is in place.
struct GrandLineHubCard: View {
    /// The caller's clock; the card re-reads history when it changes.
    var now: Date = Date()
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @State private var progress = GrandLineProgress(inputs: GrandLineInputs())
    @State private var victory: GrandLineClip?
    @AppStorage("grandLine.lastVictoryDay") private var lastVictoryDay = ""
    private let assets = GrandLineAssets.shared

    var body: some View {
        NavigationLink {
            GrandLineView()
        } label: {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                WantedPosterView(name: profiles.first?.name ?? "Captain", bounty: progress.bounty,
                                 rank: progress.rank, compact: true)
                    .frame(width: 128)
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    SectionEyebrow(title: String(localized: "Grand Line"), tint: Theme.kin)
                    Text(progress.rank)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Label(progress.currentIsland.name, systemImage: "mappin.and.ellipse")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                    ForEach(progress.allHaki, id: \.kind) { level in
                        HStack(spacing: 6) {
                            SpriteAnimationView(slot: level.kind.slot)
                                .frame(width: 18, height: 18)
                            Text(level.kind.title)
                                .font(.caption2)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("Lv \(level.level)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Theme.kin)
                                .monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                    Label(String(localized: "Open the Grand Line"), systemImage: "arrow.up.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.kurenai)
                }
            }
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dojoCardSurface()
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(DojoPressStyle())
        .accessibilityIdentifier("grandLine.card")
        .task(id: now) { load() }
        .fullScreenCover(item: $victory) { clip in
            GrandLineClipPlayer(url: clip.url)
        }
    }

    private func load() {
        progress = GrandLineProgress(inputs: GrandLineSnapshot.inputs(modelContext: modelContext))
        let today = ProtocolGoalSnapshot.make(modelContext: modelContext, asOf: now)
        let parts = UserCalendar.current(modelContext: modelContext).dateComponents([.year, .month, .day], from: now)
        let dayKey = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        guard today.totalDomains > 0, today.completedDomains == today.totalDomains,
              lastVictoryDay != dayKey, let url = assets.mediaURL(.victory) else { return }
        lastVictoryDay = dayKey
        victory = GrandLineClip(media: .victory, url: url)
    }
}
