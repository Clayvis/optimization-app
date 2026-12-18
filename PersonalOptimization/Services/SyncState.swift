import Foundation
import os

/// Small JSON files under Application Support/Sync that hold sync
/// bookkeeping. They stay on the device: not in the SwiftData store (so
/// nothing about sync can ever reach iCloud or a backup restore) and not in
/// UserDefaults (so a test can point them at a temporary folder).
enum SyncStateFile {
    static func defaultURL(named name: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Sync", isDirectory: true).appendingPathComponent(name)
    }

    /// nil when the file doesn't exist yet or can't be read. A damaged file
    /// is logged and treated as missing: the phone then starts a new epoch
    /// and the Watch resends what it still holds, which loses nothing.
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: Data(contentsOf: url))
        } catch {
            Logger.sync.error("Couldn't read sync state \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    static func save<T: Encodable>(_ value: T, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

// MARK: - Phone

/// The phone's record of what it has sent and applied.
struct SyncLedger: Codable, Equatable, Sendable {
    var epoch: UUID
    /// Generation of the last snapshot built.
    var generation: Int
    /// Highest Watch change applied, per Watch install.
    var appliedSeq: [String: Int]

    static func fresh() -> SyncLedger {
        SyncLedger(epoch: UUID(), generation: 0, appliedSeq: [:])
    }
}

@MainActor
final class SyncLedgerStore {
    private let url: URL
    private(set) var ledger: SyncLedger

    init(url: URL = SyncStateFile.defaultURL(named: "phone-ledger.json")) {
        self.url = url
        self.ledger = SyncStateFile.load(SyncLedger.self, from: url) ?? .fresh()
    }

    func save(_ ledger: SyncLedger) throws {
        try SyncStateFile.save(ledger, to: url)
        self.ledger = ledger
    }

    /// Starts a new epoch after a reset or a restore, so the Watch drops its
    /// copy and any change made before it.
    func beginNewEpoch() throws {
        try save(.fresh())
    }
}

// MARK: - Watch

/// Changes made on this Watch that the phone hasn't confirmed yet.
struct WatchOutboxState: Codable, Equatable, Sendable {
    var installID: String
    var epoch: UUID?
    var nextSeq: Int
    var ops: [WatchOp]
    /// Generation of the last phone snapshot applied under `epoch`.
    var appliedGeneration: Int
    /// When the phone built the last history file applied under `epoch`.
    var historyAppliedAt: Date?

    static func fresh() -> WatchOutboxState {
        WatchOutboxState(installID: UUID().uuidString, epoch: nil, nextSeq: 1, ops: [],
                         appliedGeneration: 0, historyAppliedAt: nil)
    }
}

extension WatchOp: Equatable {
    static func == (a: WatchOp, b: WatchOp) -> Bool { a.seq == b.seq && a.opID == b.opID }
}

@MainActor
final class WatchOutbox {
    private let url: URL
    private(set) var state: WatchOutboxState

    init(url: URL = SyncStateFile.defaultURL(named: "watch-outbox.json")) {
        self.url = url
        self.state = SyncStateFile.load(WatchOutboxState.self, from: url) ?? .fresh()
    }

    var installID: String { state.installID }
    var pending: [WatchOp] { state.ops }

    /// Numbers the change and keeps it until the phone confirms it.
    @discardableResult
    func enqueue(_ change: WatchChange, at date: Date = Date()) throws -> WatchOp {
        var next = state
        let op = WatchOp(seq: next.nextSeq, opID: UUID(), createdAt: date, change: change)
        next.nextSeq += 1
        next.ops.append(op)
        try commit(next)
        return op
    }

    /// Changes the phone hasn't applied yet, per its last snapshot.
    func unconfirmed(ackedSeq: Int?) -> [WatchOp] {
        let acked = ackedSeq ?? 0
        return state.ops.filter { $0.seq > acked }
    }

    /// Drops every change up to `seq`, which the phone has applied.
    func acknowledge(through seq: Int) throws {
        guard state.ops.contains(where: { $0.seq <= seq }) else { return }
        var next = state
        next.ops.removeAll { $0.seq <= seq }
        try commit(next)
    }

    /// Records the phone's epoch. When the phone moved to a new one (its data
    /// was reset or restored) the old changes no longer apply and are dropped.
    /// The first epoch a Watch ever sees keeps its changes, so what it logged
    /// before its first sync still reaches the phone. Returns true when the
    /// epoch changed.
    @discardableResult
    func adopt(epoch: UUID) throws -> Bool {
        guard state.epoch != epoch else { return false }
        var next = state
        if next.epoch != nil {
            let dropped = next.ops.count
            Logger.sync.notice("Phone data was reset or restored; dropped \(dropped, privacy: .public) unsent Watch changes")
            next.ops.removeAll()
        }
        next.epoch = epoch
        next.appliedGeneration = 0
        next.historyAppliedAt = nil
        try commit(next)
        return true
    }

    func markSnapshotApplied(generation: Int) throws {
        var next = state
        next.appliedGeneration = generation
        try commit(next)
    }

    func markHistoryApplied(generatedAt: Date) throws {
        var next = state
        next.historyAppliedAt = generatedAt
        try commit(next)
    }

    func envelope() -> WatchEnvelope {
        WatchEnvelope(installID: state.installID, epoch: state.epoch, ops: state.ops)
    }

    private func commit(_ next: WatchOutboxState) throws {
        try SyncStateFile.save(next, to: url)
        state = next
    }
}
