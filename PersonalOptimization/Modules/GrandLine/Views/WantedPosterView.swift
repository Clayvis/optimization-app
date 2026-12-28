import SwiftUI

/// A printed broadside. Personal photos take precedence over the port portrait.
struct WantedPosterView: View {
    let name: String
    let bounty: Int
    let rank: String
    var scenery: GrandLineMedia = .harbor
    var captain: SpriteSlot = .captainIdle
    var assets: GrandLineAssets = .shared

    private let ink = SeaPalette.posterInk

    var body: some View {
        VStack(spacing: 6) {
            Text("WANTED")
                .font(.system(size: 49, weight: .black, design: .serif))
                .tracking(3)
                .lineLimit(1).minimumScaleFactor(0.5)
            portrait
                .frame(maxWidth: .infinity)
                .frame(height: 164)
                .clipped()
                .overlay(Rectangle().strokeBorder(ink, lineWidth: 2))
                .overlay(Rectangle().inset(by: 4).stroke(SeaPalette.parchment.opacity(0.7)))
            HStack(spacing: 8) {
                rule
                Text("DEAD OR ALIVE")
                    .font(.system(size: 16, weight: .black, design: .serif))
                    .tracking(2)
                    .layoutPriority(1)
                rule
            }
            Text(name.uppercased())
                .font(.system(size: 28, weight: .black, design: .serif))
                .lineLimit(2).minimumScaleFactor(0.65)
                .multilineTextAlignment(.center)
            Text(GrandLineProgress.formatBounty(bounty))
                .font(.system(size: 29, weight: .heavy, design: .serif))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                .accessibilityIdentifier("grandLine.bounty")
            HStack {
                Image(systemName: "star.fill")
                Text(rank.uppercased())
                    .font(.system(size: 12, weight: .bold, design: .serif))
                    .tracking(1.6)
                Image(systemName: "star.fill")
            }
            .font(.caption2)
            .foregroundStyle(Theme.hex(0x7F2E1E))
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 19)
        .padding(.top, 9)
        .padding(.bottom, 18)
        .background { parchment }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wanted: \(name). Bounty \(GrandLineProgress.formatBounty(bounty)). \(rank).")
    }

    private var rule: some View {
        HStack(spacing: 5) {
            Rectangle().frame(height: 1.5)
            Rectangle().frame(width: 5, height: 5).rotationEffect(.degrees(45))
            Rectangle().frame(height: 1.5)
        }
    }

    private var parchment: some View {
        ZStack {
            RadialGradient(colors: [Theme.hex(0xFFF1C9), SeaPalette.parchment, SeaPalette.parchmentEdge],
                           center: .center, startRadius: 45, endRadius: 270)
            // Fixed flecks keep the paper still as the portrait changes frames.
            Canvas { context, size in
                for i in 0..<540 {
                    let x = CGFloat(i * 137 % 541) / 541 * size.width
                    let y = CGFloat((i * i + 71 * i) % 547) / 547 * size.height
                    let fleck = CGRect(x: x, y: y, width: i.isMultiple(of: 7) ? 3 : 1, height: 1)
                    context.fill(Path(fleck), with: .color(ink.opacity(0.12)))
                }
            }
            Rectangle().inset(by: 6).stroke(ink.opacity(0.7), lineWidth: 1.6)
            Rectangle().inset(by: 9).stroke(ink.opacity(0.55), lineWidth: 0.6)
        }
    }

    @ViewBuilder
    private var portrait: some View {
        if let image = assets.image(.posterPhoto) {
            GeometryReader { proxy in
                Image(uiImage: image)
                    .resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        } else {
            PortBackdrop(scenery: scenery, assets: assets)
                .saturation(0.50)
                .overlay(SeaPalette.parchment.opacity(0.25))
                .overlay(alignment: .bottom) {
                    SpriteAnimationView(slot: captain, assets: assets)
                        .frame(width: 156, height: 156)
                        .padding(.bottom, 8)
                        .shadow(color: SeaPalette.parchment, radius: 3)
                }
        }
    }
}

#Preview {
    WantedPosterView(name: "Clay", bounty: 186_500_000, rank: "Supernova")
        .frame(width: 320)
        .padding()
}
