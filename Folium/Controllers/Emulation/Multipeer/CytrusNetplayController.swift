//
//  CytrusNetplayController.swift
//  Folium
//
//  Room browser and host form for Citra style link play on the Nintendo 3DS core. Every player runs
//  the game themselves; the rooms only carry the emulated local wireless traffic.
//

#if CYTRUS_NETPLAY
import UIKit

@MainActor
final class CytrusNetplayController : UITableViewController {
    private enum Row {
        case status
        case leave
        case host
        case joinByAddress
        case changeWebAPI
        case room(CitraNetplayRoom)
        case message(String)
    }

    private enum Section : Int, CaseIterable {
        case room
        case actions
        case rooms
    }

    private var rows: [Section : [Row]] = [:]
    private var refreshing: Bool = false
    private var lastError: String?

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        super.init(style: .insetGrouped)
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        title = "Link Play"
        navigationItem.rightBarButtonItem = .init(image: UIImage(systemName: "arrow.clockwise"),
                                                  style: .plain,
                                                  target: self,
                                                  action: #selector(refreshRooms))
        navigationItem.leftBarButtonItem = .init(systemItem: .done, primaryAction: UIAction { [weak self] action in
            self?.dismiss(animated: true)
        })

        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")

        let refreshControl: UIRefreshControl = UIRefreshControl(frame: .zero, primaryAction: UIAction { [weak self] action in
            self?.refreshRooms()
        })
        self.refreshControl = refreshControl

        // Selector based, so it is removed automatically and no deinit is needed
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(netplayDidChange),
                                               name: .citraNetplayDidChange,
                                               object: nil)

        rebuildRows()
        refreshRooms()
    }

    // MARK: - Rows

    private var netplay: CitraNetplay {
        CitraNetplay.shared
    }

    private func rebuildRows() {
        var rows: [Section : [Row]] = [:]

        if netplay.isActive {
            rows[.room] = [.status]
            rows[.actions] = [.leave]
        } else {
            rows[.actions] = [.host, .joinByAddress, .changeWebAPI]
        }

        if let lastError {
            rows[.rooms] = [.message(lastError)]
        } else if let rooms = publicRooms {
            rows[.rooms] = rooms.isEmpty ? [.message("No rooms are listed right now")] : rooms.map { .room($0) }
        } else {
            rows[.rooms] = [.message(refreshing ? "Loading rooms…" : "Pull to refresh")]
        }

        self.rows = rows
        tableView.reloadData()
    }

    private var publicRooms: [CitraNetplayRoom]?

    // MARK: - Actions

    @objc private func netplayDidChange() {
        rebuildRows()
    }

    @objc private func refreshRooms() {
        guard !refreshing else {
            return
        }

        refreshing = true

        Task { @MainActor in
            do {
                publicRooms = try await CitraNetplay.rooms()
                lastError = nil
            } catch {
                publicRooms = nil
                lastError = error.localizedDescription
            }

            refreshing = false
            refreshControl?.endRefreshing()
            rebuildRows()
        }
    }

    private func hostRoom() {
        let alertController: UIAlertController = .init(title: "Host a Room",
                                                      message: "Everyone joining has to run the same game.",
                                                      preferredStyle: .alert)

        alertController.addTextField { textField in
            textField.placeholder = "Room name"
            textField.text = "\(CitraNetplay.nickname)'s room"
        }

        alertController.addTextField { textField in
            textField.placeholder = "Game (optional)"
        }

        alertController.addTextField { textField in
            textField.placeholder = "Port, \(CitraNetplay.defaultPort) by default"
            textField.keyboardType = .numberPad
        }

        alertController.addTextField { textField in
            textField.placeholder = "Password (optional)"
            textField.isSecureTextEntry = true
        }

        alertController.addAction(.init(title: "Cancel", style: .cancel))
        alertController.addAction(.init(title: "Host", style: .default) { [weak self] action in
            guard let self, let textFields = alertController.textFields else {
                return
            }

            let name = textFields[0].text ?? ""
            let game = textFields[1].text ?? ""
            let port = UInt16(textFields[2].text ?? "") ?? CitraNetplay.defaultPort
            let password = textFields[3].text ?? ""

            Task { @MainActor in
                await CitraNetplay.shared.host(name: name,
                                               preferredGame: game,
                                               port: port,
                                               password: password)

                self.rebuildRows()
            }
        })

        present(alertController, animated: true)
    }

    private func joinRoom(at indexPath: IndexPath) {
        guard let row = rows[Section.rooms]?[indexPath.row], case .room(let room) = row else {
            return
        }

        guard room.hasPassword == true else {
            Task { @MainActor in
                await CitraNetplay.shared.join(room: room)
                self.rebuildRows()
            }

            return
        }

        let alertController: UIAlertController = .init(title: room.name,
                                                      message: "This room has a password",
                                                      preferredStyle: .alert)
        alertController.addTextField { textField in
            textField.placeholder = "Password"
            textField.isSecureTextEntry = true
        }
        alertController.addAction(.init(title: "Cancel", style: .cancel))
        alertController.addAction(.init(title: "Join", style: .default) { [weak self] action in
            let password = alertController.textFields?.first?.text ?? ""

            Task { @MainActor in
                await CitraNetplay.shared.join(room: room, password: password)
                self?.rebuildRows()
            }
        })
        present(alertController, animated: true)
    }

    private func joinByAddress() {
        let alertController: UIAlertController = .init(title: "Join by Address",
                                                      message: "Use the host's IP address and port",
                                                      preferredStyle: .alert)

        alertController.addTextField { textField in
            textField.placeholder = "IP address"
            textField.keyboardType = .numbersAndPunctuation
        }

        alertController.addTextField { textField in
            textField.placeholder = "Port, \(CitraNetplay.defaultPort) by default"
            textField.keyboardType = .numberPad
        }

        alertController.addTextField { textField in
            textField.placeholder = "Password (optional)"
            textField.isSecureTextEntry = true
        }

        alertController.addAction(.init(title: "Cancel", style: .cancel))
        alertController.addAction(.init(title: "Join", style: .default) { [weak self] action in
            guard let self, let textFields = alertController.textFields else {
                return
            }

            let address = textFields[0].text ?? ""
            let port = UInt16(textFields[1].text ?? "") ?? CitraNetplay.defaultPort
            let password = textFields[2].text ?? ""

            Task { @MainActor in
                await CitraNetplay.shared.join(address: address, port: port, password: password)
                self.rebuildRows()
            }
        })

        present(alertController, animated: true)
    }

    private func changeWebAPI() {
        let alertController: UIAlertController = .init(title: "Web API URL",
                                                      message: "The lobby rooms are listed from. Rooms are announced to the same address.",
                                                      preferredStyle: .alert)
        alertController.addTextField { textField in
            textField.placeholder = "https://example.com"
            textField.text = CitraNetplay.webAPIURL?.absoluteString
            textField.keyboardType = .URL
            textField.autocapitalizationType = .none
            textField.autocorrectionType = .no
        }
        alertController.addAction(.init(title: "Cancel", style: .cancel))
        alertController.addAction(.init(title: "Save", style: .default) { [weak self] action in
            guard let value = alertController.textFields?.first?.text else {
                return
            }

            UserDefaults.standard.set(value, forKey: CytrusSettingsItems.webAPIURL.rawValue)
            self?.refreshRooms()
        })
        present(alertController, animated: true)
    }

    // MARK: - Table

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.filter { !(rows[$0] ?? []).isEmpty }.count
    }

    private func section(at index: Int) -> Section {
        Section.allCases.filter { !(rows[$0] ?? []).isEmpty }[index]
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows[self.section(at: section)]?.count ?? 0
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch self.section(at: section) {
        case .room:
            "Current Room"
        case .actions:
            nil
        case .rooms:
            "Public Rooms"
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch self.section(at: section) {
        case .room:
            netplay.statusDescription
        case .actions:
            "Local wireless traffic is forwarded through the room, so every player has to run the same game. The host's port has to be reachable from the internet."
        case .rooms:
            CitraNetplay.webAPIURL == nil ? "No Web API URL is set, rooms cannot be listed." : nil
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell: UITableViewCell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)

        var configuration: UIListContentConfiguration = .subtitleCell()
        configuration.textProperties.numberOfLines = 1
        configuration.secondaryTextProperties.numberOfLines = 2

        guard let row = rows[section(at: indexPath.section)]?[indexPath.row] else {
            return cell
        }

        switch row {
        case .status:
            configuration.text = netplay.roomName.isEmpty ? netplay.statusDescription : netplay.roomName
            configuration.secondaryText = netplay.players.isEmpty
                ? netplay.status : netplay.players.joined(separator: ", ")
            configuration.image = UIImage(systemName: netplay.isHosting ? "person.2.wave.2" : "person.2")
            cell.selectionStyle = .none
        case .leave:
            configuration.text = netplay.isHosting ? "Close Room" : "Leave Room"
            configuration.textProperties.color = .systemRed
            configuration.image = UIImage(systemName: "wifi.slash")
        case .host:
            configuration.text = "Host a Room…"
            configuration.secondaryText = "Open a room other players can join"
            configuration.image = UIImage(systemName: "wave.3.up")
        case .joinByAddress:
            configuration.text = "Join by Address…"
            configuration.secondaryText = "When the host is not listed in the lobby"
            configuration.image = UIImage(systemName: "rectangle.and.pencil.and.ellipsis")
        case .changeWebAPI:
            configuration.text = "Lobby…"
            configuration.secondaryText = CitraNetplay.webAPIURL?.absoluteString ?? "No Web API URL is set"
            configuration.image = UIImage(systemName: "server.rack")
        case .room(let room):
            configuration.text = room.name
            configuration.secondaryText = room.subtitle
            configuration.image = UIImage(systemName: room.hasPassword == true ? "lock" : "person.3")
        case .message(let message):
            configuration.text = message
            configuration.textProperties.color = .secondaryLabel
            cell.selectionStyle = .none
        }

        cell.contentConfiguration = configuration
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        guard let row = rows[section(at: indexPath.section)]?[indexPath.row] else {
            return
        }

        switch row {
        case .leave:
            Task { @MainActor in
                await self.netplay.leave()
                self.rebuildRows()
            }
        case .host:
            hostRoom()
        case .joinByAddress:
            joinByAddress()
        case .changeWebAPI:
            changeWebAPI()
        case .room:
            joinRoom(at: indexPath)
        case .status, .message:
            break
        }
    }
}
#endif
