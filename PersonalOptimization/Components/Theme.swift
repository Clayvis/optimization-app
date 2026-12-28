import SwiftUI
import UIKit

/// Mountain dojo. Warm paper and pine ink by day, deep green lacquer
/// at night. Jade marks actions, bronze highlights earned progress.
enum Theme {

    // MARK: - Palette (adaptive)

    // Each token is the dojo color unless the Grand Line skin is on, in which
    // case it is the matching color from `SeaPalette` (night sea / sun-bleached
    // parchment, captain red, treasure gold, open-water blue, jungle green).
    // Read at render time, so the whole app restyles when RootView rebuilds.

    /// Deepest ground, behind everything (lacquer black / warm paper).
    static var inkVoid: Color { skin(dyn(light: hex(0xF3F4E9), dark: hex(0x0D1C22)), SeaPalette.inkVoid) }
    /// Primary screen background.
    static var inkBase: Color { skin(dyn(light: hex(0xDFE9DE), dark: hex(0x0C171C)), SeaPalette.inkBase) }
    /// Raised card surface.
    static var inkRaised: Color { skin(dyn(light: hex(0xFFFDF6), dark: hex(0x182C32)), SeaPalette.inkRaised) }
    /// A second elevation for nested fills (progress tracks, chips).
    static var inkSunken: Color { skin(dyn(light: hex(0xE2E8DC), dark: hex(0x294249)), SeaPalette.inkSunken) }

    /// Hairline stroke (a fine inlay edge on cards and dividers).
    static var hairline: Color {
        skin(dyn(light: Color.black.opacity(0.10), dark: Color.white.opacity(0.08)), SeaPalette.hairline)
    }

    /// Primary text (sumi ink / washi paper).
    static var textPrimary: Color { skin(dyn(light: hex(0x152F2A), dark: hex(0xFFF9EA)), SeaPalette.textPrimary) }
    /// Secondary text (faded ink / mist).
    static var textSecondary: Color {
        skin(dyn(light: hex(0x475E55), dark: hex(0xB3C9C5)), SeaPalette.textSecondary)
    }
    /// Tertiary / disabled.
    static var textTertiary: Color { skin(dyn(light: hex(0x66766D), dark: hex(0x8DA6A4)), SeaPalette.textTertiary) }

    // MARK: - Pigments (brand accents, adaptive)

    /// Primary accent and action tint. Keep the historical token for callers.
    static var kurenai: Color { skin(dyn(light: hex(0x096757), dark: hex(0x56D3AF)), SeaPalette.captainRed) }
    /// White labels on solid controls need a deeper jade than links at night.
    static var actionFill: Color { skin(hex(0x096757), SeaPalette.captainRed) }
    static var movement: Color { skin(dyn(light: hex(0xBC4D27), dark: hex(0xFF9864)), SeaPalette.captainRed) }
    static var kurenaiDeep: Color { skin(hex(0x05433D), SeaPalette.captainRedDeep) }
    /// Kin — gold leaf. Reserved for streaks, achievement, "earned" moments.
    static var kin: Color { skin(dyn(light: hex(0x94520C), dark: hex(0xFFC465)), SeaPalette.treasureGold) }
    static var kinDeep: Color { skin(dyn(light: hex(0x754513), dark: hex(0xDA9438)), SeaPalette.treasureGoldDeep) }
    /// Ai — Japanese indigo. Water / hydration.
    static var ai: Color { skin(dyn(light: hex(0x1D648B), dark: hex(0x77C8F9)), SeaPalette.openWater) }
    /// Matcha — jade. Active / complete / go.
    static var matcha: Color { skin(dyn(light: hex(0x287249), dark: hex(0x93D9A1)), SeaPalette.jungle) }
    /// Murasaki — muted violet. Learning / focus.
    static var murasaki: Color { skin(dyn(light: hex(0x775094), dark: hex(0xC6AAED)), SeaPalette.devilFruit) }

    /// `standard` normally, `grandLine` while the Grand Line skin is on.
    static func skin(_ standard: Color, _ grandLine: Color) -> Color {
        GrandLineSkin.isActive ? grandLine : standard
    }

    // MARK: - Gradients

    /// Blade gradient (primary buttons, key rings).
    static var bladeGradient: LinearGradient {
        LinearGradient(colors: [skin(hex(0x107A64), kurenai), kurenaiDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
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
