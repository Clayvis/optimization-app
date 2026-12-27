import Foundation
import SwiftData
import WidgetKit
import os

/// Hands the One Piece skin's captain to the Home Screen widget and the Lock
/// Screen status. Both are drawn by the widget extension, which can read
/// neither the app's own files nor its skin switch, so the app copies one
/// frame of the captain's current pose into the App Group and names it in
/// the shared defaults. With the skin off, or no frame for the pose, the
/// name is cleared and both draw the standard mascot and ring.
///
/// The copy is a derived file: the imported sprites stay where the importer
/// put them, and removing the copy removes nothing the person supplied. It
/// never leaves this iPhone.
@MainActor
enum GrandLineWidgetBridge {
    /// Shared with the widget extension (`WidgetSkinSprite`), which cannot
    /// import this file. Keep the two in step.
    nonisolated static let fileNameKey = "mascotWidget.skinSprite"
    nonisolated static let titleKey = "mascotWidget.skinTitle"
    nonisolated static let stateNameKey = "mascotWidget.skinStateName"
    nonisolated static let folderName = "GrandLineWidget"

    /// Publishes the captain for the mascot state the app would show now.
    /// The Home Screen widget is reloaded when the published pose changed,
    /// or always with `reloadWidget` (an import can replace a frame under
    /// the same name). Returns the published frame's file name, nil when
    /// the skin is off or there is no frame.
    @discardableResult
    static func sync(modelContext: ModelContext, reloadWidget: Bool = false) -> String? {
        let before = UserDefaults(suiteName: AppGroupContainer.identifier)?.string(forKey: fileNameKey)
        var state: CharacterState?
        if GrandLineSkin.isActive {
            let timezone = UserCalendar.timezone(modelContext: modelContext)
            let inputs = CharacterStateService.gatherInputs(modelContext: modelContext, timezone: timezone)
            state = CharacterStateService.resolve(inputs: inputs).state
        }
        let published = sync(state: state)
        if reloadWidget || published != before {
            WidgetCenter.shared.reloadTimelines(ofKind: "MascotHomeWidget")
        }
        return published
    }

    /// Publishes the captain's first frame for `state`, or clears what was
    /// published when the skin is off, `state` is nil or the pose has no
    /// frame. Returns the published frame's file name.
    @discardableResult
    static func sync(state: CharacterState?) -> String? {
        let group = AppGroupContainer.identifier
        guard let defaults = UserDefaults(suiteName: group) else { return nil }
        // The App Group has no folder where the running process is not
        // entitled to it (an unsigned test host). Nothing can be published
        // there, and the names are still cleared.
        let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent(folderName, isDirectory: true)
        guard GrandLineSkin.isActive, let state, let folder else {
            clear(defaults: defaults, folder: folder)
            return nil
        }
        let slot = GrandLineCaptain.slot(for: state)
        guard let source = GrandLineAssets.shared.frameURLs(for: slot).first else {
            clear(defaults: defaults, folder: folder)
            return nil
        }
        let fileName = "\(slot.baseName).png"
        let destination = folder.appendingPathComponent(fileName)
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            // Copy when the pose is new or an import replaced its frame.
            if !manager.contentsEqual(atPath: source.path, andPath: destination.path) {
                if manager.fileExists(atPath: destination.path) {
                    try manager.removeItem(at: destination)
                }
                try manager.copyItem(at: source, to: destination)
            }
            // One pose at a time: the copy of the pose shown before goes.
            for other in try manager.contentsOfDirectory(atPath: folder.path) where other != fileName {
                try manager.removeItem(at: folder.appendingPathComponent(other))
            }
        } catch {
            Logger.persistence.error("Skin frame for the widget was not published: \(error.localizedDescription, privacy: .public)")
            clear(defaults: defaults, folder: folder)
            return nil
        }
        defaults.set(fileName, forKey: fileNameKey)
        defaults.set(SkinWord.hubTitle.text.uppercased(), forKey: titleKey)
        defaults.set(GrandLineCaptain.displayName(for: state), forKey: stateNameKey)
        return fileName
    }

    private static func clear(defaults: UserDefaults, folder: URL?) {
        defaults.removeObject(forKey: fileNameKey)
        defaults.removeObject(forKey: titleKey)
        defaults.removeObject(forKey: stateNameKey)
        let manager = FileManager.default
        guard let folder, manager.fileExists(atPath: folder.path) else { return }
        do {
            try manager.removeItem(at: folder)
        } catch {
            Logger.persistence.error("Skin frame for the widget was not removed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
