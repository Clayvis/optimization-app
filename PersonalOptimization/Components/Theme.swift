import SwiftUI
import UIKit

/// Mountain dojo. Warm paper and pine ink by day, deep green lacquer
/// at night. Jade marks actions, bronze highlights earned progress.
enum Theme {

    // Cache adaptive UIColor providers once. The system still resolves
    // their light and dark values when the device appearance changes.
    private enum DojoPalette {
        static let inkVoid = dyn(light: hex(0xF3F4E9), dark: hex(0x0D1C22))
        static let inkBase = dyn(light: hex(0xDFE9DE), dark: hex(0x0C171C))
        static let inkRaised = dyn(light: hex(0xFFFDF6), dark: hex(0x182C32))
        static let inkSunken = dyn(light: hex(0xE2E8DC), dark: hex(0x294249))
        static let hairline = dyn(light: Color.black.opacity(0.10), dark: Color.white.opacity(0.08))
        static let textPrimary = dyn(light: hex(0x152F2A), dark: hex(0xFFF9EA))
        static let textSecondary = dyn(light: hex(0x475E55), dark: hex(0xB3C9C5))
        static let textTertiary = dyn(light: hex(0x66766D), dark: hex(0x8DA6A4))
        static let kurenai = dyn(light: hex(0x096757), dark: hex(0x56D3AF))
        static let movement = dyn(light: hex(0xBC4D27), dark: hex(0xFF9864))
        static let kin = dyn(light: hex(0x94520C), dark: hex(0xFFC465))
        static let kinDeep = dyn(light: hex(0x754513), dark: hex(0xDA9438))
        static let ai = dyn(light: hex(0x1D648B), dark: hex(0x77C8F9))
        static let matcha = dyn(light: hex(0x287249), dark: hex(0x93D9A1))
        static let murasaki = dyn(light: hex(0x775094), dark: hex(0xC6AAED))
    }

    // MARK: - Palette (adaptive)

    // Each token is the dojo color unless the Grand Line skin is on, in which
    // case it is the matching color from `SeaPalette` (night sea / sun-bleached
    // parchment, captain red, treasure gold, open-water blue, jungle green).
    // Read at render time, so the whole app restyles when RootView rebuilds.

    /// Deepest ground, behind everything (lacquer black / warm paper).
    static var inkVoid: Color { skin(DojoPalette.inkVoid, SeaPalette.inkVoid) }
    /// Primary screen background.
    static var inkBase: Color { skin(DojoPalette.inkBase, SeaPalette.inkBase) }
    /// Raised card surface.
    static var inkRaised: Color { skin(DojoPalette.inkRaised, SeaPalette.inkRaised) }
    /// A second elevation for nested fills (progress tracks, chips).
    static var inkSunken: Color { skin(DojoPalette.inkSunken, SeaPalette.inkSunken) }

    /// Hairline stroke (a fine inlay edge on cards and dividers).
    static var hairline: Color { skin(DojoPalette.hairline, SeaPalette.hairline) }

    /// Primary text (sumi ink / washi paper).
    static var textPrimary: Color { skin(DojoPalette.textPrimary, SeaPalette.textPrimary) }
    /// Secondary text (faded ink / mist).
    static var textSecondary: Color { skin(DojoPalette.textSecondary, SeaPalette.textSecondary) }
    /// Tertiary / disabled.
    static var textTertiary: Color { skin(DojoPalette.textTertiary, SeaPalette.textTertiary) }

    // MARK: - Pigments (brand accents, adaptive)

    /// Primary accent and action tint. Keep the historical token for callers.
    static var kurenai: Color { skin(DojoPalette.kurenai, SeaPalette.captainRed) }
    /// White labels on solid controls need a deeper jade than links at night.
    static var actionFill: Color { skin(hex(0x096757), SeaPalette.captainRed) }
    static var movement: Color { skin(DojoPalette.movement, SeaPalette.captainRed) }
    static var kurenaiDeep: Color { skin(hex(0x05433D), SeaPalette.captainRedDeep) }
    /// Kin — gold leaf. Reserved for streaks, achievement, "earned" moments.
    static var kin: Color { skin(DojoPalette.kin, SeaPalette.treasureGold) }
    static var kinDeep: Color { skin(DojoPalette.kinDeep, SeaPalette.treasureGoldDeep) }
    /// Ai — Japanese indigo. Water / hydration.
    static var ai: Color { skin(DojoPalette.ai, SeaPalette.openWater) }
    /// Matcha — jade. Active / complete / go.
    static var matcha: Color { skin(DojoPalette.matcha, SeaPalette.jungle) }
    /// Murasaki — muted violet. Learning / focus.
    static var murasaki: Color { skin(DojoPalette.murasaki, SeaPalette.devilFruit) }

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
