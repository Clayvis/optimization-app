import Foundation

/// One animation the owner fills with PNG frames in the sprite folder.
///
/// Files are named `<subject>_<animation>_<frame>.png` with a two-digit frame
/// number from 01, for example `captain_idle_01.png`, `captain_idle_02.png`.
/// The app plays every frame it finds in order and stops at the first gap,
/// so a slot can hold more or fewer frames than `expectedFrames`. A single
/// still image may also be named `<subject>_<animation>.png`.
/// The full list with sizes is in `PersonalOptimization/GrandLineAssets/README.md`.
struct SpriteSlot: Hashable, Sendable, Identifiable {
    let subject: String
    let animation: String
    /// How many frames the placeholder ships with (a suggestion, not a limit).
    let expectedFrames: Int
    /// Playback speed in frames per second.
    let fps: Double
    /// Shown while the slot has no file at all.
    let placeholderSymbol: String

    var id: String { baseName }
    var baseName: String { "\(subject)_\(animation)" }

    func fileName(frame: Int) -> String {
        "\(baseName)_\(frame < 10 ? "0" : "")\(frame).png"
    }

    /// The name of a slot's single still image.
    var stillFileName: String { "\(baseName).png" }

    /// Frame numbers run from 01 to this (two digits).
    static let maxFrames = 99

    /// The slot base name a sprite file belongs to (`captain_idle` for
    /// `captain_idle_03.png` and for `captain_idle.png`), or nil when the
    /// name fits no slot. Case is ignored.
    static func slotBaseName(forFileName fileName: String) -> String? {
        let lower = fileName.lowercased()
        guard lower.hasSuffix(".png") else { return nil }
        let stem = String(lower.dropLast(4))
        if slotBaseNames.contains(stem) { return stem }
        let parts = stem.split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count >= 3, let digits = parts.last, digits.count == 2,
              let number = Int(digits), (1...maxFrames).contains(number) else { return nil }
        let base = parts.dropLast().joined(separator: "_")
        return slotBaseNames.contains(base) ? base : nil
    }

    private static let slotBaseNames = Set(all.map(\.baseName))
}

extension SpriteSlot {
    // MARK: Captain (the companion; replaces the ninja while the skin is on)

    static let captainIdle = SpriteSlot(subject: "captain", animation: "idle", expectedFrames: 4, fps: 6,
                                        placeholderSymbol: "person.fill")
    static let captainTraining = SpriteSlot(subject: "captain", animation: "training", expectedFrames: 6, fps: 10,
                                            placeholderSymbol: "figure.martial.arts")
    static let captainVictory = SpriteSlot(subject: "captain", animation: "victory", expectedFrames: 6, fps: 8,
                                           placeholderSymbol: "trophy.fill")
    static let captainRest = SpriteSlot(subject: "captain", animation: "rest", expectedFrames: 4, fps: 3,
                                        placeholderSymbol: "zzz")
    static let captainThirsty = SpriteSlot(subject: "captain", animation: "thirsty", expectedFrames: 4, fps: 5,
                                           placeholderSymbol: "drop.fill")
    static let captainHungry = SpriteSlot(subject: "captain", animation: "hungry", expectedFrames: 4, fps: 4,
                                          placeholderSymbol: "fork.knife")
    static let captainAlert = SpriteSlot(subject: "captain", animation: "alert", expectedFrames: 4, fps: 8,
                                         placeholderSymbol: "exclamationmark.triangle.fill")
    static let captainDefeated = SpriteSlot(subject: "captain", animation: "defeated", expectedFrames: 4, fps: 3,
                                            placeholderSymbol: "cloud.rain.fill")
    static let captainWave = SpriteSlot(subject: "captain", animation: "wave", expectedFrames: 4, fps: 6,
                                        placeholderSymbol: "hand.wave.fill")

    static let captainSlots: [SpriteSlot] = [
        captainIdle, captainTraining, captainVictory, captainRest, captainThirsty,
        captainHungry, captainAlert, captainDefeated, captainWave
    ]

    // MARK: Crew (one per role on the Grand Line screen)

    static func crew(_ role: CrewRole) -> SpriteSlot {
        SpriteSlot(subject: "crew_\(role.rawValue)", animation: "idle", expectedFrames: 4, fps: 5,
                   placeholderSymbol: role.symbol)
    }

    static var crewSlots: [SpriteSlot] { CrewRole.allCases.map(crew) }

    // MARK: Props

    static let shipSail = SpriteSlot(subject: "ship", animation: "sail", expectedFrames: 6, fps: 6,
                                     placeholderSymbol: "sailboat.fill")
    static let flagWave = SpriteSlot(subject: "flag", animation: "wave", expectedFrames: 4, fps: 6,
                                     placeholderSymbol: "flag.fill")
    static let coinSpin = SpriteSlot(subject: "coin", animation: "spin", expectedFrames: 6, fps: 10,
                                     placeholderSymbol: "bitcoinsign.circle.fill")
    static let chestOpen = SpriteSlot(subject: "chest", animation: "open", expectedFrames: 4, fps: 6,
                                      placeholderSymbol: "shippingbox.fill")
    static let devilFruit = SpriteSlot(subject: "devilfruit", animation: "glow", expectedFrames: 4, fps: 4,
                                       placeholderSymbol: "sparkles")
    static let hakiArmament = SpriteSlot(subject: "haki", animation: "armament", expectedFrames: 4, fps: 8,
                                         placeholderSymbol: "hand.raised.fill")
    static let hakiObservation = SpriteSlot(subject: "haki", animation: "observation", expectedFrames: 4, fps: 8,
                                            placeholderSymbol: "eye.fill")
    static let hakiConqueror = SpriteSlot(subject: "haki", animation: "conqueror", expectedFrames: 4, fps: 8,
                                          placeholderSymbol: "crown.fill")

    static let propSlots: [SpriteSlot] = [
        shipSail, flagWave, coinSpin, chestOpen, devilFruit, hakiArmament, hakiObservation, hakiConqueror
    ]

    /// Every slot, in README order.
    static var all: [SpriteSlot] { captainSlots + crewSlots + propSlots }
}

/// The crew roles on the Grand Line screen, each tied to a part of the app.
enum CrewRole: String, CaseIterable, Sendable {
    case swordsman, navigator, cook, doctor, sniper, shipwright, musician, archaeologist, helmsman

    var title: String {
        switch self {
        case .swordsman: return String(localized: "Swordsman")
        case .navigator: return String(localized: "Navigator")
        case .cook: return String(localized: "Cook")
        case .doctor: return String(localized: "Doctor")
        case .sniper: return String(localized: "Sniper")
        case .shipwright: return String(localized: "Shipwright")
        case .musician: return String(localized: "Musician")
        case .archaeologist: return String(localized: "Archaeologist")
        case .helmsman: return String(localized: "Helmsman")
        }
    }

    /// What this crew member looks after in the app.
    var duty: String {
        switch self {
        case .swordsman: return String(localized: "Workouts and Armament Haki")
        case .navigator: return String(localized: "Learning and Observation Haki")
        case .cook: return String(localized: "Meals and macros")
        case .doctor: return String(localized: "Labs and body scans")
        case .sniper: return String(localized: "Hitting the water target")
        case .shipwright: return String(localized: "Your schedule")
        case .musician: return String(localized: "Guitar and music practice")
        case .archaeologist: return String(localized: "Trends and history")
        case .helmsman: return String(localized: "Holding the fast")
        }
    }

    var symbol: String {
        switch self {
        case .swordsman: return "figure.fencing"
        case .navigator: return "map.fill"
        case .cook: return "frying.pan.fill"
        case .doctor: return "cross.case.fill"
        case .sniper: return "scope"
        case .shipwright: return "hammer.fill"
        case .musician: return "guitars.fill"
        case .archaeologist: return "book.closed.fill"
        case .helmsman: return "steeringwheel"
        }
    }
}
