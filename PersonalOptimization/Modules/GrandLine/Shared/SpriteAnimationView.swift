import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Plays one sprite slot as pixel art (nearest-neighbor scaling, so small
/// frames stay crisp at any size). Shows a dashed placeholder with the slot's
/// symbol until the owner adds a file. Reduce Motion, and UI tests, show the
/// first frame only.
struct SpriteAnimationView: View {
    let slot: SpriteSlot
    var assets: GrandLineAssets = .shared
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.artworkPaused) private var artworkPaused
    @Environment(\.mascotReducedMotion) private var appReduceMotion
    #else
    private var artworkPaused: Bool { false }
    private var appReduceMotion: Bool { false }
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        #if canImport(UIKit)
        let frames = assets.frames(for: slot)
        if frames.isEmpty {
            SpritePlaceholder(symbol: slot.placeholderSymbol)
        } else if frames.count == 1 || reduceMotion || appReduceMotion || scenePhase != .active || !assets.animates {
            pixelImage(frames[0])
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / max(1, slot.fps), paused: artworkPaused)) { context in
                let tick = Int(context.date.timeIntervalSinceReferenceDate * slot.fps)
                pixelImage(frames[tick % frames.count])
            }
        }
        #else
        SpritePlaceholder(symbol: slot.placeholderSymbol)
        #endif
    }

    #if canImport(UIKit)
    private func pixelImage(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(.none)
            .aspectRatio(contentMode: .fit)
    }
    #endif
}

/// Stand-in for a sprite slot with no file: a dashed frame and a symbol.
struct SpritePlaceholder: View {
    let symbol: String

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.16, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: max(1, side * 0.03), dash: [side * 0.08, side * 0.06]))
                    .foregroundStyle(.secondary)
                Image(systemName: symbol)
                    .font(.system(size: side * 0.42, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
