import XCTest
import SwiftData
@testable import PersonalOptimization

/// Covers step 3 of the direct iPhone and Watch sync, the switch: reset and
/// restore start a new sync epoch through the app's shared coordinator, the
/// Watch never seeds a schedule of its own and takes the phone's, and both
/// sides send again once WatchConnectivity finishes activating. Closures
/// stand in for WatchConnectivity, as in SyncTransportTests.
@MainActor
final class SyncSwitchTests: XCTestCase {

    private var stateDir: URL!
    private var defaultsSuites: [String] = []
    private var watchSync: WatchSyncCoordinator?

    override func setUp() async throws {
        try await super.setUp()
        stateDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SyncSwitchTests-\(UUID().uuidString)", isDirectory: true)
        defaultsSuites = []
    }

    override func tearDown() async throws {
        PhoneSyncCoordinator.shared?.stop()
        PhoneSyncCoordinator.shared = nil
        watchSync?.stop()
        watchSync = nil
        SyncHooks.listener = nil
        SyncHooks.isApplyingRemote = false
        for name in defaultsSuites { UserDefaults().removePersistentDomain(forName: name) }
        if let stateDir {
            try? FileManager.default.removeItem(at: stateDir)  // MARK: try? justified - cleanup of a temp folder that may not exist.
        }
        try await super.tearDown()
    }

    // MARK: - Helpers

    @MainActor
    final class Box {
        var envelopes: [Data] = []
        var snapshots: [Data] = []
        var histories: [Data] = []
        var requests = 0
        var applied = 0
    }

    /// Installs a phone coordinator as the app's shared one, not started,
    /// with its ledger in the test's folder.
    private func installSharedPhoneCoordinator(container: ModelContainer) -> (SyncLedgerStore, Box) {
        let box = Box()
        let ledger = SyncLedgerStore(url: stateDir.appendingPathComponent("ledger.json"))
        PhoneSyncCoordinator.shared = PhoneSyncCoordinator(
            container: container,
            ledgerStore: ledger,
            pushDelay: .seconds(600),
            sendSnapshot: { box.snapshots.append($0) },
            sendHistory: { box.histories.append($0) })
        return (ledger, box)
    }

    private func makeWatchCoordinator(container: ModelContainer, box: Box) -> WatchSyncCoordinator {
        let coordinator = WatchSyncCoordinator(
            container: container,
            outbox: WatchOutbox(url: stateDir.appendingPathComponent("outbox.json")),
            flushDelay: .seconds(600),
            sendEnvelope: { box.envelopes.append($0) },
            requestSnapshot: { box.requests += 1 },
            onSnapshotApplied: { box.applied += 1 })
        watchSync = coordinator
        return coordinator
    }

    private func onboardedProfile(_ name: String) -> UserProfile {
        let profile = UserProfile(name: name)
        profile.timezone = "Asia/Tokyo"
        profile.onboardingCompleted = true
        return profile
    }

    private func makeDefaults() -> UserDefaults? {
        let name = "sync-switch-\(UUID().uuidString)"
        defaultsSuites.append(name)
        return UserDefaults(suiteName: name)
    }

    // MARK: - Restore and reset start a new epoch

    func test_restore_startsANewEpoch_andSendsTheWatchTheRestoredData() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        context.insert(onboardedProfile("Before"))
        try context.save()
        let backup = try JSONExportService.export(modelContext: context)
        let (ledger, box) = installSharedPhoneCoordinator(container: container)
        let before = ledger.ledger.epoch

        try JSONImportService.restore(data: backup, modelContext: context)

        XCTAssertNotEqual(ledger.ledger.epoch, before, "A restore must start a new epoch")
        XCTAssertEqual(box.snapshots.count, 1)
        XCTAssertEqual(box.histories.count, 1, "The Watch gets the restored history too")
        let snapshot = try SyncCodec.decode(PhoneSnapshot.self, from: try XCTUnwrap(box.snapshots.first))
        XCTAssertEqual(snapshot.epoch, ledger.ledger.epoch)
        XCTAssertEqual(snapshot.profile?.name, "Before")
    }

    func test_failedRestore_keepsTheEpoch() throws {
        let container = try InMemoryContainer.make()
        let (ledger, box) = installSharedPhoneCoordinator(container: container)
        let before = ledger.ledger.epoch

        XCTAssertThrowsError(try JSONImportService.restore(data: Data("not a backup".utf8),
                                                           modelContext: container.mainContext))

        XCTAssertEqual(ledger.ledger.epoch, before)
        XCTAssertTrue(box.snapshots.isEmpty)
    }

    func test_restoreAndReset_withoutASharedCoordinator_doNothingForSync() throws {
        XCTAssertNil(PhoneSyncCoordinator.shared)
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        context.insert(onboardedProfile("Test"))
        try context.save()
        try JSONImportService.restore(data: try JSONExportService.export(modelContext: context), modelContext: context)
        _ = try DataResetService.resetEverything(modelContext: context, defaults: try XCTUnwrap(makeDefaults()),
                                                 sharedDefaults: nil,
                                                 backupDirectory: stateDir.appendingPathComponent("Backups"))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<UserProfile>()), 0)
    }

    func test_reset_startsANewEpoch_andSendsTheWatchAnEmptySnapshot() throws {
        let container = try InMemoryContainer.make()
        let context = container.mainContext
        context.insert(onboardedProfile("Before reset"))
        context.insert(ScheduleBlock(dayOfWeek: 2, startTime: "07:00", endTime: "08:00", activity: "Lift", type: .other))
        try context.save()
        let (ledger, box) = installSharedPhoneCoordinator(container: container)
        let before = ledger.ledger.epoch

        _ = try DataResetService.resetEverything(modelContext: context, defaults: try XCTUnwrap(makeDefaults()),
                                                 sharedDefaults: nil,
                                                 backupDirectory: stateDir.appendingPathComponent("Backups"))

        XCTAssertNotEqual(ledger.ledger.epoch, before, "A reset must start a new epoch")
        let snapshot = try SyncCodec.decode(PhoneSnapshot.self, from: try XCTUnwrap(box.snapshots.last))
        XCTAssertEqual(snapshot.epoch, ledger.ledger.epoch)
        XCTAssertNil(snapshot.profile)
        XCTAssertTrue(snapshot.scheduleBlocks.isEmpty)
    }

    // MARK: - The Watch never seeds

    func test_watch_neverSeedsTheBundledSchedule_andTakesThePhones() throws {
        // A Watch whose profile would have passed the old seed gate (finished
        // onboarding, full profile) and has no schedule yet.
        let watchContainer = try InMemoryContainer.make()
        let watch = watchContainer.mainContext
        watch.insert(onboardedProfile("Watch"))
        try watch.save()
        let box = Box()
        let watchSync = makeWatchCoordinator(container: watchContainer, box: box)
        watchSync.start(deliveries: AsyncStream { $0.finish() })

        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<ScheduleBlock>()), 0,
                       "Starting sync must not seed the bundled schedule")
        XCTAssertEqual(box.requests, 1, "A starting Watch asks the phone for its data")

        let phoneContainer = try InMemoryContainer.make()
        let phone = phoneContainer.mainContext
        phone.insert(onboardedProfile("Phone"))
        phone.insert(ScheduleBlock(dayOfWeek: 3, startTime: "06:30", endTime: "07:15", activity: "Swim", type: .other))
        try phone.save()
        let phoneBox = Box()
        let phoneSync = PhoneSyncCoordinator(
            container: phoneContainer,
            ledgerStore: SyncLedgerStore(url: stateDir.appendingPathComponent("phone-ledger.json")),
            pushDelay: .seconds(600),
            sendSnapshot: { phoneBox.snapshots.append($0) },
            sendHistory: { phoneBox.histories.append($0) })
        phoneSync.pushNow()
        let snapshot = try XCTUnwrap(phoneBox.snapshots.last)

        watchSync.handle(.snapshot(snapshot))

        let blocks = try watch.fetch(FetchDescriptor<ScheduleBlock>())
        XCTAssertEqual(blocks.map(\.activity), ["Swim"], "The Watch's schedule is exactly the phone's")
        XCTAssertEqual(try watch.fetch(FetchDescriptor<UserProfile>()).map(\.name), ["Phone"])
        XCTAssertEqual(box.applied, 1, "The Watch app reloads its complications after a snapshot")

        // The same snapshot again changes nothing and reloads nothing.
        watchSync.handle(.snapshot(snapshot))
        XCTAssertEqual(box.applied, 1)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<ScheduleBlock>()), 1)
    }

    // MARK: - After WatchConnectivity activates

    func test_phone_sendsSnapshotAndHistoryAgain_whenTheSessionActivates() throws {
        let container = try InMemoryContainer.make()
        container.mainContext.insert(onboardedProfile("Phone"))
        try container.mainContext.save()
        let (_, box) = installSharedPhoneCoordinator(container: container)
        let phoneSync = try XCTUnwrap(PhoneSyncCoordinator.shared)

        phoneSync.pushNow()
        XCTAssertEqual(box.snapshots.count, 1)
        XCTAssertEqual(box.histories.count, 1)

        // The first push went out before activation and was dropped.
        phoneSync.handle(.sessionActivated)
        XCTAssertEqual(box.snapshots.count, 2)
        XCTAssertEqual(box.histories.count, 2, "History is due again after activation")
    }

    func test_transport_sendsNoSyncData_withoutAWatchAppToReceiveIt() {
        let fake = FakeWCTransport()
        fake.hasCounterpart = false
        WatchConnectivityService.shared.setTransportForTesting(fake)
        defer { WatchConnectivityService.shared.setTransportForTesting(nil) }

        WatchConnectivityService.shared.sendSnapshot(Data([1, 2, 3]))
        WatchConnectivityService.shared.sendHistory(Data([4, 5]))
        XCTAssertTrue(fake.applicationContexts.isEmpty)
        XCTAssertTrue(fake.transferredFiles.isEmpty, "No temporary sync files for an iPhone without the Watch app")

        fake.hasCounterpart = true
        WatchConnectivityService.shared.sendSnapshot(Data([1, 2, 3]))
        XCTAssertEqual(fake.applicationContexts.count, 1)
    }

    func test_watch_resendsChangesAndAsksForASnapshot_whenTheSessionActivates() throws {
        let watchContainer = try InMemoryContainer.make()
        watchContainer.mainContext.insert(onboardedProfile("Watch"))
        try watchContainer.mainContext.save()
        let box = Box()
        let watchSync = makeWatchCoordinator(container: watchContainer, box: box)
        watchSync.start(deliveries: AsyncStream { $0.finish() })
        watchSync.record(.minutesAdded(field: .guitar, minutes: 10, at: Date()))
        let sentBefore = box.envelopes.count
        let requestsBefore = box.requests

        watchSync.handle(.sessionActivated)

        XCTAssertEqual(box.envelopes.count, sentBefore + 1, "Unconfirmed changes go again")
        XCTAssertEqual(box.requests, requestsBefore + 1)
        XCTAssertEqual(watchSync.pendingCount, 1, "Nothing is dropped until the phone confirms it")
    }

    // MARK: - One-time catch-up at the switch

    func test_watchCatchUp_queuesRecentRowsOnce_andThePhoneAddsOnlyWhatItLacks() throws {
        let now = Date()
        let watchContainer = try InMemoryContainer.make()
        let watch = watchContainer.mainContext
        watch.insert(onboardedProfile("Watch"))
        let shared = HydrationEntry(date: now.addingTimeInterval(-3_600), amountOz: 8)
        let onlyOnWatch = HydrationEntry(date: now.addingTimeInterval(-600), amountOz: 12)
        let old = HydrationEntry(date: now.addingTimeInterval(-5 * 86_400), amountOz: 16)
        [shared, onlyOnWatch, old].forEach { watch.insert($0) }
        try watch.save()

        let box = Box()
        let watchSync = makeWatchCoordinator(container: watchContainer, box: box)
        let defaults = try XCTUnwrap(makeDefaults())
        watchSync.catchUpIfNeeded(defaults: defaults, now: now)
        XCTAssertEqual(watchSync.pendingCount, 2, "Only the last few days go over")
        watchSync.catchUpIfNeeded(defaults: defaults, now: now)
        XCTAssertEqual(watchSync.pendingCount, 2, "The catch-up runs once")

        // The phone already has the first drink through iCloud.
        let phoneContainer = try InMemoryContainer.make()
        let phone = phoneContainer.mainContext
        phone.insert(onboardedProfile("Phone"))
        phone.insert(HydrationEntry(date: shared.date, amountOz: 8))
        try phone.save()
        let changes = try WatchSyncCatchUp.changes(in: watch, now: now)
        let calendar = UserCalendar.current(modelContext: phone)
        let added = try changes.filter { try WatchChangeApplier.apply($0, context: phone, calendar: calendar) }
        try phone.save()

        XCTAssertEqual(added.count, 1, "The drink the phone already has is not added twice")
        let amounts = try phone.fetch(FetchDescriptor<HydrationEntry>()).map(\.amountOz).sorted()
        XCTAssertEqual(amounts, [8, 12])
    }
}
