import SwiftUI
import UIKit

/// Ninja / samurai modern design system.
///
/// Aesthetic: sumi-e ink grounds, `kurenai` crimson as the blade accent, `kin`
/// gold reserved for earned moments (streaks, achievement), `ai` indigo for
/// water, `matcha` jade for "done / active". Adaptive by design: a lacquer-dark
/// palette in Dark Mode, warm washi-paper in Light Mode, so the app keeps a
/// cohesive identity without fighting the system appearance.
///
/// Tokens live here. Reusable surfaces (cards, rings, headers) live in
/// `DojoComponents.swift`. No image assets: every motif is drawn in SwiftUI, in
/// keeping with the zero-dependency / minimal-asset constraint.
enum Theme {

    // MARK: - Palette (adaptive)

    // Each token is the dojo color unless the Grand Line skin is on, in which
    // case it is the matching color from `SeaPalette` (night sea / sun-bleached
    // parchment, captain red, treasure gold, open-water blue, jungle green).
    // Read at render time, so the whole app restyles when RootView rebuilds.

    /// Deepest ground, behind everything (lacquer black / warm paper).
    static var inkVoid: Color { skin(dyn(light: hex(0xF3EFE7), dark: hex(0x0A0B0D)), SeaPalette.inkVoid) }
    /// Primary screen background.
    static var inkBase: Color { skin(dyn(light: hex(0xEDE7DB), dark: hex(0x111317)), SeaPalette.inkBase) }
    /// Raised card surface.
    static var inkRaised: Color { skin(dyn(light: hex(0xFBF8F1), dark: hex(0x1A1D23)), SeaPalette.inkRaised) }
    /// A second elevation for nested fills (progress tracks, chips).
    static var inkSunken: Color { skin(dyn(light: hex(0xE4DCCB), dark: hex(0x24282F)), SeaPalette.inkSunken) }

    /// Hairline stroke (a fine inlay edge on cards and dividers).
    static var hairline: Color {
        skin(dyn(light: Color.black.opacity(0.10), dark: Color.white.opacity(0.08)), SeaPalette.hairline)
    }

    /// Primary text (sumi ink / washi paper).
    static var textPrimary: Color { skin(dyn(light: hex(0x16130E), dark: hex(0xECEAE3)), SeaPalette.textPrimary) }
    /// Secondary text (faded ink / mist).
    static var textSecondary: Color {
        skin(dyn(light: hex(0x5A554C), dark: hex(0x9AA0AB)), SeaPalette.textSecondary)
    }
    /// Tertiary / disabled.
    static var textTertiary: Color { skin(dyn(light: hex(0x8A857A), dark: hex(0x646B76)), SeaPalette.textTertiary) }

    // MARK: - Pigments (brand accents, stable across appearance)

    /// Kurenai — deep crimson. The blade. Primary accent + brand tint.
    static var kurenai: Color { skin(hex(0xE6394A), SeaPalette.captainRed) }
    static var kurenaiDeep: Color { skin(hex(0x9E1B28), SeaPalette.captainRedDeep) }
    /// Kin — gold leaf. Reserved for streaks, achievement, "earned" moments.
    static var kin: Color { skin(hex(0xD7A23B), SeaPalette.treasureGold) }
    static var kinDeep: Color { skin(hex(0x9A6E1E), SeaPalette.treasureGoldDeep) }
    /// Ai — Japanese indigo. Water / hydration.
    static var ai: Color { skin(hex(0x3E78C9), SeaPalette.openWater) }
    /// Matcha — jade. Active / complete / go.
    static var matcha: Color { skin(hex(0x4Fae7c), SeaPalette.jungle) }
    /// Murasaki — muted violet. Learning / focus.
    static var murasaki: Color { skin(hex(0x8A6FC4), SeaPalette.devilFruit) }

    /// `standard` normally, `grandLine` while the Grand Line skin is on.
    static func skin(_ standard: Color, _ grandLine: Color) -> Color {
        GrandLineSkin.isActive ? grandLine : standard
    }

    // MARK: - Gradients

    /// Crimson blade gradient (primary buttons, key rings).
    static var bladeGradient: LinearGradient {
        LinearGradient(colors: [kurenai, kurenaiDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    /// Gold leaf gradient (streak flame, achievement crest).
    static var goldGradient: LinearGradient {
        LinearGradient(colors: [skin(hex(0xF0C969), SeaPalette.treasureGoldLight), kin, kinDeep],
                       startPoint: .top, endPoint: .bottom)
    }
    /// Deep ground gradient painted behind screens.
    static var groundGradient: LinearGradient {
        LinearGradient(colors: [inkVoid, inkBase], startPoint: .top, endPoint: .bottom)
    }

    // MARK: - Metrics

    enum Radius {
        static let chip: CGFloat = 10
        static let card: CGFloat = 18
        static let sheet: CGFloat = 26
    }

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    // MARK: - Typography

    /// Large tracked numerals (the master metric, timers). SF Rounded.
    static func numeral(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }

    /// Section eyebrow: small, uppercase, wide tracking (a stamped-seal feel).
    static let eyebrow = Font.system(size: 12, weight: .semibold, design: .rounded)

    // MARK: - Global chrome

    /// One-shot UIKit appearance pass for chrome SwiftUI cannot style
    /// directly: heavy rounded navigation titles (modern, matches the
    /// numeral face) on a clear bar so the dojo ground shows through.
    /// Call once at app launch.
    @MainActor
    static func installAppearance() {
        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        let large = UIFont.systemFont(ofSize: 34, weight: .heavy)
        let title = UIFont.systemFont(ofSize: 17, weight: .semibold)
        if let largeRounded = large.fontDescriptor.withDesign(.rounded) {
            nav.largeTitleTextAttributes = [.font: UIFont(descriptor: largeRounded, size: 34)]
        }
        if let titleRounded = title.fontDescriptor.withDesign(.rounded) {
            nav.titleTextAttributes = [.font: UIFont(descriptor: titleRounded, size: 17)]
        }
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
    }

    // MARK: - Helpers

    /// Build an adaptive `Color` from a light and dark variant.
    static func dyn(light: Color, dark: Color) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }

    /// 0xRRGGBB literal to `Color`.
    static func hex(_ rgb: UInt32) -> Color {
        Color(
            red: Double((rgb >> 16) & 0xFF) / 255.0,
            green: Double((rgb >> 8) & 0xFF) / 255.0,
            blue: Double(rgb & 0xFF) / 255.0
        )
    }
}
