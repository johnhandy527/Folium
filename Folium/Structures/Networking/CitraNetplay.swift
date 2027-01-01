//
//  CitraNetplay.swift
//  Folium
//
//  Citra style network rooms ("link play") for the Nintendo 3DS core.
//
//  A 3DS local play session is emulated by `nwm::UDS`, and Cytrus' UDS implementation exchanges its
//  WiFi packets through `Network::RoomMember`. Putting every player in the same room therefore makes
//  local play work over the internet, with no screen streaming involved: each device runs the game
//  itself and only the emulated wireless traffic is forwarded.
//
//  Two things are needed for that, both from `Tools/cytrus-netplay/netplay.patch`:
//
//  1. Bridge functions to create, join and leave a room, which this file wraps.
//  2. The room browser, which talks to the same Web API the core announces rooms to. The configured
//     `cytrus.webAPIURL` is used both here (`GET /lobby`) and by the core (`POST /lobby`), so both
//     halves always agree on where the lobby lives.
//
//  Because the bridge functions only exist once the patch is applied, everything in this file is
//  behind the `CYTRUS_NETPLAY` compilation condition. See CITRA_NETPLAY.md.
//

#if CYTRUS_NETPLAY
import Cytrus
import Foundation

extension Notification.Name {
    /// Posted when the core reports a new room state, from whichever thread it happens on.
    static let citraNetplayStateDidChange = Notification.Name("citraNetplayStateDidChange")
    /// Posted by `CitraNetplay` once its cached state has been refreshed.
    static let citraNetplayDidChange = Notification.Name("citraNetplayDidChange")
}

/// Receives the core's state callbacks. A C function pointer cannot capture, so the message travels
/// as a notification and `CitraNetplay` picks it up on the main queue.
private func citraNetplayStateChanged(_ context: UnsafeMutableRawPointer?,
                                      _ state: Int32,
                                      _ message: UnsafePointer<CChar>?) {
    let text = message.map { String(cString: $0) } ?? ""

    NotificationCenter.default.post(name: .citraNetplayStateDidChange,
                                    object: nil,
                                    userInfo: ["state": state, "message": text])
}

/// Room as listed by the Web API's `GET /lobby`. Everything but the address and the name is optional
/// so that a lobby which only implements part of the schema still works.
struct CitraNetplayRoom : Decodable, Identifiable, Hashable {
    struct Player : Decodable, Hashable {
        let nickname: String
        let gameName: String?
        let gameId: UInt64?
    }

    let address: String
    let name: String
    let description: String?
    let owner: String?
    let port: UInt16
    let preferredGameName: String?
    let maxPlayers: Int?
    let hasPassword: Bool?
    let players: [Player]?

    var id: String {
        "\(address):\(port)-\(name)"
    }

    var playerCount: Int {
        players?.count ?? 0
    }

    var subtitle: String {
        var components: [String] = []

        if let description, !description.isEmpty {
            components.append(description)
        }

        if let preferredGameName, !preferredGameName.isEmpty {
            components.append(preferredGameName)
        }

        if let maxPlayers {
            components.append("\(playerCount)/\(maxPlayers)")
        } else {
            components.append("\(playerCount) playing")
        }

        if hasPassword == true {
            components.append("password")
        }

        return components.joined(separator: " · ")
    }
}

private struct CitraNetplayRoomList : Decodable {
    let rooms: [CitraNetplayRoom]
}

/// Owns the room this device is in. Rooms belong to the running game: the core initialises its
/// network when a game is loaded, so hosting and joining only work while one is open.
@MainActor
final class CitraNetplay {
    static let shared: CitraNetplay = CitraNetplay()

    enum State : Int32 {
        case idle = 0
        case hosting = 1
        case joining = 2
        case joined = 3
        case error = 4
    }

    /// Default port, keep in sync with `DefaultRoomPort` in the Cytrus core.
    static let defaultPort: UInt16 = 24872

    enum RemoteError : LocalizedError {
        case noWebAPIURL
        case invalidWebAPIURL(String)
        case lobby(String)

        var errorDescription: String? {
            switch self {
            case .noWebAPIURL:
                "Set the Web API URL in Settings → Nintendo 3DS → Web/API first"
            case .invalidWebAPIURL(let value):
                "\"\(value)\" is not a valid Web API URL"
            case .lobby(let message):
                message
            }
        }
    }

    private weak var system: CytrusSystem?

    private(set) var state: State = .idle
    private(set) var roomName: String = ""
    private(set) var roomPort: UInt16 = CitraNetplay.defaultPort
    private(set) var players: [String] = []
    private(set) var status: String = ""

    /// Whether the room this device is in was created here.
    private(set) var isHostingRoom: Bool = false

    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(forName: .citraNetplayStateDidChange,
                                                          object: nil,
                                                          queue: .main) { [weak self] notification in
            Task { @MainActor in
                self?.handleStateChange(notification: notification)
            }
        }
    }

    // MARK: - Wiring

    func attach(system: CytrusSystem) {
        guard self.system !== system else {
            return
        }

        self.system = system

        // One callback for the whole process, the core only keeps the last one.
        system.netplayStateDidChange(callback: citraNetplayStateChanged)
    }

    var isActive: Bool {
        state == .hosting || state == .joining || state == .joined
    }

    var isHosting: Bool {
        isHostingRoom
    }

    /// The Web API URL from the 3DS settings, which is also where the core announces rooms.
    static var webAPIURL: URL? {
        guard let value = UserDefaults.standard.string(forKey: CytrusSettingsItems.webAPIURL.rawValue)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }

        let normalized = value.contains("://") ? value : "https://\(value)"
        return URL(string: normalized)
    }

    /// A stable nickname, so the other players recognise this device between sessions.
    static var nickname: String {
        let key = "cytrus.netplayNickname"

        if let nickname = UserDefaults.standard.string(forKey: key), !nickname.isEmpty {
            return nickname
        }

        let nickname = "Folium-\(String(format: "%04d", Int.random(in: 0...9999)))"
        UserDefaults.standard.set(nickname, forKey: key)
        return nickname
    }

    // MARK: - Hosting

    @discardableResult
    func host(name: String, description: String = "", preferredGame: String = "",
              port: UInt16 = CitraNetplay.defaultPort, password: String = "",
              maxPlayers: Int = 8) async -> Bool {
        guard let system else {
            return false
        }

        let hostname = name.isEmpty ? "\(CitraNetplay.nickname)'s room" : name

        let created = await system.createRoom(name: hostname,
                                              description: description,
                                              preferredGame: preferredGame,
                                              port: Int32(port),
                                              password: password,
                                              maxPlayers: Int32(max(2, min(maxPlayers, 32))),
                                              nickname: CitraNetplay.nickname)

        if created {
            isHostingRoom = true
            roomName = hostname
            roomPort = port
            refresh()
        } else {
            refresh()
        }

        return created
    }

    // MARK: - Joining

    @discardableResult
    func join(room: CitraNetplayRoom, password: String = "", token: String = "") async -> Bool {
        await join(address: room.address, port: room.port, password: password, token: token)
    }

    @discardableResult
    func join(address: String, port: UInt16 = CitraNetplay.defaultPort, password: String = "",
              token: String = "") async -> Bool {
        guard let system, !address.isEmpty else {
            return false
        }

        isHostingRoom = false

        let joined = await system.joinRoom(nickname: CitraNetplay.nickname,
                                           address: address,
                                           port: Int32(port),
                                           password: password,
                                           token: token)

        refresh()
        return joined
    }

    // MARK: - Leaving

    func leave() async {
        guard let system else {
            return
        }

        if isHosting {
            await system.destroyRoom()
        } else {
            await system.leaveRoom()
        }

        isHostingRoom = false
        refresh()
    }

    // MARK: - Room list

    /// Fetches the rooms the Web API currently lists. The endpoint and the schema are the ones the
    /// core announces to, so a lobby that works with Citra works here.
    static func rooms(at webAPIURL: URL) async throws -> [CitraNetplayRoom] {
        guard var components = URLComponents(url: webAPIURL, resolvingAgainstBaseURL: false) else {
            throw RemoteError.invalidWebAPIURL(webAPIURL.absoluteString)
        }

        var path = components.path

        while path.hasSuffix("/") {
            path.removeLast()
        }

        components.path = "\(path)/lobby"

        guard let url = components.url else {
            throw RemoteError.invalidWebAPIURL(webAPIURL.absoluteString)
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)

        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode != 200 {
            throw RemoteError.lobby("The lobby answered with status \(httpResponse.statusCode)")
        }

        guard !data.isEmpty else {
            return []
        }

        return try JSONDecoder().decode(CitraNetplayRoomList.self, from: data).rooms
    }

    /// Rooms listed by the lobby, using the Web API URL from the settings.
    static func rooms() async throws -> [CitraNetplayRoom] {
        guard let webAPIURL else {
            throw RemoteError.noWebAPIURL
        }

        return try await rooms(at: webAPIURL)
    }

    // MARK: - State

    func refresh() {
        guard let system else {
            return
        }

        Task { @MainActor in
            let state = State(rawValue: await system.netplayState) ?? .idle
            let roomName = await system.netplayRoomName
            let roomPort = UInt16(max(0, await system.netplayRoomPort))
            let players = await system.netplayPlayers
                .components(separatedBy: "\n")
                .filter { !$0.isEmpty }
            let status = await system.netplayStatus

            self.state = state
            self.roomName = roomName
            self.roomPort = roomPort
            self.players = players
            self.status = status

            if state == .idle {
                self.isHostingRoom = false
            }

            NotificationCenter.default.post(name: .citraNetplayDidChange, object: nil)
        }
    }

    private func handleStateChange(notification: Notification) {
        if let value = notification.userInfo?["state"] as? Int32,
           let newState = State(rawValue: value) {
            state = newState
        }

        if let message = notification.userInfo?["message"] as? String, !message.isEmpty {
            status = message
        }

        if state == .idle {
            isHostingRoom = false
        }

        refresh()
    }

    var statusDescription: String {
        switch state {
        case .idle:
            "Not in a room"
        case .hosting:
            roomName.isEmpty ? "Hosting" : "Hosting \(roomName) on port \(roomPort)"
        case .joining:
            "Joining a room"
        case .joined:
            roomName.isEmpty ? "In a room" : "In \(roomName) with \(max(players.count, 1)) player(s)"
        case .error:
            status.isEmpty ? "Room error" : status
        }
    }
}
#endif
