import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Microsoft sign-in for Minecraft: Java Edition, as docs/microsoft-account.md describes it:
/// the device-code flow, then Xbox Live, XSTS, the Minecraft services, entitlements and profile.
///
/// The client ID is the app's own Azure registration when `HZMSAClientID` (Info.plist) holds one;
/// otherwise the build falls back to `borrowedClientID` so a fork without a registration can
/// still sign in. A borrowed ID is not the app's own: see docs/forking.md, "Microsoft sign-in in
/// a fork".
enum MicrosoftAuth {
    struct DeviceCode: Decodable {
        let device_code: String
        let user_code: String
        let verification_uri: String
        let expires_in: Int
        let interval: Int
    }

    struct MicrosoftTokens: Codable {
        var accessToken: String
        var refreshToken: String
    }

    /// What the game needs (`--session-file`, horizon-client-render/src/auth.rs).
    struct Session: Codable {
        var name: String
        var uuid: String
        var accessToken: String
        var xuid: String?
        var expires: Date
    }

    enum AuthError: LocalizedError, Equatable {
        case notConfigured
        case declined
        case expired
        case noXbox
        case child
        case region
        case adultVerification
        case notApproved
        case doesNotOwn
        case noProfile
        case network(String)
        case http(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured:
                return String(localized: "Microsoft sign-in is not set up in this build. Use a local account, or rebuild with HZMSAClientID.")
            case .declined: return String(localized: "Sign-in cancelled.")
            case .expired: return String(localized: "The code expired. Try again.")
            case .noXbox: return String(localized: "This account has no Xbox profile. Create one at xbox.com.")
            case .child: return String(localized: "A child account: it needs permission in the Microsoft family group.")
            case .region: return String(localized: "Xbox Live is not available in this country or region.")
            case .adultVerification: return String(localized: "Xbox Live needs adult verification for this account.")
            case .notApproved: return String(localized: "Mojang has not approved this app for sign-in yet (App ID review).")
            case .doesNotOwn: return String(localized: "This account does not own Minecraft: Java Edition.")
            case .noProfile: return String(localized: "Create a Minecraft profile at minecraft.net.")
            case .network(let s):
                return String(localized: "Cannot reach Microsoft: \(s). Check the connection and try again.")
            case .http(let s): return s
            }
        }
    }

    /// The registration Pomme's launcher publishes for this same device-code flow
    /// (`pomme-auth/src/lib.rs`, GPL-3.0: the identifier, not the code). A build with no
    /// `HZMSAClientID` of its own signs in with it, so the launcher works out of the box.
    ///
    /// It is not the app's registration: Microsoft can revoke it and every build without an ID of
    /// its own stops signing in at once, and its owner sees these requests as theirs. Register an
    /// app of your own for anything you ship (docs/forking.md).
    static let borrowedClientID = "b2dd2c0f-8a09-4549-9d76-ab43b8572695"

    static var clientID: String? {
        let id = Bundle.main.object(forInfoDictionaryKey: "HZMSAClientID") as? String
        return (id?.isEmpty ?? true) ? borrowedClientID : id
    }

    private static let scope = "XboxLive.signin offline_access"
    private static let tokenURL = URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0/token")!
    private static let deviceCodeURL = URL(string: "https://login.microsoftonline.com/consumers/oauth2/v2.0/devicecode")!

    /// Polls that may fail in a row (no network, 429, 5xx) before the sign-in gives up. One poll
    /// failing does not end the sign-in: the user is still on Microsoft's page.
    static let pollFailureLimit = 5
    /// Tries a refresh gets while the network fails.
    static let refreshAttempts = 3

    // MARK: Endpoints

    /// HTTP for the sign-in's requests: the app's URLSession, or a test's answers.
    protocol Transport: Sendable {
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    }

    struct URLSessionTransport: Transport {
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw AuthError.http("No HTTP response") }
            return (data, http)
        }
    }

    /// What a sign-in talks to: the Azure app's client ID, the HTTP, and the clock (tests answer
    /// at once instead of sleeping).
    struct Endpoints {
        var clientID: String?
        var http: Transport
        var sleep: @Sendable (UInt64) async throws -> Void

        init(clientID: String? = MicrosoftAuth.clientID,
             http: Transport = URLSessionTransport(),
             sleep: @escaping @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }) {
            self.clientID = clientID
            self.http = http
            self.sleep = sleep
        }

        static var live: Endpoints { Endpoints() }
    }

    // MARK: Microsoft

    static func deviceCode(_ endpoints: Endpoints = .live) async throws -> DeviceCode {
        guard let clientID = endpoints.clientID else { throw AuthError.notConfigured }
        let (data, response) = try await post(deviceCodeURL,
                                              form: ["client_id": clientID, "scope": scope],
                                              http: endpoints.http)
        guard response.statusCode == 200 else { throw AuthError.http(reason(data, response)) }
        do {
            return try JSONDecoder().decode(DeviceCode.self, from: data)
        } catch {
            throw AuthError.http("Microsoft's device code response could not be read")
        }
    }

    /// Polls the token endpoint until the user finishes, declines, or the code expires. A poll
    /// that fails on the network, or answers 429 or 5xx, is tried again: on iOS the app can sit
    /// in the background behind the browser, and one lost request must not end the sign-in.
    static func poll(_ code: DeviceCode, _ endpoints: Endpoints = .live) async throws -> MicrosoftTokens {
        guard let clientID = endpoints.clientID else { throw AuthError.notConfigured }
        var interval = UInt64(max(code.interval, 1))
        let deadline = Date().addingTimeInterval(TimeInterval(code.expires_in))
        var failures = 0
        while Date() < deadline {
            try await endpoints.sleep(interval * 1_000_000_000)
            try Task.checkCancellation()
            let data: Data
            let response: HTTPURLResponse
            do {
                (data, response) = try await post(tokenURL, form: [
                    "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
                    "client_id": clientID,
                    "device_code": code.device_code,
                ], http: endpoints.http)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                failures += 1
                if failures >= pollFailureLimit { throw AuthError.network(error.localizedDescription) }
                continue
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String {
                return MicrosoftTokens(accessToken: access, refreshToken: refresh)
            }
            switch json["error"] as? String {
            case "authorization_pending":
                failures = 0
                continue
            case "slow_down":
                // RFC 8628 §3.5: back off by five seconds.
                failures = 0
                interval += 5
                continue
            case "authorization_declined": throw AuthError.declined
            case "expired_token", "bad_verification_code": throw AuthError.expired
            default:
                if (500...599).contains(response.statusCode) || response.statusCode == 429 {
                    failures += 1
                    if failures >= pollFailureLimit { throw AuthError.network("HTTP \(response.statusCode)") }
                    continue
                }
                throw AuthError.http(json["error_description"] as? String ?? "Microsoft sign-in failed")
            }
        }
        throw AuthError.expired
    }

    static func refresh(_ tokens: MicrosoftTokens, _ endpoints: Endpoints = .live) async throws -> MicrosoftTokens {
        guard let clientID = endpoints.clientID else { throw AuthError.notConfigured }
        var attempt = 1
        while true {
            do {
                let (data, response) = try await post(tokenURL, form: [
                    "grant_type": "refresh_token",
                    "client_id": clientID,
                    "refresh_token": tokens.refreshToken,
                    "scope": scope,
                ], http: endpoints.http)
                let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                if let access = json["access_token"] as? String {
                    return MicrosoftTokens(accessToken: access,
                                           refreshToken: json["refresh_token"] as? String ?? tokens.refreshToken)
                }
                if response.statusCode == 429 || (500...599).contains(response.statusCode) {
                    throw AuthError.network("HTTP \(response.statusCode)")
                }
                throw AuthError.http(json["error_description"] as? String ?? "Microsoft refresh failed")
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if let auth = error as? AuthError {
                    // Microsoft's refusal is final; a lost request is not.
                    guard case .network = auth else { throw auth }
                }
                attempt += 1
                if attempt > refreshAttempts { throw error }
                try await endpoints.sleep(1_000_000_000)
            }
        }
    }

    // MARK: Xbox Live → Minecraft

    /// From a Microsoft access token to a Minecraft session, checking the account owns the game.
    static func minecraft(_ msAccessToken: String, _ endpoints: Endpoints = .live) async throws -> Session {
        let http = endpoints.http
        let xbl: [String: Any] = try await json(
            URL(string: "https://user.auth.xboxlive.com/user/authenticate")!,
            body: ["Properties": ["AuthMethod": "RPS", "SiteName": "user.auth.xboxlive.com",
                                  "RpsTicket": "d=\(msAccessToken)"],
                   "RelyingParty": "http://auth.xboxlive.com", "TokenType": "JWT"], http: http)
        guard let xblToken = xbl["Token"] as? String else { throw AuthError.http("Xbox Live sign-in failed") }

        let (xstsData, xstsResponse) = try await post(
            URL(string: "https://xsts.auth.xboxlive.com/xsts/authorize")!,
            json: ["Properties": ["SandboxId": "RETAIL", "UserTokens": [xblToken]],
                   "RelyingParty": "rp://api.minecraftservices.com/", "TokenType": "JWT"], http: http)
        let xsts = (try? JSONSerialization.jsonObject(with: xstsData)) as? [String: Any] ?? [:]
        if xstsResponse.statusCode == 401 {
            // Xbox Live's refusals, by code (Pomme's `xsts_error`, pomme-auth/src/lib.rs): the
            // same four an Xbox sign-in meets.
            switch xsts["XErr"] as? Int {
            case 2148916233: throw AuthError.noXbox
            case 2148916235: throw AuthError.region
            case 2148916236, 2148916237: throw AuthError.adultVerification
            case 2148916238: throw AuthError.child
            default: throw AuthError.http("XSTS: \(xsts["XErr"] ?? xstsResponse.statusCode)")
            }
        }
        guard let xstsToken = xsts["Token"] as? String,
              let claims = (xsts["DisplayClaims"] as? [String: Any])?["xui"] as? [[String: Any]],
              let uhs = claims.first?["uhs"] as? String
        else { throw AuthError.http("XSTS sign-in failed") }
        let xuid = claims.first?["xid"] as? String

        let (loginData, loginResponse) = try await post(
            URL(string: "https://api.minecraftservices.com/authentication/login_with_xbox")!,
            json: ["identityToken": "XBL3.0 x=\(uhs);\(xstsToken)"], http: http)
        if loginResponse.statusCode == 403 { throw AuthError.notApproved }
        if loginResponse.statusCode == 401 {
            throw AuthError.http("Minecraft rejected the Xbox sign-in (HTTP 401).")
        }
        let login = (try? JSONSerialization.jsonObject(with: loginData)) as? [String: Any] ?? [:]
        guard let mcToken = login["access_token"] as? String else { throw AuthError.http("Minecraft sign-in failed") }
        let expiresIn = login["expires_in"] as? Double ?? 86_400

        // The owner gate: the game only starts for an account that owns Java Edition.
        let (entitlementData, entitlementResponse) = try await request(
            URL(string: "https://api.minecraftservices.com/entitlements/mcstore")!, bearer: mcToken, http: http)
        guard entitlementResponse.statusCode == 200 else {
            throw AuthError.http("Minecraft entitlement check failed (HTTP \(entitlementResponse.statusCode)).")
        }
        let entitlements = (try? JSONSerialization.jsonObject(with: entitlementData)) as? [String: Any] ?? [:]
        let items = entitlements["items"] as? [[String: Any]] ?? []
        let names = Set(items.compactMap { $0["name"] as? String })
        guard names.contains("game_minecraft") || names.contains("product_minecraft") else {
            throw AuthError.doesNotOwn
        }

        let (profileData, profileResponse) = try await request(
            URL(string: "https://api.minecraftservices.com/minecraft/profile")!, bearer: mcToken, http: http)
        if profileResponse.statusCode == 404 { throw AuthError.noProfile }
        guard profileResponse.statusCode == 200 else {
            throw AuthError.http("Minecraft profile request failed (HTTP \(profileResponse.statusCode)).")
        }
        let profile = (try? JSONSerialization.jsonObject(with: profileData)) as? [String: Any] ?? [:]
        guard let id = profile["id"] as? String, let name = profile["name"] as? String else {
            throw AuthError.noProfile
        }
        return Session(name: name, uuid: id, accessToken: mcToken, xuid: xuid,
                       expires: Date().addingTimeInterval(max(0, expiresIn - 300)))
    }

    // MARK: HTTP

    /// Microsoft's own words for a refused request, else the status.
    private static func reason(_ data: Data, _ response: HTTPURLResponse) -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return json?["error_description"] as? String ?? "HTTP \(response.statusCode)"
    }

    private static func post(_ url: URL, form fields: [String: String],
                             http: Transport) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = fields.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&").data(using: .utf8)
        return try await send(req, http)
    }

    private static func post(_ url: URL, json body: [String: Any],
                             http: Transport) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(req, http)
    }

    private static func json(_ url: URL, body: [String: Any], http: Transport) async throws -> [String: Any] {
        let (data, response) = try await post(url, json: body, http: http)
        guard (200..<300).contains(response.statusCode) else {
            throw AuthError.http("HTTP \(response.statusCode) \(url.host ?? "")")
        }
        return (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private static func request(_ url: URL, bearer: String,
                                http: Transport) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        return try await send(req, http)
    }

    /// One request through the transport: a network failure reads as `network`, a cancelled one
    /// as cancellation (the sheet's Close), never as a sign-in failure.
    private static func send(_ req: URLRequest, _ http: Transport) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await http.send(req)
        } catch let error as AuthError {
            throw error
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if let urlError = error as? URLError, urlError.code == .cancelled { throw CancellationError() }
            throw AuthError.network(error.localizedDescription)
        }
    }
}
