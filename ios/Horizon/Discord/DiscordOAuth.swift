import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Discord's OAuth2 endpoints and the public-client (PKCE) flow. No client secret is stored in
/// the app: Discord accepts `client_id` + S256 `code_verifier` for public clients.
enum DiscordConfig {
    static let authorizeURL = URL(string: "https://discord.com/oauth2/authorize")!
    static let tokenURL = URL(string: "https://discord.com/api/oauth2/token")!
    static let revokeURL = URL(string: "https://discord.com/api/oauth2/token/revoke")!
    static let meURL = URL(string: "https://discord.com/api/users/@me")!
    static let callbackScheme = "izon"
    static let redirectURI = "izon://discord-callback"
    static let scopes = ["identify"]

    /// Set `DISCORD_CLIENT_ID` when building (`xcodebuild DISCORD_CLIENT_ID=...`). Without it the
    /// Discord row explains that this build has no application ID; it never opens a broken flow.
    static var clientID: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "DiscordClientID") as? String,
              !value.isEmpty, !value.hasPrefix("$("), !value.hasPrefix("YOUR_") else {
            return nil
        }
        return value
    }
}

struct DiscordTokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresIn: Int
    var scope: String
    var tokenType: String
    var obtainedAt: Date

    var expiresAt: Date { obtainedAt.addingTimeInterval(TimeInterval(expiresIn)) }
    var isExpired: Bool { Date() >= expiresAt.addingTimeInterval(-60) }

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case scope
        case tokenType = "token_type"
        case obtainedAt
    }

    init(accessToken: String, refreshToken: String, expiresIn: Int,
         scope: String, tokenType: String, obtainedAt: Date = Date()) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.scope = scope
        self.tokenType = tokenType
        self.obtainedAt = obtainedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accessToken = try c.decode(String.self, forKey: .accessToken)
        refreshToken = try c.decode(String.self, forKey: .refreshToken)
        expiresIn = try c.decodeIfPresent(Int.self, forKey: .expiresIn) ?? 604_800
        scope = try c.decodeIfPresent(String.self, forKey: .scope) ?? ""
        tokenType = try c.decodeIfPresent(String.self, forKey: .tokenType) ?? "Bearer"
        obtainedAt = try c.decodeIfPresent(Date.self, forKey: .obtainedAt) ?? Date()
    }
}

struct DiscordUser: Codable, Equatable, Identifiable {
    var id: String
    var username: String
    var globalName: String?
    var avatar: String?
    var discriminator: String?

    enum CodingKeys: String, CodingKey {
        case id, username, avatar, discriminator
        case globalName = "global_name"
    }

    var displayName: String {
        if let globalName, !globalName.isEmpty { return globalName }
        return username
    }

    var avatarURL: URL? {
        if let avatar, !avatar.isEmpty {
            return URL(string: "https://cdn.discordapp.com/avatars/\(id)/\(avatar).png?size=128")
        }
        let index: Int
        if let discriminator, discriminator != "0", let value = Int(discriminator) {
            index = value % 5
        } else if let value = UInt64(id) {
            index = Int((value >> 22) % 6)
        } else {
            index = 0
        }
        return URL(string: "https://cdn.discordapp.com/embed/avatars/\(index).png")
    }
}

enum DiscordOAuthError: LocalizedError {
    case notConfigured
    case cancelled
    case denied(String)
    case invalidCallback(String)
    case stateMismatch
    case badResponse(Int)
    case missingToken

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Discord is not configured in this build (no application ID)."
        case .cancelled: return "Discord sign-in was cancelled."
        case .denied(let reason): return "Discord refused the sign-in: \(reason)"
        case .invalidCallback(let reason): return "Discord returned an invalid callback: \(reason)"
        case .stateMismatch: return "Discord sign-in could not be verified. Try again."
        case .badResponse(let code): return "Discord returned HTTP \(code)."
        case .missingToken: return "Discord did not return a token."
        }
    }
}

enum DiscordOAuth {
    /// 43–128 unreserved characters (RFC 7636). 64 random bytes in base64url are 86.
    static func verifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        var generator = SystemRandomNumberGenerator()
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255, using: &generator) }
        return base64URL(Data(bytes))
    }

    static func challenge(for verifier: String) -> String {
        base64URL(DiscordSHA256.hash(Data(verifier.utf8)))
    }

    static func state() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        var generator = SystemRandomNumberGenerator()
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255, using: &generator) }
        return base64URL(Data(bytes))
    }

    static func authorizationURL(clientID: String, redirectURI: String, state: String,
                                 challenge: String, scopes: [String]) -> URL {
        var components = URLComponents(url: DiscordConfig.authorizeURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        return components.url!
    }

    static func callbackCode(from url: URL, expectedState: String) throws -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw DiscordOAuthError.invalidCallback("not a URL")
        }
        guard components.scheme == DiscordConfig.callbackScheme,
              components.host == "discord-callback" else {
            throw DiscordOAuthError.invalidCallback("unexpected scheme or host")
        }
        let items = Dictionary(components.queryItems?.map { ($0.name, $0.value ?? "") } ?? [],
                               uniquingKeysWith: { first, _ in first })
        if let error = items["error"], !error.isEmpty {
            throw DiscordOAuthError.denied(items["error_description"] ?? error)
        }
        guard items["state"] == expectedState else { throw DiscordOAuthError.stateMismatch }
        guard let code = items["code"], !code.isEmpty else {
            throw DiscordOAuthError.invalidCallback("no code")
        }
        return code
    }

    static func tokenRequest(code: String, verifier: String, redirectURI: String,
                             clientID: String) -> URLRequest {
        var request = URLRequest(url: DiscordConfig.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody([
            ("client_id", clientID),
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", redirectURI),
            ("code_verifier", verifier),
        ])
        return request
    }

    static func refreshRequest(refreshToken: String, clientID: String) -> URLRequest {
        var request = URLRequest(url: DiscordConfig.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody([
            ("client_id", clientID),
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
        ])
        return request
    }

    static func revokeRequest(token: String, clientID: String) -> URLRequest {
        var request = URLRequest(url: DiscordConfig.revokeURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = formBody([
            ("client_id", clientID),
            ("token", token),
            ("token_type_hint", "access_token"),
        ])
        return request
    }

    static func userRequest(accessToken: String) -> URLRequest {
        var request = URLRequest(url: DiscordConfig.meURL)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func decodeTokens(_ data: Data) throws -> DiscordTokens {
        try JSONDecoder().decode(DiscordTokens.self, from: data)
    }

    static func decodeUser(_ data: Data) throws -> DiscordUser {
        try JSONDecoder().decode(DiscordUser.self, from: data)
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formBody(_ pairs: [(String, String)]) -> Data {
        let text = pairs.map { "\(percent($0.0))=\(percent($0.1))" }.joined(separator: "&")
        return Data(text.utf8)
    }

    private static func percent(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
