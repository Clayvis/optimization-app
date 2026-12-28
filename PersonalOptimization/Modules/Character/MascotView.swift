import SwiftUI

private struct MascotReducedMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var mascotReducedMotion: Bool {
        get { self[MascotReducedMotionKey.self] }
        set { self[MascotReducedMotionKey.self] = newValue }
    }
}

/// Single mascot rendering entry point for app surfaces.
///
/// Resolution order:
/// 1. `<Variant>_<State>` PNG from `MascotAssets.xcassets` when the user has
///    installed generated art (the M6.5 Gemini workflow).
/// 2. `MascotIllustration`, the built-in vector ninja, otherwise.
///
/// Callers size it with `.frame` and attach their own accessibility labels
/// (the mascot's meaning is contextual: state + trigger reason).
struct MascotView: View {
    let state: CharacterState
    var variant: String = "ninja_male"

    var body: some View {
        let assetName = state.assetName(for: variant)
        if GrandLineSkin.isActive {
            // One Piece skin: the captain sprite for this state (the owner's
            // PNG frames, or a placeholder until they're added).
            SpriteAnimationView(slot: GrandLineCaptain.slot(for: state))
        } else if assetName == KohakuPose.asset {
            KohakuSprite(pose: KohakuPose(rawValue: state.rawValue) ?? .neutral)
        } else if Self.assetExists(named: assetName) {
            Image(assetName)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
        } else {
            MascotIllustration(stateName: state.artworkState.rawValue, palette: .forVariant(variant))
        }
    }

    /// Bundle probe for the PNG override. `UIImage(named:)` caches lookups,
    /// so repeated checks are cheap.
    static func assetExists(named name: String, bundle: Bundle = .main) -> Bool {
        #if canImport(UIKit)
        return UIImage(named: name, in: bundle, with: nil) != nil
        #else
        return false
        #endif
    }
}

/// Native motion around the existing art. Animators exist only while visible
/// and active; Reduce Motion removes them, including tap and win reactions.
/// No unstructured sleeping tasks can outlive a screen or overlap rapid taps.
struct AnimatedMascotView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.mascotReducedMotion) private var appReduceMotion
    @Environment(\.artworkPaused) private var artworkPaused
    @Environment(\.scenePhase) private var scenePhase
    @State private var isVisible = false
    @State private var greeting = false
    @State private var sequenceStart = Date()
    @AppStorage("mascot.articulated") private var articulated = true

    let state: CharacterState
    var variant: String = "ninja_male"
    var size: CGFloat = 160
    var interactionCount = 0

    private struct Reaction: Equatable {
        let state: CharacterState
        let interactionCount: Int
    }

    private struct Pose {
        var lift: Double = 0
    }

    var body: some View {
        ZStack {
            if GrandLineSkin.isActive {
                // One Piece skin: the captain's frames carry their own motion.
                SpriteAnimationView(slot: greeting ? .captainWave : GrandLineCaptain.slot(for: state))
                    .frame(width: size, height: size)
                    .task(id: interactionCount) {
                        greeting = false
                        let assets = GrandLineAssets.shared
                        guard interactionCount > 0, !reduceMotion, !appReduceMotion,
                              scenePhase == .active, assets.animates else { return }
                        let count = assets.frames(for: .captainWave).count
                        guard count > 0 else { return }
                        greeting = true
                        defer { greeting = false }
                        do {
                            try await Task.sleep(for: .seconds(min(2, Double(count) / SpriteSlot.captainWave.fps)))
                        } catch { return }
                    }
            } else if variant == "kohaku" {
                DojoFox(state: state, interactionCount: interactionCount,
                        moving: isVisible && scenePhase == .active && !reduceMotion && !appReduceMotion && !artworkPaused)
                    .frame(width: size, height: size)
            } else if isVisible && scenePhase == .active && !reduceMotion && !appReduceMotion {
                if articulated {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: artworkPaused)) { tick in
                        MascotIllustration(stateName: state.rawValue, palette: .forVariant(variant),
                            motion: .sample(state: state.rawValue,
                                            elapsed: max(0, tick.date.timeIntervalSince(sequenceStart))))
                            .frame(width: size, height: size)
                    }
                } else if artworkPaused {
                    art
                } else {
                    art
                        .phaseAnimator([false, true]) { content, raised in
                            content
                                .scaleEffect(raised ? 1.015 : 1)
                                .offset(y: raised ? -size * idleLift : 0)
                                .rotationEffect(.degrees(raised ? idleTilt : -idleTilt))
                        } animation: { _ in
                            .easeInOut(duration: idleDuration)
                        }
                        .keyframeAnimator(initialValue: Pose(),
                                          trigger: Reaction(state: state, interactionCount: interactionCount)) { content, pose in
                            content
                                .scaleEffect(1 + pose.lift * 0.05)
                                .offset(y: -size * pose.lift * 0.045)
                                .rotationEffect(.degrees(state == .comeback ? pose.lift * 5 : 0))
                        } keyframes: { _ in
                            KeyframeTrack(\.lift) {
                                CubicKeyframe(-0.2, duration: 0.1)
                                SpringKeyframe(1, duration: 0.24, spring: .bouncy)
                                CubicKeyframe(0, duration: 0.3)
                            }
                        }
                }
            } else {
                art
            }
            if let symbol = state.reactionSymbol, GrandLineSkin.isActive || variant != "kohaku" {
                Image(systemName: symbol)
                    .font(.system(size: max(12, min(22, size * 0.16)), weight: .semibold))
                    .foregroundStyle(state == .celebrating ? Theme.kin : Theme.matcha)
                    .padding(size * 0.045)
                    .background(.regularMaterial, in: Circle())
                    .offset(x: size * 0.32, y: size * 0.3)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .onAppear { isVisible = true; sequenceStart = Date() }
        .onDisappear { isVisible = false }
        .onChange(of: state) { _, _ in sequenceStart = Date() }
        .onChange(of: interactionCount) { _, _ in sequenceStart = Date() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { sequenceStart = Date() }
        }
    }

    private var art: some View {
        Group {
            if articulated {
                MascotIllustration(stateName: state.rawValue, palette: .forVariant(variant))
            } else {
                MascotView(state: state, variant: variant)
            }
        }
        .frame(width: size, height: size)
        // The pose changes immediately. Only the outer transforms animate;
        // otherwise an idle phase blends two PNGs for several seconds.
        .transaction { $0.animation = nil }
    }

    private var idleDuration: Double {
        switch state {
        case .training: return 0.85
        case .recovering, .tired, .fasting: return 4
        default: return 2.8
        }
    }

    private var idleLift: Double {
        switch state {
        case .training: return 0.025
        case .recovering, .tired: return 0
        default: return 0.012
        }
    }

    private var idleTilt: Double {
        switch state {
        case .training: return 1.5
        case .comeback: return 2
        case .celebrating, .achievement, .proud: return 0.8
        default: return 0
        }
    }
}

#Preview {
    VStack(spacing: 20) {
        MascotView(state: .proud)
            .frame(width: 160, height: 160)
        MascotView(state: .fasting, variant: "ninja_female")
            .frame(width: 160, height: 160)
    }
    .padding()
}

/// Frame swaps only. Idle takes two updates per blink. Leaving the screen,
/// changing state or turning on Reduce Motion cancels the current sequence.
private struct DojoFox: View {
    let state: CharacterState
    let interactionCount: Int
    let moving: Bool
    @State private var frame: KohakuPose?
    @State private var greeted = 0

    private struct Playback: Equatable {
        let state: CharacterState
        let taps: Int
        let moving: Bool
    }

    var body: some View {
        let idle = KohakuPose(rawValue: state.rawValue) ?? .neutral
        KohakuSprite(pose: moving ? frame ?? idle : idle)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background(alignment: .bottom) {
                Ellipse().fill(.black.opacity(0.24)).frame(height: 8)
                    .padding(.horizontal, 12)
            }
            .task(id: Playback(state: state, taps: interactionCount, moving: moving)) {
                frame = nil
                let wave = greeted != interactionCount
                greeted = interactionCount
                guard moving, !ProcessInfo.processInfo.arguments.contains("--ui-testing") else { return }
                do {
                    if wave {
                        for pose in [KohakuPose.hello, .wave, .hello, .wave, .blink] {
                            frame = pose
                            try await Task.sleep(for: .milliseconds(190))
                        }
                        frame = nil
                    }
                    while state == .neutral && !Task.isCancelled {
                        try await Task.sleep(for: .seconds(4))
                        frame = .blink
                        try await Task.sleep(for: .milliseconds(160))
                        frame = nil
                    }
                } catch { return }
            }
    }
}
