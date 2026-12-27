import SwiftData
import SwiftUI

/// The Grand Line at a glance (One Piece skin), on Today and on the Ship tab:
/// a small wanted poster, rank, island and the three Haki levels. Opens the
/// Grand Line screen. When every goal of the day is done it plays the owner's
/// victory clip once that day, if one is in place.
struct GrandLineHubCard: View {
    /// Clock ticks only refresh today's bounded queries.
    var now: Date = Date()
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mascotReducedMotion) private var appReduceMotion
    @State private var daily = ProtocolGoalSnapshot(streak: 0, completedDomains: 0, totalDomains: 0)
    @Query private var profiles: [UserProfile]
    @State private var progress = GrandLineProgress(inputs: GrandLineInputs())
    @Environment(\.scenePhase) private var scenePhase
    @State private var revision = 0
    @State private var victory: GrandLineClip?
    @AppStorage("grandLine.lastVictoryDay") private var lastVictoryDay = ""
    private let assets = GrandLineAssets.shared

    private var complete: Bool {
        daily.totalDomains > 0 && daily.completedDomains == daily.totalDomains
    }

    private var layout: AnyLayout {
        if typeSize.isAccessibilitySize {
            return AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.m))
        }
        return AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.m))
    }

    var body: some View {
        NavigationLink {
            GrandLineView()
        } label: {
            layout {
                WantedPosterView(name: profiles.first?.name ?? "Captain", bounty: progress.bounty,
                                 rank: progress.rank, compact: true, captain: complete ? .captainVictory : .captainIdle)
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
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            Text("Lv \(level.level)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(Theme.kin)
                                .monospacedDigit()
                        }
                    }
                    if daily.totalDomains > 0 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Today · \(daily.completedDomains) of \(daily.totalDomains)")
                                .font(.caption.bold()).monospacedDigit()
                                .foregroundStyle(Theme.textPrimary)
                            ProgressView(value: daily.progress)
                                .tint(complete ? Theme.matcha : Theme.kin)
                                .accessibilityHidden(true)
                                .animation(reduceMotion || appReduceMotion || !assets.animates
                                           ? nil : .easeOut(duration: 0.3), value: daily.progress)
                        }
                    }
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
        .onChange(of: now) { _, date in loadDay(asOf: date) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { revision += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dailyLogsRecomputed)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .userStateChanged)) { _ in revision += 1 }
        .task(id: revision) {
            // One log can trigger several notifications. Cancel superseded reads.
            if revision > 0 {
                do { try await Task.sleep(for: .milliseconds(150)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            progress = GrandLineProgress(inputs: GrandLineSnapshot.inputs(modelContext: modelContext))
            loadDay(asOf: revision == 0 ? now : Date())
        }
        .fullScreenCover(item: $victory) { clip in
            GrandLineClipPlayer(url: clip.url)
        }
    }

    private func loadDay(asOf now: Date) {
        let today = ProtocolGoalSnapshot.make(modelContext: modelContext, asOf: now)
        daily = today
        let parts = UserCalendar.current(modelContext: modelContext).dateComponents([.year, .month, .day], from: now)
        let dayKey = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        guard !reduceMotion, !appReduceMotion, assets.animates, complete,
              lastVictoryDay != dayKey, let url = assets.mediaURL(.victory) else { return }
        lastVictoryDay = dayKey
        victory = GrandLineClip(media: .victory, url: url)
    }
}
