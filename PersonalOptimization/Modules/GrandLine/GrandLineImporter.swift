import Foundation
import os

/// Copies the owner's sprites, pictures and clips from a folder picked in
/// Files into the app (`GrandLineAssets.importedRoot`).
///
/// - A PNG named for a sprite slot goes to `Sprites/`. Every slot the folder
///   holds is replaced whole, so frames from an earlier import with more
///   frames never play after the new ones.
/// - A known picture or clip name, or any picture or clip inside a folder
///   named Media, goes to `Media/`. A new picture replaces the same slot in
///   another format (`banner.jpg` replaces `banner.png`).
/// - Names are stored in lower case, the way the app looks them up.
/// - A file still in iCloud is downloaded while it is read; what can't be
///   copied is reported and leaves the earlier import of that slot in place.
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
        /// PNG files whose name fits no sprite slot (left where they are).
        var unrecognized: [String] = []
        /// Files that couldn't be copied, for example still in iCloud with no network.
        var failed: [String] = []
        var invalidSlots: [String] = []
    }

    static let spriteExtensions: Set<String> = ["png"]
    static let mediaExtensions: Set<String> = Set(GrandLineMedia.Kind.picture.extensions + GrandLineMedia.Kind.clip.extensions)

    /// Where a file goes: `Media/` for a known picture or clip name, or any
    /// picture or clip inside a folder named Media; `Sprites/` for a PNG
    /// named for a sprite slot. Nil for anything else.
    static func destinationFolder(for file: URL) -> String? {
        let ext = file.pathExtension.lowercased()
        let base = file.deletingPathExtension().lastPathComponent.lowercased()
        let inMediaFolder = file.pathComponents.dropLast().contains { $0.lowercased() == "media" }
        // A port guide can describe one still region per local sprite sheet.
        if inMediaFolder && file.lastPathComponent.lowercased() == "visitors.json" {
            return GrandLineAssets.mediaFolder
        }
        let isMediaName = GrandLineMedia.allCases.contains { $0.rawValue == base }
        if mediaExtensions.contains(ext), inMediaFolder || isMediaName {
            return GrandLineAssets.mediaFolder
        }
        if SpriteSlot.slotBaseName(forFileName: file.lastPathComponent) != nil {
            return GrandLineAssets.spritesFolder
        }
        return nil
    }

    /// Copies everything usable under `folder` (searched recursively).
    /// Throws when the folder can't be read; reports files it can't copy.
    /// Does file work only, so call it off the main thread.
    static func importFolder(_ folder: URL, into root: URL) throws -> Summary {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let manager = FileManager.default
        guard (try? manager.contentsOfDirectory(atPath: folder.path)) != nil, // MARK: try? justified - only asks whether the folder opens.
              let walker = manager.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) else {
            throw ImportError.noAccess
        }

        // 1. What the folder holds: sprite files by slot, media files by name.
        var summary = Summary()
        var collisions = Set<String>()
        var spritesBySlot: [String: [String: URL]] = [:]
        var media: [String: URL] = [:]
        while let found = walker.nextObject() as? URL {
            guard let file = visibleFile(found, walker: walker) else { continue }
            let name = file.lastPathComponent.lowercased()
            switch destinationFolder(for: file) {
            case GrandLineAssets.mediaFolder:
                media[name] = file
            case GrandLineAssets.spritesFolder:
                if let slot = SpriteSlot.slotBaseName(forFileName: name) {
                    if let other = spritesBySlot[slot]?[name], other != file {
                        collisions.insert(slot)
                    }
                    spritesBySlot[slot, default: [:]][name] = file
                }
            default:
                if spriteExtensions.contains(file.pathExtension.lowercased()) {
                    summary.unrecognized.append(file.lastPathComponent)
                }
            }
        }
        summary.unrecognized.sort()
        guard !spritesBySlot.isEmpty || !media.isEmpty else { return summary }

        // 2. Copy into a staging folder first, so a slot is only replaced
        //    once all of its new files are safely inside the app.
        let staging = root.appendingPathComponent(".incoming-\(UUID().uuidString)", isDirectory: true)
        defer { try? manager.removeItem(at: staging) } // MARK: try? justified - staging cleanup; nothing of the owner's is in it once the import ends.
        let sprites = root.appendingPathComponent(GrandLineAssets.spritesFolder, isDirectory: true)
        let mediaFolder = root.appendingPathComponent(GrandLineAssets.mediaFolder, isDirectory: true)
        do {
            for directory in [staging, sprites, mediaFolder] {
                try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
        } catch {
            throw ImportError.noDestination
        }

        for (slot, files) in spritesBySlot.sorted(by: { $0.key < $1.key }) {
            // Validate the group before touching the installed animation.
            // The loader stops at the first gap. Never let a partial or
            // ambiguous folder silently wipe a complete sequence.
            guard !collisions.contains(slot),
                  let definition = SpriteSlot.all.first(where: { $0.baseName == slot }),
                  isComplete(Set(files.keys), for: definition) else {
                summary.invalidSlots.append(slot)
                continue
            }
            var staged: [String] = []
            var failed = false
            for (name, source) in files.sorted(by: { $0.key < $1.key }) {
                do {
                    try coordinatedCopy(from: source, to: staging.appendingPathComponent(name))
                    staged.append(name)
                } catch {
                    failed = true
                    summary.failed.append(source.lastPathComponent)
                    Logger.app.error("Grand Line import skipped \(source.lastPathComponent, privacy: .private): \(error.localizedDescription, privacy: .public)")
                }
            }
            // A slot with a frame missing would play a short loop: keep the earlier import instead.
            guard !failed else { continue }
            removeImportedFrames(ofSlot: slot, in: sprites)
            for name in staged {
                if move(staging.appendingPathComponent(name), to: sprites.appendingPathComponent(name)) {
                    summary.sprites += 1
                } else {
                    summary.failed.append(name)
                }
            }
        }

        for (name, source) in media.sorted(by: { $0.key < $1.key }) {
            let stagedFile = staging.appendingPathComponent(name)
            do {
                try coordinatedCopy(from: source, to: stagedFile)
            } catch {
                summary.failed.append(source.lastPathComponent)
                Logger.app.error("Grand Line import skipped \(source.lastPathComponent, privacy: .private): \(error.localizedDescription, privacy: .public)")
                continue
            }
            removeImportedMedia(replacedBy: name, in: mediaFolder)
            if move(stagedFile, to: mediaFolder.appendingPathComponent(name)) {
                summary.media += 1
            } else {
                summary.failed.append(name)
            }
        }
        summary.failed.sort()
        return summary
    }

    private static func isComplete(_ names: Set<String>, for slot: SpriteSlot) -> Bool {
        if names == [slot.stillFileName] { return true }
        guard (1...SpriteSlot.maxFrames).contains(names.count) else { return false }
        return (1...names.count).allSatisfy { names.contains(slot.fileName(frame: $0)) }
    }

    /// Removes everything imported (the bundled Debug folder stays).
    static func removeImported(at root: URL) throws {
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    // MARK: - Steps

    /// The file to import for an enumerated item: nil for folders and hidden
    /// files (`.DS_Store`, the `._name` files a Mac adds on some disks). An
    /// iCloud stand-in (`.name.png.icloud`) gives the real file's URL, which
    /// a coordinated read then downloads.
    private static func visibleFile(_ found: URL, walker: FileManager.DirectoryEnumerator) -> URL? {
        let name = found.lastPathComponent
        let isDirectory = (try? found.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false // MARK: try? justified - an unreadable item is treated as a file and fails at the copy, where it is reported.
        if isDirectory {
            if name.hasPrefix(".") { walker.skipDescendants() }
            return nil
        }
        guard name.hasPrefix(".") else { return found }
        guard name.hasSuffix(".icloud"), name.count > ".icloud".count + 1 else { return nil }
        let realName = String(name.dropFirst().dropLast(".icloud".count))
        return found.deletingLastPathComponent().appendingPathComponent(realName)
    }

    /// Copies under file coordination, which waits for a file still in
    /// iCloud to download.
    private static func coordinatedCopy(from source: URL, to destination: URL) throws {
        let manager = FileManager.default
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            do {
                if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
                try manager.copyItem(at: readable, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
    }

    /// Clears a slot's earlier import (numbered frames and the still, in any
    /// letter case) so the new frames are the whole animation.
    private static func removeImportedFrames(ofSlot slot: String, in sprites: URL) {
        let manager = FileManager.default
        let names = (try? manager.contentsOfDirectory(atPath: sprites.path)) ?? [] // MARK: try? justified - no folder yet means nothing to clear.
        for name in names where SpriteSlot.slotBaseName(forFileName: name) == slot {
            remove(sprites.appendingPathComponent(name))
        }
    }

    /// Clears what a new media file replaces: the same name, and for a known
    /// slot the same slot in another format, since the first format found wins.
    private static func removeImportedMedia(replacedBy name: String, in mediaFolder: URL) {
        let manager = FileManager.default
        let stem = (name as NSString).deletingPathExtension
        let isSlot = GrandLineMedia.allCases.contains { $0.rawValue == stem }
        let names = (try? manager.contentsOfDirectory(atPath: mediaFolder.path)) ?? [] // MARK: try? justified - no folder yet means nothing to clear.
        for existing in names {
            let lower = existing.lowercased()
            let sameSlot = isSlot && (lower as NSString).deletingPathExtension == stem
                && mediaExtensions.contains((lower as NSString).pathExtension)
            if lower == name || sameSlot { remove(mediaFolder.appendingPathComponent(existing)) }
        }
    }

    private static func remove(_ url: URL) {
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Logger.app.error("Grand Line import couldn't replace \(url.lastPathComponent, privacy: .private): \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func move(_ source: URL, to destination: URL) -> Bool {
        do {
            try FileManager.default.moveItem(at: source, to: destination)
            return true
        } catch {
            Logger.app.error("Grand Line import couldn't place \(destination.lastPathComponent, privacy: .private): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
