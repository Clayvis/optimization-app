import Foundation
import os
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

/// Protocol seam over WCSession so the service-level decisions (drop when
/// unreachable, drop when not activated, log on error) can be tested without
/// a paired Watch + WCSession.activate roundtrip. Production code uses
/// LiveWCSessionTransport; tests use a FakeWCSessionTransport.
protocol WCSessionTransport: AnyObject, Sendable {
    var isActivated: Bool { get }
    var isReachable: Bool { get }
    /// False when there is no app on the other side to receive sync data:
    /// on the iPhone, no paired Watch with this app installed.
    var hasCounterpart: Bool { get }
    func sendMessage(_ message: [String: Any],
                     replyHandler: (([String: Any]) -> Void)?,
                     errorHandler: ((Error) -> Void)?)
    /// Queues `userInfo` for delivery even when the peer is unreachable or
    /// its app is closed (WCSession.transferUserInfo).
    func transferUserInfo(_ userInfo: [String: Any])
    /// Replaces the latest state the peer reads when it next runs
    /// (WCSession.updateApplicationContext). Only the newest copy is kept.
    func updateApplicationContext(_ context: [String: Any]) throws
    /// Queues a file for delivery (WCSession.transferFile).
    func transferFile(_ url: URL, metadata: [String: Any]?)
    /// Queues `userInfo` and cancels earlier queued transfers that carry
    /// `replacingKey`, so only the newest copy of that payload is waiting.
    func transferLatestUserInfo(_ userInfo: [String: Any], replacingKey: String)
}

extension WCSessionTransport {
    var hasCounterpart: Bool { true }
    /// Transports without a queue (older fakes) drop queued transfers.
    func transferUserInfo(_ userInfo: [String: Any]) {}
    func updateApplicationContext(_ context: [String: Any]) throws {}
    func transferFile(_ url: URL, metadata: [String: Any]?) {}
    func transferLatestUserInfo(_ userInfo: [String: Any], replacingKey: String) {
        transferUserInfo(userInfo)
    }
}

#if canImport(WatchConnectivity)
/// Production transport adapter. WCSession itself can't conform directly
/// because activationState exposes the WCSessionActivationState enum which
/// is platform-gated; the adapter normalizes the surface.
final class LiveWCSessionTransport: WCSessionTransport, @unchecked Sendable {
    static let shared = LiveWCSessionTransport()
    private init() {}

    var isActivated: Bool { WCSession.default.activationState == .activated }
    var isReachable: Bool { WCSession.default.isReachable }
    var hasCounterpart: Bool {
        #if os(watchOS)
        return WCSession.default.isCompanionAppInstalled
        #else
        return WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
        #endif
    }
    func sendMessage(_ message: [String: Any],
                     replyHandler: (([String: Any]) -> Void)?,
                     errorHandler: ((Error) -> Void)?) {
        WCSession.default.sendMessage(message, replyHandler: replyHandler, errorHandler: errorHandler)
    }
    func transferUserInfo(_ userInfo: [String: Any]) {
        _ = WCSession.default.transferUserInfo(userInfo)
    }
    func updateApplicationContext(_ context: [String: Any]) throws {
        try WCSession.default.updateApplicationContext(context)
    }
    func transferFile(_ url: URL, metadata: [String: Any]?) {
        _ = WCSession.default.transferFile(url, metadata: metadata)
    }
    func transferLatestUserInfo(_ userInfo: [String: Any], replacingKey: String) {
        for transfer in WCSession.default.outstandingUserInfoTransfers
        where transfer.userInfo[replacingKey] != nil {
            transfer.cancel()
        }
        _ = WCSession.default.transferUserInfo(userInfo)
    }
}
#endif

/// Direct-sync data that arrived from the peer. The payloads are encoded
/// with `SyncCodec`; the sync coordinators decode and apply them.
enum SyncDelivery: Sendable {
    /// The iPhone's latest snapshot, for the Watch.
    case snapshot(Data)
    /// The iPhone's longer workout history, for the Watch.
    case history(Data)
    /// The Watch's unconfirmed changes, for the iPhone.
    case envelope(Data)
    /// The Watch asked for a fresh snapshot.
    case snapshotRequested
    /// The WatchConnectivity session finished activating. Sends made before
    /// that were dropped, so each side sends again (snapshot and history
    /// from the iPhone, unconfirmed changes and a snapshot request from the
    /// Watch).
    case sessionActivated
}

/// Keys and file names the direct sync uses over WatchConnectivity.
enum SyncWire {
    static let snapshotKey = "sync.snapshot"
    static let envelopeKey = "sync.envelope"
    static let requestKey = "sync.request"
    static let fileKindKey = "sync.kind"
    static let snapshotKind = "snapshot"
    static let historyKind = "history"
}

/// Ids of recently delivered events, so an event sent both live and queued
/// reaches the app once. Bounded: the oldest ids fall off.
struct RecentEventIDs: Sendable, Equatable {
    let capacity: Int
    private(set) var ids: [String] = []

    init(capacity: Int = 64) {
        self.capacity = max(1, capacity)
    }

    /// True (and remembered) the first time `id` is seen; false for a repeat.
    mutating func insert(_ id: String) -> Bool {
        guard !ids.contains(id) else { return false }
        ids.append(id)
        if ids.count > capacity { ids.removeFirst(ids.count - capacity) }
        return true
    }
}

/// Phone↔watch real-time bridge. Two-way: phone pushes profile/state to the
/// watch on demand; watch pushes session events back as soon as they happen.
///
/// Battery posture: live event messages go only when both apps are
/// reachable, with no retries. The persisted rows travel separately through
/// the direct sync payloads below (queued snapshot, history and change
/// transfers that WatchConnectivity delivers later). The live events exist
/// for *real-time* signaling (workout started, fast ended, water logged) so
/// the other device's UI updates within seconds.
///
/// Message shape is JSON. `send` uses `sendMessage` for live hints only;
/// `sendGuaranteed` (workout start and end) also queues the event with
/// `transferUserInfo`, which WatchConnectivity delivers later even when the
/// peer was unreachable. Each guaranteed event carries an `eventID`, and the
/// receiver delivers an id once, so the live and queued copies count once.
final class WatchConnectivityService: NSObject, @unchecked Sendable {
    static let shared = WatchConnectivityService()

    /// Most recently received event from the peer. UI can observe via
    /// `lastEventStream` (an AsyncStream) so SwiftUI views can react.
    private var continuation: AsyncStream<WatchConnectivityEvent>.Continuation?
    /// Public stream — views subscribe with `for await event in lastEventStream`.
    let lastEventStream: AsyncStream<WatchConnectivityEvent>

    /// Direct-sync payloads from the peer. Only the sync coordinators read
    /// it, and only while direct sync is on.
    let syncStream: AsyncStream<SyncDelivery>
    private var syncContinuation: AsyncStream<SyncDelivery>.Continuation?

    private let logger = Logger.wc
    /// Guards `recentEventIDs`; WCSession calls the delegate on its own queue.
    private let receiveLock = NSLock()
    private var recentEventIDs = RecentEventIDs()
    static let eventIDKey = "eventID"

    /// Replaced by tests via `setTransportForTesting` to inject a fake.
    /// Production reads `LiveWCSessionTransport.shared` lazily so unit tests
    /// can swap it before the first send().
    private var transportOverride: WCSessionTransport?
    private var transport: WCSessionTransport? {
        if let transportOverride { return transportOverride }
        #if canImport(WatchConnectivity)
        return LiveWCSessionTransport.shared
        #else
        return nil
        #endif
    }

    #if DEBUG
    func setTransportForTesting(_ transport: WCSessionTransport?) {
        self.transportOverride = transport
    }

    /// Push an event directly into the lastEventStream as if it had been
    /// received via WCSession. Lets tests verify the consumer chain
    /// without a live peer.
    func injectIncomingEventForTesting(_ event: WatchConnectivityEvent) {
        continuation?.yield(event)
    }

    /// Runs a received dictionary through the same decode and duplicate
    /// check as WCSession deliveries. Returns whether it was delivered.
    @discardableResult
    func receiveForTesting(_ message: [String: Any]) -> Bool {
        receive(message, via: "test")
    }
    #endif

    override init() {
        var localContinuation: AsyncStream<WatchConnectivityEvent>.Continuation!
        self.lastEventStream = AsyncStream { continuation in
            localContinuation = continuation
        }
        var localSyncContinuation: AsyncStream<SyncDelivery>.Continuation!
        self.syncStream = AsyncStream(bufferingPolicy: .bufferingNewest(16)) { continuation in
            localSyncContinuation = continuation
        }
        super.init()
        self.continuation = localContinuation
        self.syncContinuation = localSyncContinuation
        activateIfPossible()
    }

    /// Activates the WCSession singleton if the platform supports it. Safe to
    /// call multiple times (subsequent calls no-op).
    func activateIfPossible() {
        #if canImport(WatchConnectivity)
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.activationState == .notActivated {
            session.delegate = self
            session.activate()
        }
        #endif
    }

    /// Send a live event to the peer. Drops silently if the peer isn't
    /// reachable; the direct sync carries the underlying rows on its own.
    func send(_ event: WatchConnectivityEvent) {
        guard let transport else { return }
        guard transport.isActivated else { return }
        guard transport.isReachable else {
            logger.info("Peer unreachable; skipping event \(event.kind.rawValue, privacy: .public)")
            return
        }
        do {
            let payload = try JSONEncoder().encode(event)
            guard let dict = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return }
            transport.sendMessage(dict, replyHandler: nil) { [weak self] error in
                self?.logger.warning("sendMessage error: \(error.localizedDescription, privacy: .public)")
            }
        } catch {
            logger.warning("Encoding event failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Sends an event that must arrive: live through `sendMessage` when the
    /// peer is reachable, and always queued through `transferUserInfo`, which
    /// WatchConnectivity delivers later (also after the peer app launches).
    /// Both copies carry one `eventID`, so the receiver delivers it once.
    /// Dropped only when the session is not activated (logged).
    func sendGuaranteed(_ event: WatchConnectivityEvent) {
        guard let transport else { return }
        guard transport.isActivated else {
            logger.info("Session not activated; event \(event.kind.rawValue, privacy: .public) not sent")
            return
        }
        var payload = event.payload
        if payload[Self.eventIDKey] == nil { payload[Self.eventIDKey] = UUID().uuidString }
        let tagged = WatchConnectivityEvent(kind: event.kind, payload: payload, timestamp: event.timestamp)
        do {
            let data = try JSONEncoder().encode(tagged)
            guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            if transport.isReachable {
                transport.sendMessage(dict, replyHandler: nil) { [weak self] error in
                    self?.logger.info("Live copy not delivered, queued copy follows: \(error.localizedDescription, privacy: .public)")
                }
            }
            transport.transferUserInfo(dict)
        } catch {
            logger.warning("Encoding event failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Direct sync

    /// Independent of the app context so a cheer never overwrites a workout snapshot.
    @discardableResult
    func sendPartner(_ data: Data, key: String) -> Bool {
        guard let transport, transport.isActivated, transport.hasCounterpart else { return false }
        let payload: [String: Any] = [key: data]
        if key == PartnerGlance.key {
            transport.transferLatestUserInfo(payload, replacingKey: key)
        } else {
            transport.transferUserInfo(payload)
        }
        if transport.isReachable {
            transport.sendMessage(payload, replyHandler: nil) { [logger] _ in
                logger.info("Partner message queued for later delivery")
            }
        }
        return true
    }

    /// iPhone: publishes the latest snapshot for the Watch. A snapshot over
    /// the budget goes as a file instead, since the application context
    /// is meant for small payloads.
    func sendSnapshot(_ data: Data) {
        guard let transport, transport.isActivated, transport.hasCounterpart else { return }
        if data.count <= SyncProtocol.snapshotByteBudget {
            do {
                try transport.updateApplicationContext([SyncWire.snapshotKey: data])
                return
            } catch {
                logger.warning("Snapshot context update failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        sendSyncFile(data, kind: SyncWire.snapshotKind)
    }

    /// iPhone: sends the longer history to the Watch as a file.
    func sendHistory(_ data: Data) {
        sendSyncFile(data, kind: SyncWire.historyKind)
    }

    /// Watch: queues its unconfirmed changes for the iPhone, replacing any
    /// earlier copy still waiting, and sends them now too when the iPhone
    /// is reachable.
    func sendEnvelope(_ data: Data) {
        guard let transport, transport.isActivated else { return }
        let payload: [String: Any] = [SyncWire.envelopeKey: data]
        transport.transferLatestUserInfo(payload, replacingKey: SyncWire.envelopeKey)
        if transport.isReachable {
            transport.sendMessage(payload, replyHandler: nil) { [logger] error in
                logger.info("Live change send failed, the queued copy follows: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Watch: asks the iPhone for a fresh snapshot when it is reachable.
    func requestSnapshot() {
        guard let transport, transport.isActivated, transport.isReachable else { return }
        transport.sendMessage([SyncWire.requestKey: true], replyHandler: nil, errorHandler: nil)
    }

    private func sendSyncFile(_ data: Data, kind: String) {
        guard let transport, transport.isActivated, transport.hasCounterpart else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sync-\(kind)-\(UUID().uuidString).bin")
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            logger.error("Sync file not written: \(error.localizedDescription, privacy: .public)")
            return
        }
        transport.transferFile(url, metadata: [SyncWire.fileKindKey: kind])
    }

    /// Tells the sync coordinators the session is ready, so what they sent
    /// before activation (and was dropped) goes again.
    func noteSessionActivated() {
        #if os(iOS)
        Task { @MainActor in PartnerStore.shared.resendWatch() }
        #endif
        syncContinuation?.yield(.sessionActivated)
    }

    /// Routes a direct-sync dictionary to `syncStream`. Returns false when
    /// the dictionary is not a sync payload.
    @discardableResult
    func receiveSync(_ dictionary: [String: Any]) -> Bool {
        #if os(watchOS)
        if let data = dictionary[PartnerGlance.key] as? Data, let next = PartnerGlance.decode(data) {
            Task { @MainActor in
                let previous = PartnerGlance.decode(UserDefaults.standard.data(forKey: PartnerGlance.key))
                if next.stamp > (previous?.stamp ?? .distantPast) {
                    UserDefaults.standard.set(data, forKey: PartnerGlance.key)
                }
            }
            return true
        }
        #elseif os(iOS)
        if let data = dictionary[PartnerGlance.fiveKey] as? Data {
            Task { @MainActor in PartnerStore.shared.receiveFive(data) }
            return true
        }
        #endif
        if let data = dictionary[SyncWire.envelopeKey] as? Data {
            syncContinuation?.yield(.envelope(data))
        } else if let data = dictionary[SyncWire.snapshotKey] as? Data {
            syncContinuation?.yield(.snapshot(data))
        } else if dictionary[SyncWire.requestKey] != nil {
            syncContinuation?.yield(.snapshotRequested)
        } else {
            return false
        }
        return true
    }

    /// Routes a received sync file. The file is read before returning,
    /// because WatchConnectivity removes it once the delegate call ends.
    func receiveSyncFile(at url: URL, metadata: [String: Any]?) {
        guard let kind = metadata?[SyncWire.fileKindKey] as? String else { return }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            logger.error("Sync file not read: \(error.localizedDescription, privacy: .public)")
            return
        }
        switch kind {
        case SyncWire.snapshotKind: syncContinuation?.yield(.snapshot(data))
        case SyncWire.historyKind: syncContinuation?.yield(.history(data))
        default: logger.warning("Unknown sync file kind \(kind, privacy: .public)")
        }
    }

    /// Decodes a received dictionary and yields it unless its `eventID` was
    /// already delivered. Returns whether the event was delivered.
    @discardableResult
    private func receive(_ message: [String: Any], via channel: String) -> Bool {
        let event: WatchConnectivityEvent
        do {
            let data = try JSONSerialization.data(withJSONObject: message)
            event = try JSONDecoder().decode(WatchConnectivityEvent.self, from: data)
        } catch {
            logger.warning("\(channel, privacy: .public) decode failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        if let id = event.payload[Self.eventIDKey] {
            receiveLock.lock()
            let isNew = recentEventIDs.insert(id)
            receiveLock.unlock()
            guard isNew else {
                logger.info("Dropped duplicate event \(event.kind.rawValue, privacy: .public)")
                return false
            }
        }
        continuation?.yield(event)
        logger.info("Received event \(event.kind.rawValue, privacy: .public) via \(channel, privacy: .public)")
        return true
    }
}

#if canImport(WatchConnectivity)
extension WatchConnectivityService: WCSessionDelegate {
    func session(_ session: WCSession,
                 activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        if let error {
            logger.warning("WCSession activation error: \(error.localizedDescription, privacy: .public)")
            return
        }
        logger.info("WCSession activated state=\(activationState.rawValue, privacy: .public)")
        if activationState == .activated { noteSessionActivated() }
    }

    #if os(iOS)
    /// The Watch app was installed, or the iPhone paired with a Watch: its
    /// sync data goes now instead of waiting for the next change.
    func sessionWatchStateDidChange(_ session: WCSession) {
        if session.activationState == .activated, session.isPaired, session.isWatchAppInstalled {
            noteSessionActivated()
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) {
        // iOS apps need to reactivate after a deactivate.
        WCSession.default.activate()
    }
    #endif

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if receiveSync(message) { return }
        receive(message, via: "message")
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        if receiveSync(userInfo) { return }
        receive(userInfo, via: "userInfo")
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receiveSync(applicationContext)
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        receiveSyncFile(at: file.fileURL, metadata: file.metadata)
    }

    func session(_ session: WCSession, didFinish fileTransfer: WCSessionFileTransfer, error: Error?) {
        if let error {
            logger.warning("Sync file not delivered: \(error.localizedDescription, privacy: .public)")
        }
        // MARK: - try? justified because the temporary copy is only clean-up; the system clears tmp anyway.
        try? FileManager.default.removeItem(at: fileTransfer.file.fileURL)
    }

    func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
        if let error {
            logger.warning("Queued event not delivered: \(error.localizedDescription, privacy: .public)")
        }
    }
}
#endif

/// Cross-device event payloads. Keep small and dumb — they're hints, not
/// state. The persisted SwiftData rows, carried by the direct sync, are the
/// truth.
struct WatchConnectivityEvent: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case workoutStarted
        case workoutEnded
        case waterLogged
        case fastStarted
        case fastEnded
        case learningLogged
    }

    let kind: Kind
    /// Free-form context. Caller decides keys; receiver tolerates absence.
    let payload: [String: String]
    let timestamp: Date

    init(kind: Kind, payload: [String: String] = [:], timestamp: Date = Date()) {
        self.kind = kind
        self.payload = payload
        self.timestamp = timestamp
    }
}
