import Foundation

/// How a guest reaches a nearby host. Network.framework usually picks the path itself; the policy
/// exists so the choice is explicit and testable, and so a direct LAN address can win when it is
/// reachable (one fewer hop than peer-to-peer).
enum NearbyMethod: String, Equatable {
    case sameNetwork
    case peerToPeer

    var label: String {
        switch self {
        case .sameNetwork: return "Same Wi-Fi network"
        case .peerToPeer: return "Wi-Fi peer-to-peer (no router needed)"
        }
    }
}

/// What the host advertises in its Bonjour TXT record.
struct NearbyCandidate: Identifiable, Equatable {
    var id: String
    var name: String
    var serviceName: String
    var directHost: String?
    var directPort: Int?
    var gamePort: Int
    var version: String
    var motd: String

    var detail: String {
        var parts = [motd.isEmpty ? name : motd]
        if !version.isEmpty { parts.append("Minecraft \(version)") }
        parts.append("port \(gamePort)")
        return parts.joined(separator: " · ")
    }
}

enum NearbyPolicy {
    static let serviceType = "_izon-nearby._tcp"
    static let version = "1"

    /// A direct LAN address is preferred only when the probe actually connected; otherwise the
    /// Bonjour endpoint (which can use AWDL) is used.
    static func method(directReachable: Bool) -> NearbyMethod {
        directReachable ? .sameNetwork : .peerToPeer
    }

    /// Bounded exponential backoff for a dropped transport: 1, 2, 4, 8, 15, then 30 seconds.
    static func backoff(attempt: Int) -> TimeInterval {
        let steps: [TimeInterval] = [1, 2, 4, 8, 15, 30]
        guard attempt > 0 else { return steps[0] }
        return steps[min(steps.count - 1, attempt - 1)]
    }

    static func isValidPort(_ port: Int) -> Bool { (1...65_535).contains(port) }

    /// The loopback endpoint Minecraft connects to on the guest. It never leaves the device.
    static func loopback(_ port: Int) -> String { "127.0.0.1:\(port)" }

    /// Reads the TXT record. A record without a valid game port is ignored rather than joining a
    /// service that cannot work.
    static func candidate(serviceName: String, txt: [String: String]) -> NearbyCandidate? {
        guard let portText = txt["port"], let port = Int(portText), isValidPort(port) else { return nil }
        let name = txt["name"].flatMap { $0.isEmpty ? nil : $0 } ?? serviceName
        let directPort = txt["directPort"].flatMap(Int.init).flatMap { isValidPort($0) ? $0 : nil }
        let directHost = txt["directHost"].flatMap { $0.isEmpty ? nil : $0 }
        return NearbyCandidate(
            id: serviceName,
            name: name,
            serviceName: serviceName,
            directHost: directHost,
            directPort: directPort,
            gamePort: port,
            version: txt["version"] ?? "",
            motd: txt["motd"] ?? "")
    }

    /// The TXT record the host advertises.
    static func discoveryInfo(name: String, motd: String, gamePort: Int,
                              directHost: String?, directPort: Int?) -> [String: String] {
        var info = [
            "name": name,
            "motd": motd,
            "port": String(gamePort),
            "version": version,
        ]
        if let directHost, !directHost.isEmpty { info["directHost"] = directHost }
        if let directPort, isValidPort(directPort) { info["directPort"] = String(directPort) }
        return info
    }

    /// Bonjour TXT records are length-prefixed `key=value` entries. Written here so the listener
    /// and the tests do not depend on a private encoding helper.
    static func encodeTXT(_ info: [String: String]) -> Data {
        var data = Data()
        for key in info.keys.sorted() {
            guard let value = info[key] else { continue }
            let entry = Array("\(key)=\(value)".utf8)
            // One Bonjour TXT string is at most 255 bytes. A longer value is not advertised
            // rather than sent as several strings, which a decoder would read as separate keys.
            guard entry.count <= 255 else { continue }
            data.append(UInt8(entry.count))
            data.append(contentsOf: entry)
        }
        return data
    }

    static func decodeTXT(_ data: Data) -> [String: String] {
        var result: [String: String] = [:]
        let bytes = [UInt8](data)
        var index = 0
        var pending = ""
        while index < bytes.count {
            let length = Int(bytes[index])
            index += 1
            guard index + length <= bytes.count else { break }
            let text = String(decoding: bytes[index..<(index + length)], as: UTF8.self)
            index += length
            pending += text
            guard let colon = pending.firstIndex(of: "=") else { continue }
            let key = String(pending[..<colon])
            let value = String(pending[pending.index(after: colon)...])
            if !key.isEmpty { result[key] = value }
            pending = ""
        }
        return result
    }

    /// A short, human state for the UI.
    static func stateText(connected: Bool, connecting: Bool, attempt: Int,
                          lastError: String?) -> String {
        if connected { return "Connected" }
        if connecting { return attempt > 0 ? "Reconnecting (try \(attempt))…" : "Connecting…" }
        if let lastError, !lastError.isEmpty { return lastError }
        return "Not connected"
    }
}
