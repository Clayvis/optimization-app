import XCTest
import SwiftData
@testable import PersonalOptimization

/// Covers step 2 of the direct iPhone and Watch sync: the Watch reporting
/// what it saves, the two coordinators passing changes and snapshots, and
/// the WatchConnectivity routing. Two in-memory stores stand in for the
/// two devices, and closures stand in for WatchConnectivity.
@MainActor
final class SyncTransportTests: XCTestCase {

    private var phoneContainer: ModelContainer!
    private var watchContainer: ModelContainer!
    private var phone: ModelContext!
    private var watch: ModelContext!
    private var stateDir: URL!
    private var recorded: [WatchChange] = []
    private var observer: SyncSaveObserver?
    private var watchSync: WatchSyncCoordinator?
    private var phoneSync: PhoneSyncCoordinator?

    override func setUp() async throws {
        try await super.setUp()
        phoneContainer = try InMemoryContainer.make()
        watchContainer = try InMemoryContainer.make()
        phone = phoneContainer.mainContext
        watch = watchContainer.mainContext
        stateDir = FileManager.default.temporaryDirectory.appendingPathComponent("SyncTransportTests-\(UUID().uuidString)")
        for context in [phone!, watch!] {
            let profile = UserProfile(name: "Test")
            profile.timezone = "Asia/Tokyo"
            context.insert(profile)
            try context.save()
        }
        recorded = []
    }

    override func tearDown() async throws {
        observer?.stop()
        watchSync?.stop()
        phoneSync?.stop()
        observer = nil
        watchSync = nil
        phoneSync = nil
        SyncHooks.listener = nil
        SyncHooks.isApplyingRemote = false
        if let stateDir { try? FileManager.default.removeItem(at: stateDir) } // Best-effort cleanup of a temp folder; a leftover is harmless.
        phoneContainer = nil
        watchContainer = nil
        phone = nil
        watch = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }

    private var now: Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12))!
    }

    private func listenOnWatch() {
        SyncHooks.listener = { [weak self] event in
            if let change = WatchChange(event) { self?.recorded.append(change) }
        }
        let observer = SyncSaveObserver(context: watch) { [weak self] change in self?.recorded.append(change) }
        observer.start()
        self.observer = observer
    }

    /// A short name for each recorded change, in order.
    private var kinds: [String] {
        recorded.map { change in
            switch change {
            case .hydrationAdded: return "drinkAdded"
            case .hydrationDeleted: return "drinkDeleted"
            case .minutesAdded(let field, let minutes, _): return "minutes:\(field.rawValue):\(minutes)"
            case .fast: return "fast"
            case .completion: return "completion"
            case .workoutEvent: return "workoutEvent"
            case .effortRecord: return "effort"
            case .liftSession: return "lift"
            case .swimSession: return "swim"
            case .basketballSession: return "basketball"
            case .customSession: return "custom"
            case .prescriptionStatus: return "prescription"
            }
        }
    }

    private func makeCoordinators() -> (WatchSyncCoordinator, PhoneSyncCoordinator, Box) {
        let box = Box()
        let watchSync = WatchSyncCoordinator(
            container: watchContainer,
            outbox: WatchOutbox(url: stateDir.appendingPathComponent("outbox.json")),
            flushDelay: .seconds(600),
            sendEnvelope: { box.envelopes.append($0) },
            requestSnapshot: { box.requests += 1 })
        let phoneSync = PhoneSyncCoordinator(
            container: phoneContainer,
            ledgerStore: SyncLedgerStore(url: stateDir.appendingPathComponent("ledger.json")),
            pushDelay: .seconds(600),
            sendSnapshot: { box.snapshots.append($0) },
            sendHistory: { box.histories.append($0) })
        watchSync.start(deliveries: AsyncStream { $0.finish() })
        self.watchSync = watchSync
        self.phoneSync = phoneSync
        return (watchSync, phoneSync, box)
    }

    @MainActor
    final class Box {
        var envelopes: [Data] = []
        var snapshots: [Data] = []
        var histories: [Data] = []
        var requests = 0
    }

    private func drinks(in context: ModelContext) throws -> [HydrationEntry] {
        try context.fetch(FetchDescriptor<HydrationEntry>())
    }

    // MARK: - Save observer

    func test_observer_reportsSavedRows_beforeSaveReturns() throws {
        listenOnWatch()
        watch.insert(HydrationEntry(date: now, amountOz: 12))
        watch.insert(CompletionHistory(domain: .hydration, timestamp: now))
        watch.insert(WorkoutEvent(date: cal.startOfDay(for: now), completed: true, source: .lift, sourceID: UUID()))
        watch.insert(SwimSession(date: now))
        try watch.save()

        // Reported by the time save() returns, so a flag set around a save
        // reliably keeps the iPhone's own rows from being sent back.
        XCTAssertEqual(Set(kinds), ["drinkAdded", "completion", "workoutEvent"])
    }

    func test_observer_ignoresRowsWrittenWhileApplyingPhoneData() throws {
        listenOnWatch()
        SyncHooks.isApplyingRemote = true
        watch.insert(HydrationEntry(date: now, amountOz: 12))
        try watch.save()
        SyncHooks.isApplyingRemote = false
        XCTAssertTrue(recorded.isEmpty)
    }

    func test_observer_sendsASessionOnlyOnceItIsFinished() throws {
        listenOnWatch()
        let game = BasketballSession(date: now, startTime: now, endTime: now)
        watch.insert(game)
        try watch.save()
        XCTAssertTrue(recorded.isEmpty)

        game.endTime = now.addingTimeInterval(3600)
        try watch.save()
        XCTAssertEqual(kinds, ["basketball"])
    }

    // MARK: - Service hooks

    func test_services_reportEditsDeletesFastsAndMinutes() throws {
        listenOnWatch()
        let hydration = HydrationService.forUser(modelContext: watch)
        try hydration.logBeverage(amountOz: 16, beverageType: .water, at: now)
        let entry = try XCTUnwrap(try drinks(in: watch).first)
        recorded = []

        try hydration.updateEntry(entry, newAmountOz: 20, newBeverageType: .water)
        XCTAssertEqual(kinds, ["drinkDeleted", "drinkAdded"])
        guard case .hydrationDeleted(let old) = recorded[0], case .hydrationAdded(let new) = recorded[1] else {
            return XCTFail("Expected a removal then an addition")
        }
        XCTAssertEqual(old.amountOz, 16)
        XCTAssertEqual(new.amountOz, 20)
        recorded = []

        try hydration.deleteEntry(entry)
        XCTAssertEqual(kinds, ["drinkDeleted"])
        recorded = []

        let profile = try XCTUnwrap(try watch.fetch(FetchDescriptor<UserProfile>()).first)
        try FastingService(modelContext: watch, timezone: cal.timeZone).startManualFast(at: now, profile: profile)
        XCTAssertEqual(kinds, ["fast"])
        recorded = []

        try LearningService(modelContext: watch, timezone: cal.timeZone).logMinutes(module: .guitar, minutes: 10, at: now)
        XCTAssertTrue(kinds.contains("minutes:guitar:10"))
    }

    func test_hookEvents_mapToChanges_andUnknownFieldsAreDropped() {
        XCTAssertNil(WatchChange(.minutes(field: "piano", minutes: 5, at: now)))
        guard case .minutesAdded(let field, 5, _) = WatchChange(.minutes(field: "coursework", minutes: 5, at: now)) else {
            return XCTFail("Coursework minutes should map")
        }
        XCTAssertEqual(field, .coursework)
        XCTAssertEqual(LearningModule.allCases.map { MinutesField($0).rawValue }, LearningModule.allCases.map(\.rawValue))
    }

    func test_hooks_doNothingWithoutAListener() throws {
        SyncHooks.listener = nil
        try HydrationService.forUser(modelContext: phone).logBeverage(amountOz: 16, beverageType: .water, at: now)
        XCTAssertTrue(recorded.isEmpty)
    }

    // MARK: - Coordinators end to end

    func test_endToEnd_watchDrinkReachesThePhoneOnce_andIsConfirmed() throws {
        let (watchSync, phoneSync, box) = makeCoordinators()
        XCTAssertEqual(box.requests, 1, "The Watch asks for a snapshot when it starts")

        phoneSync.pushNow(now: now)
        watchSync.handle(.snapshot(try XCTUnwrap(box.snapshots.last)))
        XCTAssertEqual(watchSync.pendingCount, 0, "Applying the iPhone's data sends nothing back")

        try HydrationService.forUser(modelContext: watch).logBeverage(amountOz: 16, beverageType: .water, at: now)
        XCTAssertGreaterThan(watchSync.pendingCount, 0)
        watchSync.flushNow()
        let envelope = try XCTUnwrap(box.envelopes.last)

        phoneSync.handle(.envelope(envelope))
        phoneSync.handle(.envelope(envelope))
        let phoneDrinks = try drinks(in: phone)
        XCTAssertEqual(phoneDrinks.count, 1, "A resent change is applied once")
        XCTAssertEqual(phoneDrinks.first?.amountOz, 16)

        phoneSync.pushNow(now: now)
        watchSync.handle(.snapshot(try XCTUnwrap(box.snapshots.last)))
        XCTAssertEqual(watchSync.pendingCount, 0, "The snapshot confirms the change")
        XCTAssertEqual(try drinks(in: watch).count, 1, "The Watch keeps one copy, not two")
    }

    func test_endToEnd_phoneResetDropsTheWatchsOlderChanges() throws {
        let (watchSync, phoneSync, box) = makeCoordinators()
        phoneSync.pushNow(now: now)
        watchSync.handle(.snapshot(try XCTUnwrap(box.snapshots.last)))

        try HydrationService.forUser(modelContext: watch).logBeverage(amountOz: 16, beverageType: .water, at: now)
        watchSync.flushNow()
        let oldEnvelope = try XCTUnwrap(box.envelopes.last)

        phoneSync.dataWasReplaced()
        watchSync.handle(.snapshot(try XCTUnwrap(box.snapshots.last)))
        XCTAssertEqual(watchSync.pendingCount, 0)

        phoneSync.handle(.envelope(oldEnvelope))
        XCTAssertTrue(try drinks(in: phone).isEmpty, "Changes from before the reset are refused")
    }

    func test_phone_sendsHistoryWithTheFirstSnapshotOnly_untilItIsDue() throws {
        let (_, phoneSync, box) = makeCoordinators()
        phoneSync.pushNow(now: now)
        phoneSync.pushNow(now: now.addingTimeInterval(60))
        XCTAssertEqual(box.snapshots.count, 2)
        XCTAssertEqual(box.histories.count, 1)
        phoneSync.pushNow(now: now.addingTimeInterval(7 * 3600))
        XCTAssertEqual(box.histories.count, 2)
    }

    @MainActor
    final class WorkoutGate {
        var open = false
    }

    /// While a workout is open on the Watch, the phone's snapshot and
    /// history wait (its screen holds the rows they replace); the newest of
    /// each lands once the workout closes.
    func test_watch_keepsPhoneDataUntilTheWorkoutCloses() throws {
        let box = Box()
        let gate = WorkoutGate()
        let watchSync = WatchSyncCoordinator(
            container: watchContainer,
            outbox: WatchOutbox(url: stateDir.appendingPathComponent("outbox.json")),
            flushDelay: .seconds(600),
            sendEnvelope: { box.envelopes.append($0) },
            requestSnapshot: { box.requests += 1 },
            isWorkoutOpen: { gate.open })
        let phoneSync = PhoneSyncCoordinator(
            container: phoneContainer,
            ledgerStore: SyncLedgerStore(url: stateDir.appendingPathComponent("ledger.json")),
            pushDelay: .seconds(600),
            sendSnapshot: { box.snapshots.append($0) },
            sendHistory: { box.histories.append($0) })
        self.watchSync = watchSync
        self.phoneSync = phoneSync
        phone.insert(ScheduleBlock(dayOfWeek: 1, startTime: "09:00", endTime: "10:00", activity: "Study", type: .study))
        let swim = SwimSession(date: now.addingTimeInterval(-2 * 86_400))
        swim.durationMinutes = 30
        phone.insert(swim)
        try phone.save()

        gate.open = true
        phoneSync.pushNow(now: now)
        watchSync.handle(.snapshot(try XCTUnwrap(box.snapshots.last)))
        watchSync.handle(.history(try XCTUnwrap(box.histories.last)))
        XCTAssertNotNil(watchSync.deferredSnapshot)
        XCTAssertNotNil(watchSync.deferredHistory)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<ScheduleBlock>()), 0, "Nothing changes during the workout")
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<SwimSession>()), 0)

        watchSync.applyDeferred()
        XCTAssertNotNil(watchSync.deferredSnapshot, "Still open: still waiting")

        gate.open = false
        watchSync.applyDeferred()
        XCTAssertNil(watchSync.deferredSnapshot)
        XCTAssertNil(watchSync.deferredHistory)
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<ScheduleBlock>()), 1, "The snapshot lands after the workout")
        XCTAssertEqual(try watch.fetchCount(FetchDescriptor<SwimSession>()), 1, "Then the history")
    }

    // MARK: - WatchConnectivity routing

    func test_transport_smallSnapshotUsesTheContext_largeOneAFile() {
        let fake = FakeWCTransport()
        WatchConnectivityService.shared.setTransportForTesting(fake)
        defer { WatchConnectivityService.shared.setTransportForTesting(nil) }

        WatchConnectivityService.shared.sendSnapshot(Data(count: 1024))
        XCTAssertEqual(fake.applicationContexts.count, 1)
        XCTAssertTrue(fake.transferredFiles.isEmpty)

        WatchConnectivityService.shared.sendSnapshot(Data(count: SyncProtocol.snapshotByteBudget + 1))
        XCTAssertEqual(fake.applicationContexts.count, 1)
        XCTAssertEqual(fake.transferredFiles.count, 1)
        XCTAssertEqual(fake.transferredFiles.first?.metadata?[SyncWire.fileKindKey] as? String, SyncWire.snapshotKind)
        for file in fake.transferredFiles { try? FileManager.default.removeItem(at: file.url) } // Best-effort cleanup of a temp file.
    }

    func test_transport_envelopeIsQueued_andSentLiveWhenReachable() {
        let fake = FakeWCTransport()
        WatchConnectivityService.shared.setTransportForTesting(fake)
        defer { WatchConnectivityService.shared.setTransportForTesting(nil) }

        WatchConnectivityService.shared.sendEnvelope(Data([1, 2, 3]))
        XCTAssertEqual(fake.transferredUserInfo.count, 1)
        XCTAssertEqual(fake.sentMessages.count, 1)

        fake.isReachable = false
        WatchConnectivityService.shared.sendEnvelope(Data([4]))
        XCTAssertEqual(fake.transferredUserInfo.count, 2)
        XCTAssertEqual(fake.sentMessages.count, 1)
    }

    func test_transport_onlySyncPayloadsAreTakenAsSync() {
        let service = WatchConnectivityService.shared
        XCTAssertTrue(service.receiveSync([SyncWire.envelopeKey: Data([1])]))
        XCTAssertTrue(service.receiveSync([SyncWire.requestKey: true]))
        XCTAssertFalse(service.receiveSync(["kind": "waterLogged"]))
    }
}
