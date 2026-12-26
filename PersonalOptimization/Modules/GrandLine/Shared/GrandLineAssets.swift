import Foundation
import os
#if canImport(UIKit)
import UIKit
#endif

/// Finds the owner's sprites, pictures and clips for the Grand Line skin.
///
/// Two places are searched, first match wins:
/// 1. `Application Support/GrandLineAssets/` inside the app, filled by
///    Settings > One Piece skin > Import from Files. This is how files reach a
///    TestFlight build, which never carries the folder below.
/// 2. `GrandLineAssets/` in the app bundle: the repo folder
///    `PersonalOptimization/GrandLineAssets/`, copied into Debug builds only
///    (Release excludes it in project.yml and the checked-in project).
///
/// Each place has `Sprites/` (PNG frames named by `SpriteSlot`) and `Media/`
/// (pictures and video clips named by `GrandLineMedia`).
@MainActor
final class GrandLineAssets {
    static let shared = GrandLineAssets()

    nonisolated static let folderName = "GrandLineAssets"
    nonisolated static let spritesFolder = "Sprites"
    nonisolated static let mediaFolder = "Media"

    /// False under UI tests: an endless frame timer keeps the app from ever
    /// going idle, and every XCUITest query waits for idle.
    let animates: Bool

    private let roots: [URL]
    #if canImport(UIKit)
    private var frameCache: [String: [UIImage]] = [:]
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

    /// Forget cached frames, after an import or a clear.
    func reload() {
        #if canImport(UIKit)
        frameCache.removeAll()
        #endif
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
        var names: [String] = []
        var frame = 1
        while frame < 100, fileURL(slot.fileName(frame: frame), in: Self.spritesFolder) != nil {
            names.append(slot.fileName(frame: frame))
            frame += 1
        }
        if names.isEmpty, fileURL("\(slot.baseName).png", in: Self.spritesFolder) != nil {
            names.append("\(slot.baseName).png")
        }
        return names
    }

    #if canImport(UIKit)
    /// Decoded frames for a slot (empty when the slot has no file yet).
    func frames(for slot: SpriteSlot) -> [UIImage] {
        if let cached = frameCache[slot.baseName] { return cached }
        let images = frameFileNames(for: slot).compactMap { name -> UIImage? in
            guard let url = fileURL(name, in: Self.spritesFolder) else { return nil }
            return UIImage(contentsOfFile: url.path)
        }
        frameCache[slot.baseName] = images
        return images
    }

    /// A picture slot from `Media/`, in any of the accepted formats.
    func image(_ media: GrandLineMedia) -> UIImage? {
        guard let url = mediaURL(media) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
    #endif

    func mediaURL(_ media: GrandLineMedia) -> URL? {
        for ext in media.kind.extensions {
            if let url = fileURL("\(media.rawValue).\(ext)", in: Self.mediaFolder) { return url }
        }
        return nil
    }
}

/// Pictures and clips the owner can drop into `Media/`. The file name is the
/// raw value plus one of the kind's extensions, for example `intro.mp4`.
enum GrandLineMedia: String, CaseIterable, Sendable {
    /// Wanted poster photo (portrait, about 3:4).
    case posterPhoto = "poster_photo"
    /// Banner across the top of the Grand Line screen (about 3:1).
    case banner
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
        case .posterPhoto, .banner, .background: return .picture
        case .intro, .victory, .bountyUp: return .clip
        }
    }

    var title: String {
        switch self {
        case .posterPhoto: return String(localized: "Wanted poster photo")
        case .banner: return String(localized: "Banner")
        case .background: return String(localized: "Background")
        case .intro: return String(localized: "Intro clip")
        case .victory: return String(localized: "Victory clip")
        case .bountyUp: return String(localized: "Bounty up clip")
        }
    }
}
