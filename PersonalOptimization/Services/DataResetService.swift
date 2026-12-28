import Foundation
import SwiftData
import UserNotifications
import WidgetKit
import os

/// Erases everything the app has stored so the user can set up a new profile
/// and track data from today on. Runs only from the Reset button in
/// Settings > Data and about, behind a typed confirmation; nothing calls it on its own.
///
/// Clears every SwiftData row and this app's settings in UserDefaults and
/// the shared App Group, then starts a new sync epoch so the watch drops its
/// copy and any change it made against the old data. Keeps the Anthropic API key in the Keychain and everything in
/// Apple Health. Before erasing it saves a JSON backup to the app's
/// Documents folder (Files > On My iPhone > PersonalOptimization), and it
/// marks today as the fresh start so Health sync does not refill past days.
@MainActor
enum DataResetService {
    struct Outcome: Equatable {
        let deletedRows: Int
        let backupURL: URL?
    }

    static func resetEverything(modelContext: ModelContext,
                                defaults: UserDefaults = .standard,
                                sharedDefaults: UserDefaults? = UserDefaults(suiteName: AppGroupContainer.identifier),
                                backupDirectory: URL? = defaultBackupDirectory(),
                                now: Date = Date()) throws -> Outcome {
        let backupURL = try writeBackup(modelContext: modelContext, to: backupDirectory, now: now)
        if defaults === UserDefaults.standard { try PartnerStore.shared.erase() }
        let deleted = try eraseStore(modelContext: modelContext)
        clearSettings(in: defaults)
        if let sharedDefaults { clearSettings(in: sharedDefaults) }
        FreshStart.mark(now, defaults: defaults)
        Logger.app.notice("App reset: \(deleted, privacy: .public) rows erased")
        PhoneSyncCoordinator.shared?.dataWasReplaced()
        return Outcome(deletedRows: deleted, backupURL: backupURL)
    }

    /// Stops what the system still shows for the old data: scheduled and
    /// delivered notifications, Live Activities and widget snapshots.
    static func clearSystemState() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        FastingLiveActivityController.dismissAllSync()
        WorkoutLiveActivityController.dismissAllSync()
        // The daily goal card would otherwise keep showing the erased day's
        // tracks and streak until its own day ran out.
        Task { await DailyGoalLiveActivityController.endAll() }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Deletes every row of every model in the current schema, one by one so
    /// relationship delete rules run. Returns the number of rows deleted.
    static func eraseStore(modelContext: ModelContext) throws -> Int {
        var count = 0
        do {
            for model in AppSchema.current.models {
                count += try deleteAll(model, in: modelContext)
            }
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }
        return count
    }

    private static func deleteAll<T: PersistentModel>(_ type: T.Type, in context: ModelContext) throws -> Int {
        let rows = try context.fetch(FetchDescriptor<T>())
        for row in rows { context.delete(row) }
        return rows.count
    }

    /// Removes this app's own keys. System keys (Apple's, NS..., WebKit) stay.
    static func clearSettings(in defaults: UserDefaults) {
        let systemPrefixes = ["Apple", "com.apple.", "NS", "WebKit", "AK", "PK"]
        for key in defaults.dictionaryRepresentation().keys
        where !systemPrefixes.contains(where: { key.hasPrefix($0) }) {
            defaults.removeObject(forKey: key)
        }
    }

    static func defaultBackupDirectory() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Backups", isDirectory: true)
    }

    private static func writeBackup(modelContext: ModelContext, to directory: URL?, now: Date) throws -> URL? {
        guard let directory else { return nil }
        let data = try JSONExportService.export(modelContext: modelContext, exportedAt: now)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        let url = directory.appendingPathComponent("Before reset \(formatter.string(from: now)).json")
        try data.write(to: url, options: .atomic)
        return url
    }
}
