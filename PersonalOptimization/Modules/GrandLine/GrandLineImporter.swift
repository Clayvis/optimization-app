import Foundation
import os

/// Copies the owner's sprites, pictures and clips from a folder picked in
/// Files into the app (`GrandLineAssets.importedRoot`). Only files with an
/// accepted extension are copied; a file with the same name is replaced.
enum GrandLineImporter {
    enum ImportError: LocalizedError {
        case noAccess
        case noDestination

        var errorDescription: String? {
            switch self {
            case .noAccess: return String(localized: "The app couldn't open that folder.")
            case .noDestination: return String(localized: "The app's storage isn't available.")
            }
        }
    }

    struct Summary: Sendable, Equatable {
        var sprites = 0
        var media = 0
    }

    static let spriteExtensions: Set<String> = ["png"]
    static let mediaExtensions: Set<String> = Set(GrandLineMedia.Kind.picture.extensions + GrandLineMedia.Kind.clip.extensions)

    /// Where a file goes: `Media/` for a known picture or clip name, or any
    /// file inside a folder named Media; `Sprites/` for every other PNG.
    /// Nil for anything else.
    static func destinationFolder(for file: URL) -> String? {
        let ext = file.pathExtension.lowercased()
        let base = file.deletingPathExtension().lastPathComponent.lowercased()
        let inMediaFolder = file.pathComponents.dropLast().contains { $0.lowercased() == "media" }
        let isMediaName = GrandLineMedia.allCases.contains { $0.rawValue == base }
        if mediaExtensions.contains(ext), inMediaFolder || isMediaName {
            return GrandLineAssets.mediaFolder
        }
        if spriteExtensions.contains(ext) { return GrandLineAssets.spritesFolder }
        return nil
    }

    /// Copies everything usable under `folder` (searched recursively).
    /// Throws when the folder can't be read; skips files it can't copy.
    static func importFolder(_ folder: URL, into root: URL) throws -> Summary {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        guard let walker = manager.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                              options: [.skipsHiddenFiles]) else {
            throw ImportError.noAccess
        }
        var summary = Summary()
        while let file = walker.nextObject() as? URL {
            guard let subfolder = destinationFolder(for: file) else { continue }
            let target = root.appendingPathComponent(subfolder, isDirectory: true)
            let destination = target.appendingPathComponent(file.lastPathComponent)
            do {
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
                if manager.fileExists(atPath: destination.path) {
                    try manager.removeItem(at: destination)
                }
                try manager.copyItem(at: file, to: destination)
                if subfolder == GrandLineAssets.mediaFolder { summary.media += 1 } else { summary.sprites += 1 }
            } catch {
                Logger.app.error("Grand Line import skipped \(file.lastPathComponent, privacy: .private): \(error.localizedDescription, privacy: .public)")
            }
        }
        return summary
    }

    /// Removes everything imported (the bundled Debug folder stays).
    static func removeImported(at root: URL) throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }
}
