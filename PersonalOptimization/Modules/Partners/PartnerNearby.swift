import Foundation
import Network

/// Bonjour only advertises a pair-specific opaque service. Streams carry
/// length-prefixed authenticated ciphertext, never invitation keys or names.
@MainActor
final class PartnerNearby {
    nonisolated static let limit = 8 * 1024 * 1024
    private static let type = "_trainpair._tcp"
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var reconnect: Task<Void, Never>?
    private var service: String?
    private var hosting = false
    private var last: Data?
    private var ready = false
    private var handshake: Task<Void, Never>?
    var receive: (Data) -> Bool = { _ in false }
    var changed: (String) -> Void = { _ in }

    private static var parameters: NWParameters {
        let p = NWParameters.tcp
        p.includePeerToPeer = true
        return p
    }

    func stop() {
        service = nil
        handshake?.cancel()
        reconnect?.cancel()
        connection?.cancel()
        browser?.cancel()
        listener?.cancel()
        connection = nil
        listener = nil
        browser = nil
        last = nil
        ready = false
    }

    func publish(_ data: Data, to name: String, host: Bool) throws {
        if name == service {
            last = data
            if ready, let connection { send(data, using: connection) }
            return
        }
        stop()
        hosting = host
        service = name
        last = data
        changed("Looking nearby")
        if host {
            let server = try NWListener(using: Self.parameters)
            server.service = NWListener.Service(name: name, type: Self.type)
            server.newConnectionHandler = { [weak self] incoming in
                Task { @MainActor in
                    guard let self, self.service == name, self.connection == nil else { incoming.cancel(); return }
                    self.attach(incoming)
                }
            }
            server.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed, .waiting:
                    Task { @MainActor in self?.unavailable(name) }
                default: break
                }
            }
            listener = server
            server.start(queue: .main)
        } else {
            let search = NWBrowser(for: .bonjour(type: Self.type, domain: nil), using: Self.parameters)
            search.browseResultsChangedHandler = { [weak self] results, _ in
                for result in results {
                    if case let .service(title, _, _, _) = result.endpoint, name == title {
                        Task { @MainActor in
                            guard let self, self.service == name, self.connection == nil else { return }
                            self.attach(NWConnection(to: result.endpoint, using: Self.parameters))
                        }
                        break
                    }
                }
            }
            search.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed, .waiting:
                    Task { @MainActor in self?.unavailable(name) }
                default: break
                }
            }
            browser = search
            search.start(queue: .main)
        }
    }

    private func unavailable(_ name: String) {
        guard service == name else { return }
        changed("Check Local Network access")
    }

    private func attach(_ channel: NWConnection) {
        connection = channel
        channel.stateUpdateHandler = { [weak self, weak channel] state in
            Task { @MainActor in
                guard let self, let channel, self.connection === channel else { return }
                switch state {
                case .ready:
                    self.ready = true
                    self.changed("Verifying partner")
                    self.handshake = Task { [weak self, weak channel] in
                        do { try await Task.sleep(for: .seconds(20)) } catch { return }
                        if let channel { self?.lost(channel) }
                    }
                    if let data = self.last { self.send(data, using: channel) }
                    self.read(channel)
                case .failed, .cancelled, .waiting: self.lost(channel)
                default: break
                }
            }
        }
        channel.start(queue: .main)
    }

    private func lost(_ channel: NWConnection) {
        guard channel === connection else { return }
        connection = nil
        handshake?.cancel()
        ready = false
        channel.cancel()
        changed("Looking nearby")
        guard !hosting, let name = service else { return }
        reconnect?.cancel()
        reconnect = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(3))
                guard let self, self.service == name, self.connection == nil, let data = self.last else { return }
                self.stop()
                try self.publish(data, to: name, host: false)
            } catch is CancellationError {} catch { self?.changed("Reconnect from Sharing") }
        }
    }

    private func send(_ data: Data, using channel: NWConnection) {
        var count = UInt32(data.count).bigEndian
        let frame = withUnsafeBytes(of: &count) { Data($0) } + data
        channel.send(content: frame, completion: .contentProcessed { [weak self, weak channel] error in
            if error != nil {
                Task { @MainActor in if let channel { self?.lost(channel) } }
            }
        })
    }

    private func read(_ channel: NWConnection, bodyLength: Int? = nil) {
        let size = bodyLength ?? 4
        channel.receive(minimumIncompleteLength: size, maximumLength: size) { [weak self, weak channel] data, _, ended, error in
            Task { @MainActor in
                guard let self, let channel, self.connection === channel else { return }
                guard error == nil, let data, data.count == size else { self.lost(channel); return }
                if bodyLength != nil {
                    guard self.receive(data) else { self.lost(channel); return }
                    self.handshake?.cancel()
                    self.changed("Connected nearby")
                    if ended { self.lost(channel) }
                    else if channel === self.connection { self.read(channel) }
                } else {
                    let length = data.reduce(0) { $0 * 256 + Int($1) }
                    guard (28...Self.limit).contains(length), !ended else { self.lost(channel); return }
                    self.read(channel, bodyLength: length)
                }
            }
        }
    }
}
