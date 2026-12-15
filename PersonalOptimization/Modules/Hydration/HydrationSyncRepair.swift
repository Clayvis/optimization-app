import CoreData
import Foundation
import SwiftData
import os

/// Repairs day totals after CloudKit brings in rows from the other device:
/// merges duplicate DailyLog rows (`DailyLogStore.dedupe`), then reconciles
/// today's and yesterday's water with their HydrationEntry rows
/// (`HydrationService.reconcileRecentDays`). The phone runs it from
/// `observeImports`; the watch runs it from its own import observer
/// (WatchScheduleSeeder).
@MainActor
enum HydrationSyncRepair {

    /// Runs the repair now. Failures are logged; the next import or log
    /// retries. Returns true when a row changed. The watch passes
    /// `resolvingRowsWithoutID: false` so only the phone merges days whose
    /// rows predate row IDs (see `DailyLogStore.dedupe`).
    @discardableResult
    static func run(modelContext: ModelContext, resolvingRowsWithoutID: Bool = true) -> Bool {
        var changed = false
        do {
            changed = try DailyLogStore.forUser(modelContext: modelContext)
                .dedupe(resolvingRowsWithoutID: resolvingRowsWithoutID) > 0
        } catch {
            Logger.persistence.error("DailyLog dedupe after import failed: \(error.localizedDescription, privacy: .public)")
        }
        do {
            if try HydrationService.forUser(modelContext: modelContext).reconcileRecentDays() { changed = true }
        } catch {
            Logger.persistence.error("Water reconcile after import failed: \(error.localizedDescription, privacy: .public)")
        }
        return changed
    }

    private static var observer: NSObjectProtocol?
    private static var pending: Task<Void, Never>?

    /// Runs the repair after each finished, successful CloudKit import (a
    /// burst of imports runs it once) and posts `dailyLogsRecomputed` when a
    /// row changed, so streaks and the mascot catch up. Call once, with full
    /// CloudKit persistence only.
    static func observeImports(container: ModelContainer) {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
        ) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import, event.endDate != nil, event.succeeded else { return }
            Task { @MainActor in
                scheduleRun(container: container)
            }
        }
    }

    private static func scheduleRun(container: ModelContainer) {
        guard pending == nil else { return }
        pending = Task { @MainActor in
            // MARK: - try? justified because cancellation only skips the short
            // wait that lets a burst of imports finish; the repair still runs.
            try? await Task.sleep(for: .seconds(1))
            pending = nil
            if run(modelContext: container.mainContext) {
                NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
            }
        }
    }
}
