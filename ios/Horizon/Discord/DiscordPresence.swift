import Foundation

/// What IZON would show on Discord. Kept independent of the transport so the account-linking
/// path works before the Social SDK is added to the build.
struct DiscordActivity: Equatable {
    var details: String
    var state: String?
    var start: Date?
    var largeImage: String?
    var largeText: String?
    var smallImage: String?
    var smallText: String?
}

/// The seam for Discord Rich Presence. On iOS, Discord only publishes presence through the
/// Discord Social SDK (account linking is required; there is no unauthenticated RPC as on
/// desktop). Until the SDK is linked, `isAvailable` is false and the launcher says so instead of
/// pretending the status was sent.
protocol DiscordPresenceReporting: AnyObject {
    var isAvailable: Bool { get }
    func set(_ activity: DiscordActivity?) async
}

final class UnavailableDiscordPresence: DiscordPresenceReporting {
    let isAvailable = false
    func set(_ activity: DiscordActivity?) async {}
}

enum DiscordPresence {
    static func make() -> DiscordPresenceReporting {
        UnavailableDiscordPresence()
    }
}

/// Builds the activity from the privacy switches. Pure so the filtering can be tested without a
/// Discord application or a device.
struct DiscordActivityBuilder {
    var shareActivity = true
    var shareWorld = true
    var shareMode = true
    var shareElapsed = true
    var shareServer = false
    var world: String?
    var server: String?
    /// Singleplayer or multiplayer; the launcher does not know the world's Survival/Creative
    /// rule, which lives in the world and stays with the game.
    var mode: String?
    var started: Date?

    func makeActivity() -> DiscordActivity? {
        guard shareActivity else { return nil }
        let cleanWorld = world?.trimmingCharacters(in: .whitespacesAndNewlines)
        let details: String
        if shareWorld, let cleanWorld, !cleanWorld.isEmpty {
            details = "Playing \(cleanWorld.prefix(96))"
        } else {
            details = "Playing Minecraft"
        }
        var stateLine: String?
        if shareMode {
            var line = "Java Edition 26.3"
            if let mode = mode?.trimmingCharacters(in: .whitespacesAndNewlines), !mode.isEmpty {
                line = "\(mode.capitalized) · " + line
            }
            if shareServer, let server, !server.isEmpty {
                line += " · \(server.prefix(64))"
            }
            stateLine = line
        }
        return DiscordActivity(
            details: details,
            state: stateLine,
            start: shareElapsed ? started : nil,
            largeImage: "izon",
            largeText: "IZON",
            smallImage: nil,
            smallText: nil)
    }
}
