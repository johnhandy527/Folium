//
//  RelayClient.swift
//  Folium
//
//  A TCP client for the Folium relay. Room codes and matchmaking are handled by
//  the relay; this type only has to speak the framed protocol in LinkProtocol.
//

import Foundation
import Network

nonisolated final class RelayClient : @unchecked Sendable {
    nonisolated enum Event : Sendable {
        /// The TCP connection is up, the handshake still has to happen.
        case opened
        /// The relay created a room and this device is hosting it.
        case hosted(room: String)
        /// The relay let this device into an existing room.
        case joined(room: String, peers: Int)
        /// Membership changed after joining (someone arrived or left).
        case peers(Int)
        /// Gameplay bytes from another device in the room.
        case payload(Data)
        case failed(String)
        case closed
    }

    /// Called on a private serial queue. Hop to the main actor before touching UI.
    nonisolated(unsafe) var onEvent: (@Sendable (Event) -> Void)? = nil

    private let queue: DispatchQueue = DispatchQueue(label: "com.antique.Folium.relay", qos: .userInitiated)
    private var connection: NWConnection? = nil
    private var decoder: LinkFrameDecoder = LinkFrameDecoder()
    private var isClosing: Bool = false
    /// True once the TCP connection is up, handshake messages wait until then.
    private var isReady: Bool = false
    private var pending: [LinkMessage] = []

    nonisolated init() {}

    // MARK: Lifecycle

    nonisolated func connect(to address: RelayAddress) {
        queue.async { [weak self] in
            guard let self else {
                return
            }

            self.disconnectLocked()
            self.decoder.reset()
            self.isClosing = false
            self.isReady = false
            self.pending.removeAll()

            guard let port: NWEndpoint.Port = NWEndpoint.Port(rawValue: address.port) else {
                self.emit(.failed("That relay address uses a port the system cannot use"))
                return
            }

            let parameters: NWParameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            if let options: NWProtocolTCP.Options = parameters.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
                options.noDelay = true
                options.connectionTimeout = 10
                options.enableKeepalive = true
                options.keepaliveIdle = 20
            }

            let connection: NWConnection = NWConnection(host: NWEndpoint.Host(address.host), port: port, using: parameters)
            self.connection = connection

            connection.stateUpdateHandler = { [weak self] state in
                guard let self else {
                    return
                }

                switch state {
                case .ready:
                    self.isClosing = false
                    self.isReady = true
                    self.emit(.opened)
                    self.receiveLocked()
                    self.flushPendingLocked()
                case .waiting(let error):
                    self.emit(.failed(Self.describe(error: error, address: address)))
                    connection.cancel()
                case .failed(let error):
                    self.emit(.failed(Self.describe(error: error, address: address)))
                    self.disconnectLocked()
                    self.emit(.closed)
                case .cancelled:
                    self.disconnectLocked()
                    self.emit(.closed)
                default:
                    break
                }
            }

            connection.start(queue: self.queue)
        }
    }

    nonisolated func disconnect() {
        queue.async { [weak self] in
            guard let self else {
                return
            }

            let wasConnected: Bool = self.connection != nil
            self.disconnectLocked()
            if wasConnected {
                self.emit(.closed)
            }
        }
    }

    // MARK: Matchmaking

    nonisolated func host() {
        send(LinkMessage(kind: .host))
    }

    nonisolated func join(room: String) {
        send(LinkMessage(kind: .join, room: room))
    }

    nonisolated func leave() {
        send(LinkMessage(kind: .leave))
    }

    /// Wraps gameplay bytes in a `data` message for the relay.
    nonisolated func send(payload: Data) {
        send(LinkMessage(kind: .data, payload: payload))
    }

    nonisolated func ping() {
        send(LinkMessage(kind: .ping))
    }

    // MARK: Internals

    private nonisolated func send(_ message: LinkMessage) {
        queue.async { [weak self] in
            guard let self else {
                return
            }
            self.transmitLocked(message)
        }
    }

    private nonisolated func transmitLocked(_ message: LinkMessage) {
        guard let connection, !isClosing else {
            return
        }

        // `host` and `join` are sent the moment the button is tapped, which is
        // usually before the socket finished connecting.
        guard isReady else {
            if message.kind != .data, pending.count < 8 {
                pending.append(message)
            }
            return
        }

        do {
            let body: Data = try JSONEncoder().encode(message)
            guard body.count <= LinkProtocol.maximumBodySize else {
                emit(.failed(LinkError.messageTooLarge.localizedDescription))
                return
            }

            connection.send(content: LinkProtocol.frame(body), completion: .contentProcessed { [weak self] error in
                guard let self, let error else {
                    return
                }
                self.emit(.failed(error.localizedDescription))
            })
        } catch {
            emit(.failed(error.localizedDescription))
        }
    }

    private nonisolated func receiveLocked() {
        guard let connection else {
            return
        }

        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                return
            }

            if let data, !data.isEmpty {
                do {
                    let bodies: [Data] = try self.decoder.append(data)
                    for body in bodies {
                        self.handleLocked(body: body)
                    }
                } catch {
                    self.emit(.failed(error.localizedDescription))
                    self.disconnectLocked()
                    self.emit(.closed)
                    return
                }
            }

            if let error {
                self.emit(.failed(error.localizedDescription))
                self.disconnectLocked()
                self.emit(.closed)
                return
            }

            if isComplete {
                self.disconnectLocked()
                self.emit(.closed)
                return
            }

            self.receiveLocked()
        }
    }

    private nonisolated func handleLocked(body: Data) {
        guard let message: LinkMessage = try? JSONDecoder().decode(LinkMessage.self, from: body) else {
            return
        }

        switch message.kind {
        case .hosted:
            emit(.hosted(room: message.room ?? ""))
        case .joined:
            emit(.joined(room: message.room ?? "", peers: message.peers ?? 1))
        case .peer, .left:
            emit(.peers(message.peers ?? 0))
        case .data:
            guard let payload: Data = message.payload else {
                return
            }
            emit(.payload(payload))
        case .ping:
            transmitLocked(LinkMessage(kind: .pong))
        case .pong:
            break
        case .error:
            emit(.failed(message.message ?? LinkError.roomUnavailable("The relay rejected that request").localizedDescription))
        default:
            break
        }
    }

    private nonisolated func flushPendingLocked() {
        let pending: [LinkMessage] = self.pending
        self.pending.removeAll()
        for message in pending {
            transmitLocked(message)
        }
    }

    private nonisolated func disconnectLocked() {
        isClosing = true
        isReady = false
        pending.removeAll()
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        decoder.reset()
    }

    private nonisolated func emit(_ event: Event) {
        onEvent?(event)
    }

    private nonisolated static func describe(error: NWError, address: RelayAddress) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .ECONNREFUSED:
                "No relay is listening at \(address.display)"
            case .ETIMEDOUT:
                "The relay at \(address.display) did not answer in time"
            case .ENETUNREACH, .EHOSTUNREACH:
                "The relay at \(address.display) could not be reached, check the address and your connection"
            default:
                "The link to \(address.display) failed (\(code.rawValue))"
            }
        default:
            error.localizedDescription
        }
    }
}
