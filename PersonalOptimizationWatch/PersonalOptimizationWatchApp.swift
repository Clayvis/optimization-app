import SwiftUI
import WatchKit
import SwiftData
import os

@main
struct PersonalOptimizationWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    let container: ModelContainer
    let persistenceMode: PersistenceMode

    init() {
        // The One Piece skin as last mirrored from the iPhone.
        _ = GrandLineSkin.shared
        // Open the shared App Group store behind the same non-destructive
        // recovery ladder the phone uses. Replaces the previous `fatalError`:
        // the watch launches independently and can hit a mid-migration or
        // entitlement state the phone has not, so a failure degrades instead of
        // crashing on wrist-raise.
        let bootstrap = PersistenceBootstrap.shared()
        container = bootstrap.container
        persistenceMode = bootstrap.mode

        // Activate the WC session. The iPhone sends the Watch no live events
        // today; what changes the Watch's screens is the direct sync below,
        // which posts userStateChanged and dailyLogsRecomputed after each
        // snapshot it applies. The event loop further down only forwards any
        // live event that does arrive. WC writes no store rows here, so it is
        // safe in any persistence mode.
        WatchConnectivityService.shared.activateIfPossible()

        // Direct sync with the phone, against a durable store only. The
        // watch never seeds a schedule of its own: the phone's snapshot
        // brings the user's schedule and replaces the watch's copy. While a
        // workout is open (or one watchOS kept running waits to reopen) the
        // phone's data waits, because the workout screen holds those rows.
        if bootstrap.mode.isDurable {
            WatchSyncCoordinator.startShared(
                container: bootstrap.container,
                isWorkoutOpen: { WatchWorkoutRouter.shared.isWorkoutOpen },
                onSnapshotApplied: { WatchComplications.reloadAfterSync() }
            )
        } else {
            Logger.persistence.fault("Watch launching in recovery mode; direct sync not started.")
        }

        Task { @MainActor in
            for await event in WatchConnectivityService.shared.lastEventStream {
                NotificationCenter.default.post(name: .userStateChanged, object: event)
                _ = event
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(persistenceMode: persistenceMode)
        }
        .modelContainer(container)
    }
}
