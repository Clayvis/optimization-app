import SwiftUI

/// A wanted poster drawn in SwiftUI: the owner's photo (Media/poster_photo)
/// or the captain sprite, their name and the bounty from `GrandLineProgress`.
struct WantedPosterView: View {
    let name: String
    let bounty: Int
    let rank: String
    var compact: Bool = false
    var captain: SpriteSlot = .captainIdle
    var assets: GrandLineAssets = .shared

    var body: some View {
        VStack(spacing: compact ? 4 : 8) {
            Text("WANTED")
                .font(.system(size: compact ? 22 : 40, weight: .black, design: .serif))
                .tracking(compact ? 2 : 4)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            photo
                .frame(maxWidth: .infinity)
                .frame(height: compact ? 96 : 190)
                .background(SeaPalette.parchmentEdge.opacity(0.35))
                .clipShape(Rectangle())
                .overlay(Rectangle().stroke(SeaPalette.posterInk.opacity(0.7), lineWidth: 2))
            if !compact {
                Text("DEAD OR ALIVE")
                    .font(.system(size: 18, weight: .heavy, design: .serif))
                    .tracking(2)
            }
            Text(name.uppercased())
                .font(.system(size: compact ? 15 : 26, weight: .black, design: .serif))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(GrandLineProgress.formatBounty(bounty))
                .font(.system(size: compact ? 17 : 28, weight: .heavy, design: .serif))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityIdentifier("grandLine.bounty")
            if !compact {
                Text(rank.uppercased())
                    .font(.system(size: 12, weight: .bold, design: .serif))
                    .tracking(1.5)
                    .opacity(0.75)
            }
        }
        .foregroundStyle(SeaPalette.posterInk)
        .padding(compact ? 10 : 18)
        .background(
            ZStack {
                SeaPalette.parchment
                // Burnt edge and a little grain so it reads as paper.
                RadialGradient(colors: [.clear, SeaPalette.parchmentEdge.opacity(0.55)],
                               center: .center, startRadius: compact ? 40 : 90, endRadius: compact ? 140 : 300)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wanted: \(name). Bounty \(GrandLineProgress.formatBounty(bounty)). \(rank).")
    }

    @ViewBuilder
    private var photo: some View {
        if let image = assets.image(.posterPhoto) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            SpriteAnimationView(slot: captain, assets: assets)
                .padding(compact ? 8 : 18)
        }
    }
}

#Preview {
    WantedPosterView(name: "Clay", bounty: 186_500_000, rank: "Supernova")
        .frame(width: 280)
        .padding()
}
