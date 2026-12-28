import SwiftUI

/// The Grand Line skin's screen ground: sky over a rolling sea, drawn in code.
/// The waves drift slowly; Reduce Motion and UI tests hold them still.
struct SeaBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mascotReducedMotion) private var appReduceMotion
    @Environment(\.artworkPaused) private var artworkPaused
    @Environment(\.scenePhase) private var scenePhase
    var animates: Bool = GrandLineAssets.shared.animates

    var body: some View {
        ZStack {
            LinearGradient(colors: [SeaPalette.skyTop, SeaPalette.skyHorizon],
                           startPoint: .top, endPoint: .bottom)
            if animates && !reduceMotion && !appReduceMotion && scenePhase == .active {
                TimelineView(.animation(minimumInterval: 1.0 / 15, paused: artworkPaused)) { context in
                    waves(phase: context.date.timeIntervalSinceReferenceDate)
                }
            } else {
                waves(phase: 0)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Three bands of pixel-stepped waves across the lower part of the screen.
    private func waves(phase: TimeInterval) -> some View {
        Canvas { context, size in
            let bands: [(top: CGFloat, color: Color, speed: Double, height: CGFloat)] = [
                (0.62, SeaPalette.seaFar, 0.35, 6),
                (0.72, SeaPalette.seaNear.opacity(0.85), 0.55, 9),
                (0.84, SeaPalette.seaNear, 0.8, 12)
            ]
            let step: CGFloat = 6 // pixel-art stepping
            for band in bands {
                var path = Path()
                let baseY = size.height * band.top
                path.move(to: CGPoint(x: 0, y: size.height))
                var x: CGFloat = 0
                while x <= size.width + step {
                    let wave = sin(Double(x) / 38 + phase * band.speed) * Double(band.height)
                    let y = baseY + (CGFloat(wave) / step).rounded() * step
                    path.addLine(to: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x + step, y: y))
                    x += step
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(band.color))
                // Foam caps: short dashes on the crests.
                var foamX: CGFloat = 0
                while foamX <= size.width {
                    let wave = sin(Double(foamX) / 38 + phase * band.speed)
                    if wave < -0.7 {
                        let y = baseY + (CGFloat(wave) * band.height / step).rounded() * step
                        context.fill(Path(CGRect(x: foamX, y: y - 2, width: step * 2, height: 2)),
                                     with: .color(SeaPalette.foam))
                    }
                    foamX += step * 4
                }
            }
        }
    }
}

#Preview {
    SeaBackground(animates: true)
}


/// Pin the deck to the bottom of its frame, including when a banner needs
/// cropping on a narrow screen. The original single-banner packs still work.
struct PortBackdrop: View {
    let scenery: GrandLineMedia
    var assets: GrandLineAssets = .shared

    var body: some View {
        GeometryReader { proxy in
            if let picture = assets.image(scenery) ?? assets.image(.banner) {
                Image(uiImage: picture)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottom)
                    .clipped()
            } else {
                LinearGradient(colors: [Theme.hex(0x408DBB), Theme.hex(0xFFE6AE), Theme.hex(0x217997)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// A contact shadow keeps the sprite's feet on the deck.
struct DeckSprite: View {
    let slot: SpriteSlot
    let size: CGFloat

    var body: some View {
        SpriteAnimationView(slot: slot)
            .frame(width: size, height: size)
            .background(alignment: .bottom) {
                Ellipse().fill(SeaPalette.navy.opacity(0.36))
                    .frame(width: size * 0.65, height: size * 0.075)
            }
            .accessibilityHidden(true)
    }
}
