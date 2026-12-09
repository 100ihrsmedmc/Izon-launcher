import Foundation

@main
struct DiscordOAuthTests {
    static func main() throws {
        // FIPS 180-4 vectors. The PKCE challenge depends on this being correct.
        precondition(hex(DiscordSHA256.hash(Data())) ==
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        precondition(hex(DiscordSHA256.hash(Data("abc".utf8))) ==
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        precondition(hex(DiscordSHA256.hash(Data("The quick brown fox jumps over the lazy dog".utf8))) ==
            "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592")

        // RFC 7636 appendix B: the S256 challenge of this verifier is the documented value.
        let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        precondition(DiscordOAuth.challenge(for: rfcVerifier) ==
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")

        let verifier = DiscordOAuth.verifier()
        precondition((43...128).contains(verifier.count))
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        precondition(verifier.unicodeScalars.allSatisfy { allowed.contains($0) })
        precondition(DiscordOAuth.challenge(for: verifier).count == 43)

        let state = DiscordOAuth.state()
        let url = DiscordOAuth.authorizationURL(
            clientID: "1234567890", redirectURI: DiscordConfig.redirectURI,
            state: state, challenge: DiscordOAuth.challenge(for: verifier),
            scopes: ["identify"])
        let items = Dictionary(URLComponents(url: url, resolvingAgainstBaseURL: false)!
            .queryItems!.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        precondition(url.host == "discord.com")
        precondition(items["response_type"] == "code")
        precondition(items["client_id"] == "1234567890")
        precondition(items["redirect_uri"] == DiscordConfig.redirectURI)
        precondition(items["scope"] == "identify")
        precondition(items["code_challenge_method"] == "S256")
        precondition(items["state"] == state)

        let callback = URL(string: "izon://discord-callback?code=abc123&state=\(state)")!
        let code = try DiscordOAuth.callbackCode(from: callback, expectedState: state)
        precondition(code == "abc123")
        do {
            _ = try DiscordOAuth.callbackCode(from: callback, expectedState: "wrong")
            preconditionFailure("state mismatch must fail")
        } catch DiscordOAuthError.stateMismatch {}
        let denied = URL(string: "izon://discord-callback?error=access_denied&error_description=No")!
        do {
            _ = try DiscordOAuth.callbackCode(from: denied, expectedState: state)
            preconditionFailure("denied must fail")
        } catch DiscordOAuthError.denied {}

        let request = DiscordOAuth.tokenRequest(code: "abc123", verifier: verifier,
                                                redirectURI: DiscordConfig.redirectURI,
                                                clientID: "1234567890")
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        precondition(request.httpMethod == "POST")
        precondition(body.contains("grant_type=authorization_code"))
        precondition(body.contains("code_verifier=\(verifier)"))
        precondition(!body.contains("client_secret"))

        let tokensJSON = """
        {"access_token":"at","refresh_token":"rt","expires_in":604800,"scope":"identify","token_type":"Bearer"}
        """.data(using: .utf8)!
        let tokens = try DiscordOAuth.decodeTokens(tokensJSON)
        precondition(tokens.accessToken == "at" && tokens.refreshToken == "rt")
        precondition(tokens.expiresIn == 604_800)
        precondition(!tokens.isExpired)
        let refresh = DiscordOAuth.refreshRequest(refreshToken: tokens.refreshToken, clientID: "1234567890")
        let refreshBody = String(data: refresh.httpBody ?? Data(), encoding: .utf8) ?? ""
        precondition(refreshBody.contains("grant_type=refresh_token"))
        precondition(refreshBody.contains("refresh_token=rt"))

        let userJSON = """
        {"id":"80351110224678912","username":"nelly","global_name":"Nelly","avatar":"abc","discriminator":"0"}
        """.data(using: .utf8)!
        let user = try DiscordOAuth.decodeUser(userJSON)
        precondition(user.id == "80351110224678912")
        precondition(user.displayName == "Nelly")
        precondition(user.avatarURL?.absoluteString.contains("/avatars/80351110224678912/abc.png") == true)

        let noAvatarJSON = """
        {"id":"80351110224678912","username":"nelly","avatar":null,"discriminator":"1234"}
        """.data(using: .utf8)!
        let noAvatar = try DiscordOAuth.decodeUser(noAvatarJSON)
        precondition(noAvatar.displayName == "nelly")
        precondition(noAvatar.avatarURL?.absoluteString.contains("/embed/avatars/4.png") == true)

        print("Discord OAuth tests passed")
    }

    private static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}
