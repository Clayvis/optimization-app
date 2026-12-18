import Foundation
import SwiftData
import os

/// Runs the Watch side of the direct iPhone and Watch sync: keeps each
/// change the Watch saves until the iPhone confirms it, sends the
/// unconfirmed changes, and applies the iPhone's snapshots and history.
///
/// The Watch app starts one at launch against its durable store
/// (`startShared`) and keeps it in `shared`. Tests drive their own with
/// closures in place of WatchConnectivity.
@MainActor
final class WatchSyncCoordinator {
    /// The coordinator the Watch app runs. Nil everywhere else.
    static var shared: WatchSyncCoordinator?

    /// Creates, keeps and starts the Watch app's coordinator. Call once at
    /// launch, after asking WatchConnectivity to activate, with the durable
    /// store only. `onSnapshotApplied` runs after each snapshot that changed the
    /// store (the Watch app reloads its complications there).
    static func startShared(container: ModelContainer, onSnapshotApplied: (() -> Void)? = nil) {
        guard shared == nil else { return }
        let coordinator = WatchSyncCoordinator(container: container, onSnapshotApplied: onSnapshotApplied)
        shared = coordinator
        coordinator.catchUpIfNeeded()
        coordinator.start()
    }

    private let container: ModelContainer
    private let outbox: WatchOutbox
    private let observer: SyncSaveObserver
    private let sink: ChangeSink
    private let sendEnvelope: (Data) -> Void
    private let requestSnapshot: () -> Void
    private var listenTask: Task<Void, Never>?
    private var flushTask: Task<Void, Never>?
    /// Wait before sending, so a burst of saves goes over as one message.
    private let flushDelay: Duration
    /// Runs after a snapshot is applied, for what only the Watch app has
    /// (its complications), since this file also builds into the iPhone app.
    private let onSnapshotApplied: (() -> Void)?

    init(container: ModelContainer,
         outbox: WatchOutbox = WatchOutbox(),
         flushDelay: Duration = .seconds(1),
         sendEnvelope: @escaping (Data) -> Void = { WatchConnectivityService.shared.sendEnvelope($0) },
         requestSnapshot: @escaping () -> Void = { WatchConnectivityService.shared.requestSnapshot() },
         onSnapshotApplied: (() -> Void)? = nil) {
        self.container = container
        self.outbox = outbox
        // The observer's closure can't reach `self` before init ends, so it
        // forwards through `sink`, which `start()` points at `record`.
        let sink = ChangeSink()
        self.sink = sink
        self.observer = SyncSaveObserver(context: container.mainContext) { sink.forward?($0) }
        self.flushDelay = flushDelay
        self.sendEnvelope = sendEnvelope
        self.requestSnapshot = requestSnapshot
        self.onSnapshotApplied = onSnapshotApplied
    }

    var pendingCount: Int { outbox.pending.count }

    /// Starts recording saves and applying what the iPhone sends. Resends
    /// anything still unconfirmed from before and asks for a fresh snapshot.
    func start(deliveries: AsyncStream<SyncDelivery> = WatchConnectivityService.shared.syncStream) {
        guard listenTask == nil else { return }
        sink.forward = { [weak self] change in self?.record(change) }
        SyncHooks.listener = { [weak self] event in
            if let change = WatchChange(event) { self?.record(change) }
        }
        observer.start()
        listenTask = Task { [weak self] in
            for await delivery in deliveries {
                self?.handle(delivery)
            }
        }
        flushNow()
        requestSnapshot()
    }

    func stop() {
        SyncHooks.listener = nil
        sink.forward = nil
        observer.stop()
        listenTask?.cancel()
        listenTask = nil
        flushTask?.cancel()
        flushTask = nil
    }

    /// Keeps one saved change until the iPhone confirms it.
    func record(_ change: WatchChange) {
        do {
            try outbox.enqueue(change)
        } catch {
            Logger.sync.error("Watch change not kept for the iPhone: \(error.localizedDescription, privacy: .public)")
            return
        }
        scheduleFlush()
    }

    private func scheduleFlush() {
        guard flushTask == nil else { return }
        let delay = flushDelay
        flushTask = Task { [weak self] in
            // MARK: - try? justified because a cancelled wait only means stop() ran; nothing is sent then.
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.flushTask = nil
            self?.flushNow()
        }
    }

    /// Queues the Watch's recent rows once, the first time the direct sync
    /// runs, so nothing iCloud had not yet carried to the iPhone is lost
    /// (see `WatchSyncCatchUp`). Marked done only once every row is queued.
    func catchUpIfNeeded(defaults: UserDefaults = .standard, now: Date = Date()) {
        guard !defaults.bool(forKey: WatchSyncCatchUp.doneKey) else { return }
        do {
            let changes = try WatchSyncCatchUp.changes(in: container.mainContext, now: now)
            for change in changes { try outbox.enqueue(change) }
            defaults.set(true, forKey: WatchSyncCatchUp.doneKey)
            Logger.sync.info("Watch catch-up queued \(changes.count, privacy: .public) recent rows for the iPhone")
        } catch {
            Logger.sync.error("Watch catch-up not queued: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Sends every unconfirmed change now.
    func flushNow() {
        guard !outbox.pending.isEmpty else { return }
        do {
            sendEnvelope(try SyncCodec.encode(outbox.envelope()))
        } catch {
            Logger.sync.error("Watch changes not encoded: \(error.localizedDescription, privacy: .public)")
        }
    }

    func handle(_ delivery: SyncDelivery) {
        switch delivery {
        case .snapshot(let data): applySnapshot(data)
        case .history(let data): applyHistory(data)
        case .sessionActivated:
            // What start() sent before activation was dropped.
            flushNow()
            requestSnapshot()
        case .envelope, .snapshotRequested: break
        }
    }

    /// Applies the iPhone's snapshot. The rows it writes are not reported
    /// back. Changes the snapshot has not confirmed yet are sent again.
    func applySnapshot(_ data: Data) {
        let context = container.mainContext
        let calendar = UserCalendar.current(modelContext: context)
        SyncHooks.isApplyingRemote = true
        defer { SyncHooks.isApplyingRemote = false }
        let result: WatchSnapshotApplier.Result
        do {
            let snapshot = try SyncCodec.decode(PhoneSnapshot.self, from: data)
            result = try WatchSnapshotApplier.apply(snapshot, outbox: outbox, context: context, calendar: calendar)
        } catch {
            Logger.sync.error("iPhone snapshot not applied: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard result == .applied else { return }
        NotificationCenter.default.post(name: .dailyLogsRecomputed, object: nil)
        NotificationCenter.default.post(name: .userStateChanged, object: nil)
        onSnapshotApplied?()
        if !outbox.pending.isEmpty { scheduleFlush() }
    }

    /// Applies the iPhone's longer workout history.
    func applyHistory(_ data: Data) {
        SyncHooks.isApplyingRemote = true
        defer { SyncHooks.isApplyingRemote = false }
        do {
            let history = try SyncCodec.decode(PhoneHistory.self, from: data)
            let result = try WatchSnapshotApplier.apply(history, outbox: outbox, context: container.mainContext)
            if result == .applied {
                NotificationCenter.default.post(name: .userStateChanged, object: nil)
            }
        } catch {
            Logger.sync.error("iPhone history not applied: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Holds where the save observer's changes go, so the coordinator can set it
/// after its own init.
@MainActor
private final class ChangeSink {
    var forward: ((WatchChange) -> Void)?
}
