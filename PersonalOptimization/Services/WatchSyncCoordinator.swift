import Foundation
import SwiftData
import os

/// Runs the Watch side of the direct iPhone and Watch sync: keeps each
/// change the Watch saves until the iPhone confirms it, sends the
/// unconfirmed changes, and applies the iPhone's snapshots and history.
///
/// Not started yet: the Watch still syncs through iCloud until the switch
/// in a later change. Tests drive it with closures in place of
/// WatchConnectivity.
@MainActor
final class WatchSyncCoordinator {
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

    init(container: ModelContainer,
         outbox: WatchOutbox = WatchOutbox(),
         flushDelay: Duration = .seconds(1),
         sendEnvelope: @escaping (Data) -> Void = { WatchConnectivityService.shared.sendEnvelope($0) },
         requestSnapshot: @escaping () -> Void = { WatchConnectivityService.shared.requestSnapshot() }) {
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
