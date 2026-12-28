import SwiftUI

/// Colors of the Grand Line skin. Dark Mode is the night sea, Light Mode is
/// sun-bleached parchment. `Theme` hands these out while the skin is on.
enum SeaPalette {
    static let inkVoid = Theme.dyn(light: Theme.hex(0xF4E9D2), dark: Theme.hex(0x06121F))
    static let inkBase = Theme.dyn(light: Theme.hex(0xEFE1C3), dark: Theme.hex(0x0B1C2E))
    static let inkRaised = Theme.dyn(light: Theme.hex(0xFBF3E1), dark: Theme.hex(0x13293F))
    static let inkSunken = Theme.dyn(light: Theme.hex(0xE6D3AE), dark: Theme.hex(0x1D3650))
    static let hairline = Theme.dyn(light: Theme.hex(0x6B4A22).opacity(0.18), dark: Theme.hex(0xF2C14E).opacity(0.14))

    static let textPrimary = Theme.dyn(light: Theme.hex(0x2B1A0C), dark: Theme.hex(0xF3EAD7))
    static let textSecondary = Theme.dyn(light: Theme.hex(0x6B5133), dark: Theme.hex(0xA9BCD0))
    static let textTertiary = Theme.dyn(light: Theme.hex(0x796346), dark: Theme.hex(0x92A9BF))

    // Text and symbols on parchment need darker pigments than those on navy.
    static let captainRed = Theme.dyn(light: Theme.hex(0xB52D20), dark: Theme.hex(0xFF8071))
    static let captainRedDeep = Theme.hex(0x9C1F17)
    static let treasureGold = Theme.dyn(light: Theme.hex(0x83510B), dark: Theme.hex(0xFFCB58))
    static let treasureGoldDeep = Theme.hex(0xA8741A)
    static let treasureGoldLight = Theme.hex(0xFFE08A)
    static let openWater = Theme.dyn(light: Theme.hex(0x096294), dark: Theme.hex(0x6ACBFF))
    static let jungle = Theme.dyn(light: Theme.hex(0x176844), dark: Theme.hex(0x6AE0AC))
    static let devilFruit = Theme.dyn(light: Theme.hex(0x71409A), dark: Theme.hex(0xC4A3FF))

    /// Fixed dark ground behind type on top of imported art, in either appearance.
    static let navy = Theme.hex(0x0C2239)
    static let brass = Theme.hex(0xF7C461)

    /// Sky and sea for `SeaBackground`.
    static let skyTop = Theme.dyn(light: Theme.hex(0xC0E6F0), dark: Theme.hex(0x081526))
    static let skyHorizon = Theme.dyn(light: Theme.hex(0xFDE7B5), dark: Theme.hex(0x1B3354))
    static let seaNear = Theme.dyn(light: Theme.hex(0x86C9D4), dark: Theme.hex(0x0A2A47))
    static let seaFar = Theme.dyn(light: Theme.hex(0xA8DFDF), dark: Theme.hex(0x123B5E))
    static let foam = Theme.dyn(light: Color.white.opacity(0.55), dark: Color.white.opacity(0.16))

    /// Wanted poster paper and ink.
    static let parchment = Theme.hex(0xF1DDB0)
    static let parchmentEdge = Theme.hex(0xC9A86A)
    static let posterInk = Theme.hex(0x3A2412)
}
