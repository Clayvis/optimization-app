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
        // Open the shared App Group store behind the same non-destructive
        // recovery ladder the phone uses. Replaces the previous `fatalError`:
        // the watch launches independently and can hit a mid-migration or
        // entitlement state the phone has not, so a failure degrades instead of
        // crashing on wrist-raise.
        let bootstrap = PersistenceBootstrap.makeAppContainer()
        container = bootstrap.container
        persistenceMode = bootstrap.mode

        // Seed only against a durable store, only when the phone's onboarding
        // gate would, and only after CloudKit has imported once, so a fresh
        // watch never pushes the bundled schedule to the phone.
        WatchScheduleSeeder.start(container: bootstrap.container, mode: bootstrap.mode)

        // Activate the WC session and consume events from the phone side. Each
        // event posts userStateChanged so the watch's CharacterState and
        // complications can react in real time (mirroring iOS). WC writes no
        // store rows here, so it is safe in any persistence mode.
        WatchConnectivityService.shared.activateIfPossible()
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
