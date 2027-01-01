//
//  LinkManager.swift
//  Folium
//
//  One place that owns both multiplayer transports:
//
//   * nearby  – MultipeerConnectivity, for devices on the same Wi-Fi network
//   * internet – the Folium relay in Tools/folium-relay, joined with a room code
//
//  Everything above this (emulation controllers, games list) only ever talks to
//  `LinkManager.shared`, so adding a transport never touches gameplay code.
//

import Foundation
import MultipeerConnectivity
import QuartzCore

nonisolated final class LinkManager : @unchecked Sendable {
    nonisolated enum Transport : String, Sendable {
        case nearby, internet

        var title: String {
            switch self {
            case .nearby:
                "Nearby"
            case .internet:
                "Internet"
            }
        }
    }

    nonisolated enum Role : String, Sendable {
        case host, guest

        var title: String {
            switch self {
            case .host:
                "Hosting"
            case .guest:
                "Joined"
            }
        }
    }

    nonisolated enum State : Sendable, Equatable {
        case disconnected
        case connecting
        case connected(peers: Int)

        /// Number of devices on the other end of the link.
        var peers: Int {
            if case .connected(let peers) = self {
                return peers
            }
            return 0
        }

        var isConnected: Bool {
            peers > 0
        }
    }

    nonisolated enum Event : Sendable {
        case state(State)
        case room(String?)
        case payload(Data)
        case failure(String)
    }

    static let shared: LinkManager = LinkManager()

    /// Called on the main actor. `@Sendable` so callers can hop without
    /// inheriting this type's isolation.
    nonisolated(unsafe) var onEvent: (@Sendable (Event) -> Void)? = nil

    nonisolated(unsafe) private(set) var transport: Transport? = nil
    nonisolated(unsafe) private(set) var role: Role? = nil
    nonisolated(unsafe) private(set) var state: State = .disconnected
    nonisolated(unsafe) private(set) var room: String? = nil

    /// The MultipeerConnectivity session owned by GamesController, when in use.
    nonisolated(unsafe) weak var session: MCSession? = nil

    private let relay: RelayClient = RelayClient()
    private let frameLock: NSLock = NSLock()
    private var lastFrameAt: CFTimeInterval = 0
    private var isFrameInFlight: Bool = false

    private nonisolated init() {
        relay.onEvent = { [weak self] event in
            self?.handle(relayEvent: event)
        }
    }

    // MARK: Status

    /// True when there is somewhere to send. The nearby session counts even if
    /// the menu was never used, multiplayer should not need a switch turned on.
    var isConnected: Bool {
        if state.isConnected {
            return true
        }
        
        return !(session?.connectedPeers.isEmpty ?? true)
    }

    /// Frames are what saturate a link, so they are rate limited per transport.
    /// Everything else (button, stick and touch updates) is sent immediately.
    var frameInterval: TimeInterval {
        switch transport {
        case .internet:
            1.0 / 12.0
        case .nearby:
            1.0 / 30.0
        case nil:
            1.0 / 30.0
        }
    }

    var statusDescription: String {
        switch state {
        case .disconnected:
            "Not connected"
        case .connecting:
            "Connecting…"
        case .connected(let peers):
            if let transport, let role {
                return "\(role.title) · \(transport.title) · \(peers) \(peers == 1 ? "player" : "players")"
            }
            return "Connected · \(peers) \(peers == 1 ? "player" : "players")"
        }
    }

    // MARK: Nearby (MultipeerConnectivity)

    func attach(session: MCSession) {
        self.session = session
    }

    /// Called when the nearby host/guest toggles are used. The actual browsing
    /// and advertising stays in GamesController, which owns the peer objects.
    func beginNearby(as role: Role) {
        onMain { [weak self] in
            guard let self else {
                return
            }

            self.transport = .nearby
            self.role = role
            self.room = nil
            self.state = .connecting
            self.onEvent?(.room(nil))
            self.onEvent?(.state(self.state))
        }
    }

    /// Called from the MultipeerConnectivity delegate whenever peers appear or go.
    func updateNearby(peers: Int) {
        onMain { [weak self] in
            guard let self, self.transport == .nearby else {
                return
            }

            let state: State = peers > 0 ? .connected(peers: peers) : .connecting
            guard state != self.state else {
                return
            }

            self.state = state
            self.onEvent?(.state(state))
        }
    }

    // MARK: Internet (relay)

    func beginHosting(overInternetAt address: RelayAddress) {
        RelayAddress.stored = address

        onMain { [weak self] in
            guard let self else {
                return
            }

            self.transport = .internet
            self.role = .host
            self.room = nil
            self.state = .connecting
            self.onEvent?(.room(nil))
            self.onEvent?(.state(self.state))
        }

        relay.connect(to: address)
        relay.host()
    }

    func beginJoining(overInternetAt address: RelayAddress, room: String) {
        RelayAddress.stored = address

        onMain { [weak self] in
            guard let self else {
                return
            }

            self.transport = .internet
            self.role = .guest
            self.room = room
            self.state = .connecting
            self.onEvent?(.room(room))
            self.onEvent?(.state(self.state))
        }

        relay.connect(to: address)
        relay.join(room: room)
    }

    func leave() {
        relay.leave()
        relay.disconnect()

        onMain { [weak self] in
            guard let self else {
                return
            }

            self.transport = nil
            self.role = nil
            self.room = nil
            self.state = .disconnected

            self.frameLock.lock()
            self.isFrameInFlight = false
            self.lastFrameAt = 0
            self.frameLock.unlock()

            self.onEvent?(.room(nil))
            self.onEvent?(.state(.disconnected))
        }
    }

    // MARK: Sending

    /// Input and control packets, sent as soon as they are produced.
    func send(_ data: Data) {
        transmit(data)
    }

    /// Screen updates. Dropped when the previous frame has not gone out yet or
    /// when the frame budget for this transport is used up, because a stale
    /// frame is worse than no frame at all.
    func sendFrame(_ data: Data) {
        guard isConnected, reserveFrameSlot() else {
            return
        }

        transmit(data) { [weak self] in
            self?.releaseFrameSlot()
        }
    }

    private func transmit(_ data: Data, completion: (() -> Void)? = nil) {
        switch transport {
        case .internet:
            relay.send(payload: data)
            completion?()
        case .nearby, nil:
            guard let session, !session.connectedPeers.isEmpty else {
                completion?()
                return
            }

            do {
                try session.send(data, toPeers: session.connectedPeers, with: .reliable)
            } catch {
                print(#file, #function, #line, error, error.localizedDescription)
            }
            completion?()
        }
    }

    private func reserveFrameSlot() -> Bool {
        frameLock.lock()
        defer {
            frameLock.unlock()
        }

        let now: CFTimeInterval = CACurrentMediaTime()
        guard !isFrameInFlight, now - lastFrameAt >= frameInterval else {
            return false
        }

        lastFrameAt = now
        isFrameInFlight = true
        return true
    }

    private func releaseFrameSlot() {
        frameLock.lock()
        isFrameInFlight = false
        frameLock.unlock()
    }

    // MARK: Incoming

    /// Called by GamesController's MultipeerConnectivity delegate.
    func received(_ data: Data) {
        publish(.payload(data))
    }

    // MARK: Internals

    private nonisolated func handle(relayEvent event: RelayClient.Event) {
        switch event {
        case .opened:
            break
        case .hosted(let room):
            onMain { [weak self] in
                guard let self else {
                    return
                }

                self.room = room
                self.state = .connected(peers: 1)
                self.onEvent?(.room(room))
                self.onEvent?(.state(self.state))
            }
        case .joined(let room, let peers):
            onMain { [weak self] in
                guard let self else {
                    return
                }

                self.room = room
                self.state = .connected(peers: peers)
                self.onEvent?(.room(room))
                self.onEvent?(.state(self.state))
            }
        case .peers(let peers):
            onMain { [weak self] in
                guard let self else {
                    return
                }

                let state: State = peers > 0 ? .connected(peers: peers) : .connecting
                guard state != self.state else {
                    return
                }

                self.state = state
                self.onEvent?(.state(state))
            }
        case .payload(let data):
            publish(.payload(data))
        case .failed(let message):
            onMain { [weak self] in
                guard let self else {
                    return
                }

                self.state = .disconnected
                self.onEvent?(.failure(message))
                self.onEvent?(.state(.disconnected))
            }
        case .closed:
            onMain { [weak self] in
                guard let self, self.state != .disconnected else {
                    return
                }

                self.state = .disconnected
                self.onEvent?(.state(.disconnected))
            }
        }
    }

    private nonisolated func publish(_ event: Event) {
        onMain { [weak self] in
            self?.onEvent?(event)
        }
    }

    private nonisolated func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}
