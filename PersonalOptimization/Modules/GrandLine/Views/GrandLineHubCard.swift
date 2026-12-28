import SwiftData
import SwiftUI

/// Voyage opens on the current port. The Ship already has a live captain,
/// so its link shows the vessel and Haki levels instead.
struct GrandLineHubCard: View {
    /// Clock ticks only refresh today's bounded queries.
    var now: Date = Date()
    var aboard = false
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mascotReducedMotion) private var appReduceMotion
    @State private var daily = ProtocolGoalSnapshot(streak: 0, completedDomains: 0, totalDomains: 0)
    @State private var progress = GrandLineProgress(inputs: GrandLineInputs())
    @Environment(\.scenePhase) private var scenePhase
    @Query private var achievements: [Achievement]
    @State private var revision = 0
    @State private var victory: GrandLineClip?
    @AppStorage("grandLine.lastVictoryDay") private var lastVictoryDay = ""
    private let assets = GrandLineAssets.shared

    private var complete: Bool {
        daily.totalDomains > 0 && daily.completedDomains == daily.totalDomains
    }

    var body: some View {
        NavigationLink {
            GrandLineView()
        } label: {
            VStack(spacing: 0) {
                if aboard {
                    shipLog
                } else {
                    port
                }
                SeaPalette.brass.frame(height: 2)
                ledger
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .background(SeaPalette.navy)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: SeaPalette.navy.opacity(0.22), radius: 6, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(DojoPressStyle())
        .accessibilityIdentifier("grandLine.card")
        .accessibilityHint("Open the Grand Line, your bounty, crew and goals")
        .onChange(of: achievements.count) { _, _ in revision += 1 }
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

    private var port: some View {
        let stacked = typeSize.isAccessibilitySize
        return ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 5) {
                Label(progress.currentIsland.sea.uppercased(), systemImage: "safari.fill")
                    .font(.caption.bold()).tracking(1.4)
                    .foregroundStyle(SeaPalette.treasureGoldLight)
                Text(progress.currentIsland.name)
                    .font(.system(.title, design: .serif, weight: .black))
                    .fixedSize(horizontal: false, vertical: true)
                Text(progress.nextPortLabel)
                    .font(.footnote.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.trailing, stacked ? 0 : 116)
            .padding(.bottom, stacked ? 112 : 0)
            .padding(Theme.Space.l)
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
            .background {
                PortBackdrop(scenery: progress.currentIsland.scenery)
                    .overlay {
                        LinearGradient(stops: [
                            .init(color: SeaPalette.navy.opacity(0.96), location: 0),
                            .init(color: SeaPalette.navy.opacity(0.78), location: 0.47),
                            .init(color: .clear, location: 0.86)
                        ], startPoint: stacked ? .top : .leading, endPoint: stacked ? .bottom : .trailing)
                    }
            }
            DeckSprite(slot: complete ? .captainVictory : .captainIdle, size: 120)
                .padding(.trailing, 4)
                .padding(.bottom, 7)
        }
    }

    private var shipLog: some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                SpriteAnimationView(slot: .shipSail)
                    .frame(width: 80, height: 80)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(progress.currentIsland.name)
                    .font(.system(.title3, design: .serif, weight: .black))
                ForEach(progress.allHaki, id: \.kind) { level in
                    HStack {
                        Text(level.kind.title)
                        Spacer(minLength: 4)
                        Text("Lv \(level.level)")
                            .foregroundStyle(SeaPalette.treasureGoldLight)
                            .monospacedDigit()
                    }
                    .font(.caption.weight(.semibold))
                }
            }
        }
        .padding(Theme.Space.l)
        .background(Theme.hex(0x153650))
    }

    private var ledger: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(progress.rank)
                    .font(.caption.weight(.semibold))
                Text(GrandLineProgress.formatBounty(progress.bounty))
                    .font(.system(.headline, design: .serif, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(SeaPalette.treasureGoldLight)
                    .lineLimit(1).minimumScaleFactor(0.64)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if daily.totalDomains > 0 {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Today · \(daily.completedDomains) of \(daily.totalDomains)")
                        .font(.caption.bold()).monospacedDigit()
                    HStack(spacing: 4) {
                        ForEach(0..<daily.totalDomains, id: \.self) { index in
                            Capsule()
                                .fill(index < daily.completedDomains ? SeaPalette.brass : .white.opacity(0.28))
                                .frame(height: 6)
                        }
                    }
                    .accessibilityHidden(true)
                    .animation(reduceMotion || appReduceMotion || !assets.animates
                               ? nil : .easeOut(duration: 0.3), value: daily.progress)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 4) {
                Text("Grand Line").font(.caption.bold())
                Image(systemName: "chevron.right").font(.caption.bold()).accessibilityHidden(true)
            }
            .foregroundStyle(SeaPalette.treasureGoldLight)
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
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
