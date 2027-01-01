//
//  LinkProtocol.swift
//  Folium
//
//  The wire protocol shared by the app and the relay in Tools/folium-relay.
//

import Foundation

nonisolated enum LinkError : LocalizedError {
    case invalidFrame
    case messageTooLarge
    case notConnected
    case roomUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .invalidFrame:
            "The link received a packet it could not understand"
        case .messageTooLarge:
            "The link received a packet that was too large"
        case .notConnected:
            "The link is not connected to anyone yet"
        case .roomUnavailable(let message):
            message
        }
    }
}

/// Everything that touches the wire lives here so the relay and the app can
/// never drift apart: a four byte big endian length prefix followed by a UTF-8
/// JSON body.
nonisolated enum LinkProtocol {
    /// Port the relay listens on unless it is started with a different `PORT`.
    static let defaultPort: UInt16 = 7777
    /// The largest body either side will accept, gameplay frames included.
    static let maximumBodySize: Int = 16 * 1024 * 1024
    /// How many devices a single room may hold.
    static let maximumRoomMembers: Int = 8
    /// Bytes used by the length prefix.
    static let headerLength: Int = 4

    nonisolated static func frame(_ body: Data) -> Data {
        var data: Data = Data()
        data.reserveCapacity(headerLength + body.count)

        var length: UInt32 = UInt32(body.count).bigEndian
        withUnsafeBytes(of: &length) { pointer in
            data.append(contentsOf: pointer)
        }
        data.append(body)
        return data
    }
}

/// A single relay message. `payload` is arbitrary bytes (an encoded `P2P.Packet`
/// in practice) and travels base64 encoded because `Data` is `Codable` as a
/// base64 string, which the relay simply passes along untouched.
nonisolated struct LinkMessage : Codable, Sendable {
    nonisolated enum Kind : String, Codable, Sendable {
        // Client to relay
        case host, join, data, leave, ping, pong
        // Relay to client
        case hosted, joined, peer, left, error
    }

    var kind: Kind
    var room: String? = nil
    var peers: Int? = nil
    var message: String? = nil
    var payload: Data? = nil
}

/// Incrementally splits a byte stream into complete bodies. Network.framework
/// hands over whatever happens to have arrived, so partial frames are normal.
nonisolated struct LinkFrameDecoder {
    private var buffer: Data = Data()

    nonisolated init() {}

    nonisolated mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    /// Appends newly received bytes and returns every body that is now complete.
    nonisolated mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)

        var bodies: [Data] = []
        while buffer.count >= LinkProtocol.headerLength {
            let length: Int = buffer.prefix(LinkProtocol.headerLength).reduce(0) { partial, byte in
                (partial << 8) | Int(byte)
            }

            guard length > 0, length <= LinkProtocol.maximumBodySize else {
                buffer.removeAll(keepingCapacity: true)
                throw length > LinkProtocol.maximumBodySize ? LinkError.messageTooLarge : LinkError.invalidFrame
            }

            guard buffer.count >= LinkProtocol.headerLength + length else {
                break
            }

            let start: Data.Index = buffer.startIndex + LinkProtocol.headerLength
            bodies.append(Data(buffer[start..<(start + length)]))
            buffer = Data(buffer.dropFirst(LinkProtocol.headerLength + length))
        }
        return bodies
    }
}

/// Six characters from an alphabet without the glyphs people mix up (0/O, 1/I).
nonisolated struct RoomCode {
    static let alphabet: String = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
    static let length: Int = 6

    nonisolated static func normalized(_ raw: String) -> String? {
        let candidate: String = raw.uppercased().filter { character in
            character.isLetter || character.isNumber
        }

        guard candidate.count == length else {
            return nil
        }

        guard candidate.allSatisfy({ character in alphabet.contains(character) }) else {
            return nil
        }
        return candidate
    }
}

/// `relay.example.com`, `relay.example.com:9000` and `[::1]:9000` all work.
nonisolated struct RelayAddress : Codable, Equatable, Sendable {
    let host: String
    let port: UInt16

    nonisolated init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    nonisolated init?(raw: String) {
        var value: String = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            return nil
        }

        if let range = value.range(of: "://") {
            value = String(value[range.upperBound...])
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[..<slash])
        }
        guard !value.isEmpty else {
            return nil
        }

        // IPv6 literals are wrapped in brackets so the port can still be split off.
        if value.hasPrefix("[") {
            guard let closing = value.firstIndex(of: "]") else {
                return nil
            }

            let host: String = String(value[value.index(after: value.startIndex)..<closing])
            let remainder: String = String(value[value.index(after: closing)...])
            guard !host.isEmpty else {
                return nil
            }

            if remainder.isEmpty {
                self.init(host: host, port: LinkProtocol.defaultPort)
                return
            }

            guard remainder.hasPrefix(":"), let port = UInt16(remainder.dropFirst()) else {
                return nil
            }
            self.init(host: host, port: port)
            return
        }

        if let separator = value.lastIndex(of: ":") {
            let host: String = String(value[..<separator])
            let portText: String = String(value[value.index(after: separator)...])
            guard !host.isEmpty, let port = UInt16(portText) else {
                return nil
            }
            self.init(host: host, port: port)
            return
        }

        self.init(host: value, port: LinkProtocol.defaultPort)
    }

    var display: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    static let local: RelayAddress = RelayAddress(host: "127.0.0.1", port: LinkProtocol.defaultPort)

    /// Where "Host over Internet" and "Join with Code" point. Stored so people
    /// only have to type their relay address once.
    static var stored: RelayAddress? {
        get {
            guard let raw: String = UserDefaults.standard.string(forKey: "folium.relayAddress"),
                  let address: RelayAddress = RelayAddress(raw: raw) else {
                return nil
            }
            return address
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue.display, forKey: "folium.relayAddress")
            } else {
                UserDefaults.standard.removeObject(forKey: "folium.relayAddress")
            }
        }
    }
}
