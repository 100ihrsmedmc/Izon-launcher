import AuthenticationServices
import Foundation
import SwiftUI
import UIKit

/// Discord account linking and the launcher side of Rich Presence. The OAuth2 flow is a public
/// client with PKCE (no client secret). Presence is sent only through the Discord Social SDK;
/// when that framework is not in the build, the store says so instead of claiming it worked.
@MainActor
final class DiscordStore: ObservableObject {
    enum State: Equatable {
        case signedOut
        case working
        case linked(DiscordUser)
    }

    @Published private(set) var state: State = .signedOut
    @Published var error: String?
    @Published private(set) var activity: DiscordActivity?
    @Published private(set) var presenceStatus: String?
    @Published var shareActivity: Bool { didSet { privacyChanged() } }
    @Published var shareWorld: Bool { didSet { privacyChanged() } }
    @Published var shareMode: Bool { didSet { privacyChanged() } }
    @Published var shareElapsed: Bool { didSet { privacyChanged() } }
    @Published var shareServer: Bool { didSet { privacyChanged() } }

    private let defaults: UserDefaults
    private let presence: DiscordPresenceReporting
    private var tokens: DiscordTokens?
    private var session: ASWebAuthenticationSession?
    private var authContext: DiscordWebAuthContext?
    private var currentWorld: String?
    private var currentServer: String?
    private var currentMode: String?
    private var sessionStarted: Date?

    private enum Keys {
        static let tokens = "discord.tokens"
        static let user = "discord.user"
        static let shareActivity = "discord.share.activity"
        static let shareWorld = "discord.share.world"
        static let shareMode = "discord.share.mode"
        static let shareElapsed = "discord.share.elapsed"
        static let shareServer = "discord.share.server"
    }

    init(defaults: UserDefaults = .standard,
         presence: DiscordPresenceReporting = DiscordPresence.make()) {
        self.defaults = defaults
        self.presence = presence
        self.shareActivity = defaults.object(forKey: Keys.shareActivity) as? Bool ?? true
        self.shareWorld = defaults.object(forKey: Keys.shareWorld) as? Bool ?? true
        self.shareMode = defaults.object(forKey: Keys.shareMode) as? Bool ?? true
        self.shareElapsed = defaults.object(forKey: Keys.shareElapsed) as? Bool ?? true
        self.shareServer = defaults.object(forKey: Keys.shareServer) as? Bool ?? false

        if let data = Keychain.load(Keys.tokens),
           let saved = try? JSONDecoder().decode(DiscordTokens.self, from: data) {
            tokens = saved
        }
        if tokens != nil, let data = Keychain.load(Keys.user),
           let user = try? JSONDecoder().decode(DiscordUser.self, from: data) {
            state = .linked(user)
        }
    }

    var configured: Bool { DiscordConfig.clientID != nil }
    var isLinked: Bool { if case .linked = state { return true }; return false }
    var user: DiscordUser? { if case .linked(let user) = state { return user }; return nil }

    /// Refreshes an expired token and reloads the profile. Called once when the launcher starts.
    func restore() {
        Task { await restoreSession() }
    }

    private func restoreSession() async {
        guard let tokens else { return }
        if !isLinked {
            if let user = try? await fetchUser(tokens.accessToken) {
                state = .linked(user)
                saveUser(user)
            }
        }
        await refreshIfNeeded()
    }

    func link() {
        guard let clientID = DiscordConfig.clientID else {
            error = DiscordOAuthError.notConfigured.localizedDescription
            return
        }
        guard session == nil else { return }
        error = nil
        state = .working

        let verifier = DiscordOAuth.verifier()
        let stateValue = DiscordOAuth.state()
        let url = DiscordOAuth.authorizationURL(
            clientID: clientID, redirectURI: DiscordConfig.redirectURI,
            state: stateValue, challenge: DiscordOAuth.challenge(for: verifier),
            scopes: DiscordConfig.scopes)

        let auth = ASWebAuthenticationSession(
            url: url, callbackURLScheme: DiscordConfig.callbackScheme
        ) { [weak self] callback, failure in
            Task { @MainActor in
                guard let self else { return }
                self.session = nil
                if let failure {
                    if let authError = failure as? ASWebAuthenticationSessionError,
                       authError.code == .canceledLogin {
                        self.state = .signedOut
                        self.error = nil
                    } else {
                        self.state = .signedOut
                        self.error = failure.localizedDescription
                    }
                    return
                }
                guard let callback else {
                    self.state = .signedOut
                    self.error = DiscordOAuthError.cancelled.localizedDescription
                    return
                }
                await self.finishLink(callback, verifier: verifier, expectedState: stateValue)
            }
        }
        let context = DiscordWebAuthContext()
        auth.presentationContextProvider = context
        auth.prefersEphemeralWebBrowserSession = false
        authContext = context
        session = auth
        if !auth.start() {
            session = nil
            state = .signedOut
            error = String(localized: "Discord sign-in could not start.")
        }
    }

    private func finishLink(_ callback: URL, verifier: String, expectedState: String) async {
        do {
            let code = try DiscordOAuth.callbackCode(from: callback, expectedState: expectedState)
            let tokens = try await exchange(code: code, verifier: verifier)
            let user = try await fetchUser(tokens.accessToken)
            self.tokens = tokens
            saveTokens(tokens)
            saveUser(user)
            state = .linked(user)
            error = nil
            updatePresenceStatus()
        } catch {
            state = .signedOut
            self.error = error.localizedDescription
        }
    }

    func unlink() {
        session?.cancel()
        session = nil
        if let accessToken = tokens?.accessToken, let clientID = DiscordConfig.clientID {
            Task {
                _ = try? await URLSession.shared.data(
                    for: DiscordOAuth.revokeRequest(token: accessToken, clientID: clientID))
            }
        }
        tokens = nil
        Keychain.delete(Keys.tokens)
        Keychain.delete(Keys.user)
        state = .signedOut
        error = nil
        endSession()
    }

    /// Starts a play session. The world/server strings are already filtered by the privacy toggles
    /// when the activity is built, so a private session never puts them on Discord.
    func beginSession(world: String?, server: String?) {
        guard isLinked else { return }
        currentWorld = world
        currentServer = server
        // The game reports its mode as it changes; a new session starts without the last one's.
        currentMode = nil
        sessionStarted = Date()
        rebuildActivity()
        updatePresenceStatus()
    }

    /// The local player's game mode, from the game (`hz_swift_game_mode`). Called as the mode
    /// changes, including by `/gamemode`; a repeat rebuilds nothing.
    func setMode(_ mode: String?) {
        let clean = mode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (clean?.isEmpty ?? true) ? nil : clean
        guard value != currentMode else { return }
        currentMode = value
        rebuildActivity()
    }

    func endSession() {
        currentWorld = nil
        currentServer = nil
        currentMode = nil
        sessionStarted = nil
        activity = nil
        Task { await presence.set(nil) }
        updatePresenceStatus()
    }

    private func updatePresenceStatus() {
        guard isLinked else { presenceStatus = nil; return }
        if presence.isAvailable {
            presenceStatus = activity == nil ? "Not playing" : "Shown on Discord"
        } else {
            presenceStatus = "Rich Presence on iOS needs the Discord Social SDK; account linking is active."
        }
    }

    private func privacyChanged() {
        defaults.set(shareActivity, forKey: Keys.shareActivity)
        defaults.set(shareWorld, forKey: Keys.shareWorld)
        defaults.set(shareMode, forKey: Keys.shareMode)
        defaults.set(shareElapsed, forKey: Keys.shareElapsed)
        defaults.set(shareServer, forKey: Keys.shareServer)
        rebuildActivity()
    }

    private func rebuildActivity() {
        let built = isLinked ? DiscordActivityBuilder(
            shareActivity: shareActivity,
            shareWorld: shareWorld,
            shareMode: shareMode,
            shareElapsed: shareElapsed,
            shareServer: shareServer,
            world: currentWorld,
            server: currentServer,
            mode: currentMode,
            started: sessionStarted).makeActivity() : nil
        activity = built
        Task { await presence.set(built) }
        updatePresenceStatus()
    }

    private func refreshIfNeeded() async {
        guard var tokens else { return }
        guard tokens.isExpired else { return }
        guard let clientID = DiscordConfig.clientID else { return }
        do {
            let (data, response) = try await URLSession.shared.data(
                for: DiscordOAuth.refreshRequest(refreshToken: tokens.refreshToken, clientID: clientID))
            try check(response)
            tokens = try DiscordOAuth.decodeTokens(data)
            self.tokens = tokens
            saveTokens(tokens)
            let user = try await fetchUser(tokens.accessToken)
            state = .linked(user)
            saveUser(user)
        } catch {
            if let oauth = error as? DiscordOAuthError,
               case .badResponse(let code) = oauth, code == 401 {
                unlink()
            }
        }
    }

    private func exchange(code: String, verifier: String) async throws -> DiscordTokens {
        guard let clientID = DiscordConfig.clientID else { throw DiscordOAuthError.notConfigured }
        let (data, response) = try await URLSession.shared.data(
            for: DiscordOAuth.tokenRequest(code: code, verifier: verifier,
                                           redirectURI: DiscordConfig.redirectURI,
                                           clientID: clientID))
        try check(response)
        return try DiscordOAuth.decodeTokens(data)
    }

    private func fetchUser(_ accessToken: String) async throws -> DiscordUser {
        let (data, response) = try await URLSession.shared.data(
            for: DiscordOAuth.userRequest(accessToken: accessToken))
        try check(response)
        return try DiscordOAuth.decodeUser(data)
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw DiscordOAuthError.badResponse(0) }
        guard (200..<300).contains(http.statusCode) else {
            throw DiscordOAuthError.badResponse(http.statusCode)
        }
    }

    private func saveTokens(_ tokens: DiscordTokens) {
        if let data = try? JSONEncoder().encode(tokens) { Keychain.save(data, for: Keys.tokens) }
    }

    private func saveUser(_ user: DiscordUser) {
        if let data = try? JSONEncoder().encode(user) { Keychain.save(data, for: Keys.user) }
    }
}

private final class DiscordWebAuthContext: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let window = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
            return window
        }
        return ASPresentationAnchor(frame: UIScreen.main.bounds)
    }
}
