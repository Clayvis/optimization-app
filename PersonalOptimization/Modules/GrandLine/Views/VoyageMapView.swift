import SwiftUI

/// The route from East Blue to the last island, scrolled to where the ship is.
/// Islands are reached by days at sea (days with anything logged).
struct VoyageMapView: View {
    let progress: GrandLineProgress

    private let spacing: CGFloat = 92

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        route
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(Array(GrandLineProgress.islands.enumerated()), id: \.element.id) { index, island in
                                islandStop(island, index: index)
                                    .frame(width: spacing)
                                    .id(index)
                            }
                        }
                    }
                    .padding(.vertical, Theme.Space.s)
                }
                .onAppear { reader.scrollTo(progress.islandIndex, anchor: .center) }
                // History loads after the first draw, so follow the ship when it moves.
                .onChange(of: progress.islandIndex) { _, index in
                    reader.scrollTo(index, anchor: .center)
                }
            }
            .frame(height: 150)
            Text(caption)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("grandLine.voyage.caption")
        }
    }

    /// Dashed sea route, solid up to the ship.
    private var route: some View {
        let count = GrandLineProgress.islands.count
        let width = spacing * CGFloat(count)
        let reached = spacing * (CGFloat(progress.islandIndex) + 0.5 + CGFloat(progress.legProgress))
        return ZStack(alignment: .leading) {
            Rectangle()
                .fill(.clear)
                .frame(width: width, height: 2)
                .overlay(
                    Line()
                        .stroke(Theme.textTertiary, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                )
            Rectangle()
                .fill(Theme.kin)
                .frame(width: min(width, reached), height: 3)
        }
        .padding(.top, 38)
    }

    private func islandStop(_ island: VoyageIsland, index: Int) -> some View {
        let reached = index <= progress.islandIndex
        let isCurrent = index == progress.islandIndex
        return VStack(spacing: 6) {
            ZStack {
                if isCurrent {
                    SpriteAnimationView(slot: .shipSail)
                        .frame(width: 44, height: 44)
                        .offset(y: -6)
                } else {
                    Image(systemName: reached ? "flag.fill" : "circle.dotted")
                        .font(.title3)
                        .foregroundStyle(reached ? Theme.kin : Theme.textTertiary)
                }
            }
            .frame(height: 50)
            Text(island.name)
                .font(.caption2.weight(isCurrent ? .bold : .regular))
                .foregroundStyle(reached ? Theme.textPrimary : Theme.textTertiary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Text(island.sea)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
            Text("Day \(island.daysNeeded)")
                .font(.system(size: 9))
                .foregroundStyle(Theme.textTertiary)
                .monospacedDigit()
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        let days = progress.inputs.daysAtSea
        let atSea = days == 1 ? String(localized: "1 day at sea") : String(localized: "\(days) days at sea")
        guard let next = progress.nextIsland else {
            return String(localized: "\(atSea). You reached \(progress.currentIsland.name).")
        }
        let left = next.daysNeeded - days
        let more = left == 1 ? String(localized: "1 more day") : String(localized: "\(left) more days")
        return String(localized: "\(atSea), docked at \(progress.currentIsland.name). \(more) to \(next.name).")
    }
}

/// A horizontal line across the middle of its frame.
private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
