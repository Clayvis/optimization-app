import CoreData
import Foundation
import SwiftData
import os

/// Seeds the bundled default schedule on the watch only when the phone's
/// onboarding gate would (finished onboarding, not the quick profile) and
/// only after CloudKit has imported at least once on this watch, so the
/// schedule the phone already has arrives before the watch decides its store
/// is empty. A fresh watch therefore never pushes the bundled blocks to the
/// phone through CloudKit.
@MainActor
enum WatchScheduleSeeder {
    static let importCompletedKey = "watch.cloudKitImportCompleted"

    private static var observer: NSObjectProtocol?

    /// Watches CloudKit import events (full persistence only) and checks the
    /// gate now. Not used in recovery mode, where nothing persists.
    static func start(container: ModelContainer, mode: PersistenceMode) {
        guard mode.isDurable else {
            Logger.persistence.fault("Watch launching in recovery mode; skipping seed.")
            return
        }
        if case .full = mode, observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main
            ) { note in
                guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                        as? NSPersistentCloudKitContainer.Event,
                      event.type == .import, event.endDate != nil, event.succeeded else { return }
                Task { @MainActor in
                    importCompleted(container: container)
                }
            }
        }
        seedIfAllowed(container: container)
    }

    private static func importCompleted(container: ModelContainer) {
        let first = !UserDefaults.standard.bool(forKey: importCompletedKey)
        UserDefaults.standard.set(true, forKey: importCompletedKey)
        if first { seedIfAllowed(container: container) }
        // The phone's DailyLog row and drinks may have just arrived: merge a
        // duplicate today row and reconcile recent water totals with their
        // entries before the complications read them. Days whose rows have
        // no row ID are left to the phone, so both devices keep one row.
        HydrationSyncRepair.run(modelContext: container.mainContext, resolvingRowsWithoutID: false)
        WatchComplications.reloadAfterSync()
    }

    private static func seedIfAllowed(container: ModelContainer) {
        let context = container.mainContext
        let profile = context.fetchFirstOrNil(FetchDescriptor<UserProfile>())
        let allowed = ScheduleSeedGate.shouldSeed(
            storeIsDurable: true,
            onboardingCompleted: profile?.onboardingCompleted ?? false,
            quickProfileCompleted: profile?.metadata("quickProfile.completed", as: Bool.self) == true,
            requiresCloudImport: true,
            cloudImportCompleted: UserDefaults.standard.bool(forKey: importCompletedKey)
        )
        guard allowed else {
            Logger.schedule.info("Watch seed skipped: waiting for the phone's schedule")
            return
        }
        do {
            try ScheduleSeed.seedIfNeeded(modelContext: context)
        } catch {
            Logger.schedule.error("Watch seed failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
