import Foundation
import Observation
import os
#if canImport(UIKit)
import UIKit
#endif

/// Finds the owner's sprites, pictures and clips for the Grand Line skin.
///
/// Two places are searched, first match wins. A sprite slot is taken whole
/// from the first place that has any frame of it, so imported frames never
/// mix with the bundled placeholders:
/// 1. `Application Support/GrandLineAssets/` inside the app, filled by
///    Settings > Look > One Piece skin > Import from Files. This is how files reach a
///    TestFlight build, which never carries the folder below.
/// 2. `GrandLineAssets/` in the app bundle: the repo folder
///    `PersonalOptimization/GrandLineAssets/`, copied into Debug builds only
///    (Release excludes it in project.yml and the checked-in project).
///
/// Each place has `Sprites/` (PNG frames named by `SpriteSlot`) and `Media/`
/// (pictures and video clips named by `GrandLineMedia`).
@MainActor
@Observable
final class GrandLineAssets {
    static let shared = GrandLineAssets()

    nonisolated static let folderName = "GrandLineAssets"
    nonisolated static let spritesFolder = "Sprites"
    nonisolated static let mediaFolder = "Media"

    /// False under UI tests: an endless frame timer keeps the app from ever
    /// going idle, and every XCUITest query waits for idle.
    let animates: Bool

    /// Goes up on every `reload()`. Views that draw a sprite or a picture
    /// read it, so they redraw after an import or a clear.
    private(set) var generation = 0

    private let roots: [URL]
    #if canImport(UIKit)
    @ObservationIgnored private var pictureCache: [String: UIImage] = [:]
    @ObservationIgnored private var missingPictures: Set<GrandLineMedia> = []
    @ObservationIgnored private var frameCache: [String: [UIImage]] = [:]
    #endif

    init(roots: [URL]? = nil, animates: Bool? = nil) {
        self.roots = roots ?? Self.defaultRoots()
        self.animates = animates ?? !ProcessInfo.processInfo.arguments.contains("--ui-testing")
    }

    /// The folder Import from Files copies into.
    nonisolated static var importedRoot: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(folderName, isDirectory: true)
    }

    nonisolated static var bundledRoot: URL? {
        Bundle.main.resourceURL?.appendingPathComponent(folderName, isDirectory: true)
    }

    nonisolated private static func defaultRoots() -> [URL] {
        [importedRoot, bundledRoot].compactMap { $0 }
    }

    /// Forget cached frames, after an import or a clear, and redraw the
    /// sprites already on screen.
    func reload() {
        #if canImport(UIKit)
        frameCache.removeAll()
        pictureCache.removeAll()
        missingPictures.removeAll()
        #endif
        generation += 1
    }

    /// The first file that exists for `fileName` under `subfolder`.
    func fileURL(_ fileName: String, in subfolder: String) -> URL? {
        for root in roots {
            let url = root.appendingPathComponent(subfolder, isDirectory: true).appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        return nil
    }

    /// File names of the frames that exist for a slot, in play order.
    func frameFileNames(for slot: SpriteSlot) -> [String] {
        frameURLs(for: slot).map(\.lastPathComponent)
    }

    /// The slot's frames in play order, all from the first place that has
    /// any: numbered frames from 01 up to the first gap, or else the single
    /// still. Never part imported and part placeholder.
    func frameURLs(for slot: SpriteSlot) -> [URL] {
        _ = generation
        let manager = FileManager.default
        for root in roots {
            let folder = root.appendingPathComponent(Self.spritesFolder, isDirectory: true)
            var urls: [URL] = []
            for frame in 1...SpriteSlot.maxFrames {
                let url = folder.appendingPathComponent(slot.fileName(frame: frame))
                guard manager.fileExists(atPath: url.path) else { break }
                urls.append(url)
            }
            if urls.isEmpty {
                let still = folder.appendingPathComponent(slot.stillFileName)
                if manager.fileExists(atPath: still.path) { urls = [still] }
            }
            if !urls.isEmpty { return urls }
        }
        return []
    }

    #if canImport(UIKit)
    /// Decoded frames for a slot (empty when the slot has no file yet).
    func frames(for slot: SpriteSlot) -> [UIImage] {
        // Reading `generation` ties the calling view to `reload()`.
        _ = generation
        if let cached = frameCache[slot.baseName] { return cached }
        let images = frameURLs(for: slot).compactMap { UIImage(contentsOfFile: $0.path) }
        frameCache[slot.baseName] = images
        return images
    }

    /// A picture slot from `Media/`, in any of the accepted formats.
    func image(_ media: GrandLineMedia) -> UIImage? {
        _ = generation
        if let cached = pictureCache[media.rawValue] { return cached }
        // Older packs have a single banner. Avoid probing every extension
        // again as the map scrolls through ports without their own artwork.
        guard !missingPictures.contains(media) else { return nil }
        guard let url = mediaURL(media), let picture = UIImage(contentsOfFile: url.path) else {
            missingPictures.insert(media)
            return nil
        }
        pictureCache[media.rawValue] = picture
        return picture
    }
    #endif

    func mediaURL(_ media: GrandLineMedia) -> URL? {
        _ = generation
        // A user JPEG must beat a bundled PNG for the same picture.
        for root in roots {
            let folder = root.appendingPathComponent(Self.mediaFolder, isDirectory: true)
            for ext in media.kind.extensions {
                let url = folder.appendingPathComponent("\(media.rawValue).\(ext)")
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }
}

/// Pictures and clips the owner can drop into `Media/`. The file name is the
/// raw value plus one of the kind's extensions, for example `intro.mp4`.
enum GrandLineMedia: String, CaseIterable, Sendable {
    /// Wanted poster photo (portrait, about 3:4).
    case posterPhoto = "poster_photo"
    /// Default scenery for packs without individual ports (about 3:1).
    case banner
    case harbor = "port_harbor"
    case sunset = "port_sunset"
    case sky = "port_sky"
    case moon = "port_moon"
    case desert = "port_desert"
    case winter = "port_winter"
    case lagoon = "port_lagoon"
    case squall = "port_squall"
    /// Full-screen background behind the Grand Line screen (portrait).
    case background
    /// Plays once the first time the skin is turned on, and from the screen.
    case intro
    /// Plays when every goal of the day is done.
    case victory
    /// Plays from the wanted poster when the bounty goes up.
    case bountyUp = "bounty_up"

    enum Kind: Sendable {
        case picture, clip

        var extensions: [String] {
            switch self {
            case .picture: return ["png", "jpg", "jpeg", "heic"]
            case .clip: return ["mp4", "mov", "m4v"]
            }
        }
    }

    var kind: Kind {
        switch self {
        case .posterPhoto, .banner, .background, .harbor, .sunset, .sky, .moon,
             .desert, .winter, .lagoon, .squall: return .picture
        case .intro, .victory, .bountyUp: return .clip
        }
    }

    var title: String {
        switch self {
        case .posterPhoto: return String(localized: "Wanted poster photo")
        case .banner: return String(localized: "Banner")
        case .harbor: return String(localized: "Sunny harbor")
        case .sunset: return String(localized: "Sunset deck")
        case .sky: return String(localized: "Sky islands")
        case .moon: return String(localized: "Moonlit port")
        case .desert: return String(localized: "Desert coast")
        case .winter: return String(localized: "Winter port")
        case .lagoon: return String(localized: "Night lagoon")
        case .squall: return String(localized: "Squall")
        case .background: return String(localized: "Background")
        case .intro: return String(localized: "Intro clip")
        case .victory: return String(localized: "Victory clip")
        case .bountyUp: return String(localized: "Bounty up clip")
        }
    }
}
