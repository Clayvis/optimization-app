import SwiftUI

/// Full bleed paper with a misty mountain horizon. Use the low-contrast
/// landscape only at the edges so text on the ground stays legible.
struct DojoBackground: View {
    var body: some View {
        if GrandLineSkin.isActive {
            // One Piece skin: sky and rolling sea in place of the ink ground.
            SeaBackground()
        } else {
            ZStack {
                Theme.groundGradient
                VStack(spacing: 0) {
                    DojoLandscape(region: .maple)
                        .frame(height: 210)
                        .mask(LinearGradient(colors: [.black, .black.opacity(0.55), .clear],
                                             startPoint: .top, endPoint: .bottom))
                    Spacer(minLength: 0)
                    DojoLandscape(region: .valley)
                        .frame(height: 185)
                        .mask(LinearGradient(colors: [.clear, .black],
                                             startPoint: .top, endPoint: .bottom))
                }
                .opacity(0.32)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}

extension EnvironmentValues {
    @Entry var artworkPaused = false
}

/// Observe phase transitions, never the per-frame scroll offset. Only
/// decorative artwork subscribes. Timers, charts and controls stay live.
private struct ScrollArtworkModifier: ViewModifier {
    @State private var scrolling = false
    @State private var paused = false

    func body(content: Content) -> some View {
        content
            .environment(\.artworkPaused, paused)
            .onScrollPhaseChange { _, phase in
                guard scrolling != phase.isScrolling else { return }
                scrolling = phase.isScrolling
                if scrolling { paused = true }
            }
            .task(id: scrolling) {
                // A quick second swipe cancels the restart. Rebuilding all
                // sprite timelines between flicks costs more than a frame.
                guard paused && !scrolling else { return }
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                paused = false
            }
            .onDisappear {
                scrolling = false
                paused = false
            }
    }
}

extension View {
    func pauseArtworkWhileScrolling() -> some View {
        modifier(ScrollArtworkModifier())
    }

    func dojoBackground() -> some View {
        background(DojoBackground()).pauseArtworkWhileScrolling()
    }
}

/// The two panoramas share the same deck line, 84% from the top.
/// Anchor on the floor when the available aspect ratio is wider than 3:1.
struct DojoLandscape: View {
    @Environment(\.colorScheme) private var scheme

    enum Region {
        case terrace, maple, valley

        var rect: CGRect {
            switch self {
            case .terrace: CGRect(x: 0, y: 0, width: 1536, height: 510)
            case .maple:   CGRect(x: 776, y: 0, width: 760, height: 325)
            case .valley:  CGRect(x: 158, y: 202, width: 691, height: 214)
            }
        }
    }
    var region: Region = .terrace

    // Reuse six cropped images across screens and layout changes. The
    // crops share the original atlas storage.
    private static let scenes: [Region: [ColorScheme: CGImage]] = {
        guard let sheet = UIImage(named: "DojoLandscape")?.cgImage else { return [:] }
        var result: [Region: [ColorScheme: CGImage]] = [:]
        for region in [Region.terrace, .maple, .valley] {
            result[region, default: [:]][.light] = sheet.cropping(to: region.rect)
            result[region, default: [:]][.dark] = sheet.cropping(to: region.rect.offsetBy(dx: 0, dy: 514))
        }
        return result
    }()

    var body: some View {
        let rect = region.rect
        GeometryReader { proxy in
            if let scene = Self.scenes[region]?[scheme] {
                let size = proxy.size
                let scale = max(size.width / rect.width, size.height / rect.height)
                let anchor: CGFloat = region == .terrace ? 0.84 : 0.5
                Image(decorative: scene, scale: 1)
                    .resizable().interpolation(.none)
                    .frame(width: rect.width * scale, height: rect.height * scale)
                    .offset(y: (size.height - rect.height * scale) * anchor)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }
}

/// Left caption and right artwork on the same wooden terrace. The caption
/// can grow vertically. At accessibility sizes it has the full width.
struct DojoBanner<Caption: View, Art: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var caption: () -> Caption
    @ViewBuilder var art: () -> Art

    var body: some View {
        HStack(spacing: 8) {
            caption()
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 14)
                .padding(.leading, Theme.Space.l)
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize {
                art().padding(.trailing, 12)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 116)
        .background {
            let shade = Color(red: 0.04, green: 0.16, blue: 0.17)
            DojoLandscape()
                .overlay(LinearGradient(stops: [
                    .init(color: shade.opacity(0.98), location: 0),
                    .init(color: shade.opacity(0.80), location: 0.57),
                    .init(color: shade.opacity(typeSize.isAccessibilitySize ? 0.80 : 0), location: 0.77)
                ], startPoint: .leading, endPoint: .trailing))
        }
    }
}

/// Inventory items are on a four-by-four sheet with transparent gutters.
enum DojoItem: Int, CaseIterable {
    case book, weights, rice, map, vial, cup, gear, water
    case hourglass, tea, uniform, medal, heart, lotus, summit, lantern

    private static let frames: [CGImage?] = {
        let sheet = UIImage(named: "DojoItems")?.cgImage
        let cols = [0, 315, 621, 939, 1254]
        let rows = [0, 324, 634, 938, 1254]
        return allCases.map { item in
            let x = item.rawValue % 4
            let y = item.rawValue / 4
            return sheet?.cropping(to: CGRect(x: cols[x], y: rows[y],
                width: cols[x + 1] - cols[x], height: rows[y + 1] - rows[y]))
        }
    }()

    var frame: CGImage? { Self.frames[rawValue] }

    func icon(_ size: CGFloat) -> some View {
        Group {
            if let frame {
                Image(decorative: frame, scale: 1).resizable().interpolation(.none).scaledToFit()
            } else {
                Image(systemName: "star.fill")
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Card

/// A raised lacquer panel: rounded fill, hairline inlay edge, soft shadow, and
/// an optional crimson "blade" accent rule down the leading edge.
struct DojoCard<Content: View>: View {
    var accent: Color?
    var padding: CGFloat = Theme.Space.l
    @ViewBuilder var content: () -> Content

    init(accent: Color? = nil, padding: CGFloat = Theme.Space.l, @ViewBuilder content: @escaping () -> Content) {
        self.accent = accent
        self.padding = padding
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dojoCardSurface()
            .overlay(alignment: .leading) {
                if let accent {
                    accent.frame(width: 3)
                        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                        .padding(.vertical, padding * 0.6)
                        .padding(.leading, 2)
                }
            }
    }
}

// MARK: - Section header

/// A stamped-seal eyebrow: short kurenai rule, then uppercase tracked label.
struct SectionEyebrow: View {
    let title: String
    var tint: Color = Theme.kurenai

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(tint)
                .frame(width: 16, height: 3)
            Text(title.uppercased())
                .font(Theme.eyebrow)
                .tracking(1.6)
                .foregroundStyle(Theme.textSecondary)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Crest ring (progress)

/// Circular progress ring with a gradient stroke and an optional centered
/// label. The master-metric / goal visual. `progress` is 0...1.
struct CrestRing<Center: View>: View {
    var progress: Double
    var gradient: AngularGradient = AngularGradient(
        colors: [Theme.kurenaiDeep, Theme.kurenai, Theme.kin],
        center: .center
    )
    var lineWidth: CGFloat = 10
    @ViewBuilder var center: () -> Center

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.inkSunken, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.0001, min(1, progress)))
                .stroke(gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.5), value: progress)
            center()
        }
    }
}

extension CrestRing where Center == EmptyView {
    init(progress: Double, lineWidth: CGFloat = 10) {
        self.init(progress: progress, lineWidth: lineWidth) { EmptyView() }
    }
}

// MARK: - Chips & buttons

/// A small stat capsule (icon + value) on the sunken fill.
struct StatChip: View {
    var systemImage: String
    var text: String
    var tint: Color = Theme.textSecondary

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            Image(systemName: systemImage).font(.caption2)
            Text(text).font(.caption.weight(.semibold)).monospacedDigit()
        }
        .foregroundStyle(tint)
        .padding(.horizontal, Theme.Space.m)
        .padding(.vertical, 6)
        .background(Capsule().fill(Theme.inkSunken))
        .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
    }
}

// MARK: - Card surface modifier

extension View {
    /// The lacquer panel as a drop-in replacement for the ad-hoc
    /// `.background(Color(.secondarySystemBackground)) + .clipShape(...)`
    /// card pattern: rounded raised fill, hairline inlay, low relief.
    /// Content keeps its own padding; this only swaps the chrome.
    func dojoCardSurface(cornerRadius: CGFloat = Theme.Radius.card) -> some View {
        // An offset fill gives the edge depth without a blur pass for
        // every card, nested button and tile moving through the viewport.
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background {
            shape.fill(.black.opacity(GrandLineSkin.isActive ? 0.14 : 0.06)).offset(y: 2)
            shape.fill(Theme.inkRaised)
        }
        .overlay(shape.stroke(Theme.hairline, lineWidth: 1))
    }
}

/// Primary CTA.
struct BladeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Space.m)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                    .fill(Theme.bladeGradient)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Subtle press feedback for card-shaped tappables (tiles, module cards).
/// Scale is skipped under Reduce Motion; the dim alone carries the state.
struct DojoPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

#Preview {
    ScrollView {
        VStack(spacing: Theme.Space.l) {
            SectionEyebrow(title: "Today's Protocol")
            DojoCard(accent: Theme.kurenai) {
                HStack(spacing: Theme.Space.l) {
                    CrestRing(progress: 0.75) {
                        VStack(spacing: 0) {
                            Text("3").font(Theme.numeral(28))
                            Text("/4").font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .frame(width: 84, height: 84)
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        Text("Discipline").font(Theme.numeral(22)).foregroundStyle(Theme.textPrimary)
                        HStack {
                            StatChip(systemImage: "flame.fill", text: "12d", tint: Theme.kin)
                            StatChip(systemImage: "drop.fill", text: "48oz", tint: Theme.ai)
                        }
                    }
                }
            }
            Button("End Fast") {}.buttonStyle(BladeButtonStyle())
        }
        .padding()
    }
    .dojoBackground()
    .preferredColorScheme(.dark)
}
