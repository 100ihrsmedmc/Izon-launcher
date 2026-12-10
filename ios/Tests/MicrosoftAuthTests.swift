import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if !canImport(Darwin)
/// Linux Foundation has no `String(localized:)`; the tests only need the text.
extension String {
    init(localized value: String) { self = value }
}
#endif

/// Run with MicrosoftAuth.swift; no app, simulator or network is needed: the fake answers the
/// requests, and the clock records the waits instead of sleeping.
@main
struct MicrosoftAuthTests {
    static func main() async {
        var failures = 0
        func check(_ condition: Bool, _ what: String) {
            if !condition {
                print("FAIL: \(what)")
                failures += 1
            }
        }

        /// The error a throwing call ended with.
        func caught(_ body: () async throws -> Void) async -> Error? {
            do {
                try await body()
                return nil
            } catch {
                return error
            }
        }

        func isNetwork(_ error: Error?) -> Bool {
            if case .some(.network) = error as? MicrosoftAuth.AuthError { return true }
            return false
        }

        let code = MicrosoftAuth.DeviceCode(device_code: "device-code",
                                            user_code: "ABCD-EFGH",
                                            verification_uri: "https://microsoft.com/link",
                                            expires_in: 900,
                                            interval: 2)

        // A build with no ID of its own signs in with the borrowed one.
        do {
            let borrowed = MicrosoftAuth.borrowedClientID
            check(borrowed.count == 36 && borrowed.filter { $0 == "-" }.count == 4
                  && borrowed.allSatisfy { $0.isHexDigit || $0 == "-" },
                  "the borrowed client ID is a GUID")
            check(MicrosoftAuth.clientID == borrowed,
                  "a build with no client ID of its own falls back to the borrowed one")
        }

        // The device code itself.
        do {
            let http = FakeHTTP([.data(json(#"{"device_code":"dc","user_code":"ABCD-EFGH","verification_uri":"https://microsoft.com/link","expires_in":900,"interval":5}"#), 200)])
            let clock = Clock()
            let got = try await MicrosoftAuth.deviceCode(endpoints(http, clock))
            check(got.user_code == "ABCD-EFGH", "the device code's user code")
            check(got.verification_uri == "https://microsoft.com/link", "the device code's page")
            check(got.interval == 5 && got.expires_in == 900, "the device code's timing")
            check(clock.intervals.isEmpty, "asking for a code does not wait")
            let body = http.requests.first?.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            check(body.contains("client_id=test-client"), "the code is asked for with the build's client ID")
            check(body.contains("scope=XboxLive.signin"), "the code asks for Xbox Live sign-in")
        } catch {
            check(false, "device code: \(error)")
        }

        // Without a client ID nothing is asked.
        do {
            let http = FakeHTTP([])
            let clock = Clock()
            let endpoints = MicrosoftAuth.Endpoints(clientID: nil, http: http, sleep: { try await clock.sleep($0) })
            let error = await caught { _ = try await MicrosoftAuth.deviceCode(endpoints) }
            check(error as? MicrosoftAuth.AuthError == .notConfigured, "no client ID is reported")
            check(MicrosoftAuth.AuthError.notConfigured.errorDescription?.contains("HZMSAClientID") == true,
                  "the unconfigured message says what the build needs")
            check(http.requests.isEmpty, "no client ID asks Microsoft nothing")
        }

        // Pending, then the user finishes.
        do {
            let http = FakeHTTP([
                .data(json(#"{"error":"authorization_pending"}"#), 400),
                .data(json(#"{"error":"authorization_pending"}"#), 400),
                .data(json(#"{"access_token":"ms-access","refresh_token":"ms-refresh"}"#), 200),
            ])
            let clock = Clock()
            let tokens = try await MicrosoftAuth.poll(code, endpoints(http, clock))
            check(tokens.accessToken == "ms-access" && tokens.refreshToken == "ms-refresh", "poll returns the tokens")
            check(http.requests.count == 3, "poll asks until the user finishes")
            check(clock.intervals == [2_000_000_000, 2_000_000_000, 2_000_000_000], "poll waits the interval it was given")
        } catch {
            check(false, "poll to success: \(error)")
        }

        // slow_down backs off by five seconds, as RFC 8628 §3.5 says.
        do {
            let http = FakeHTTP([
                .data(json(#"{"error":"authorization_pending"}"#), 400),
                .data(json(#"{"error":"slow_down"}"#), 400),
                .data(json(#"{"access_token":"a","refresh_token":"r"}"#), 200),
            ])
            let clock = Clock()
            _ = try await MicrosoftAuth.poll(code, endpoints(http, clock))
            check(clock.intervals == [2_000_000_000, 2_000_000_000, 7_000_000_000], "slow_down adds five seconds")
        } catch {
            check(false, "slow_down: \(error)")
        }

        // A poll lost on the network does not end the sign-in.
        do {
            let http = FakeHTTP([
                .failure(URLError(.timedOut)),
                .failure(URLError(.networkConnectionLost)),
                .data(json(#"{"access_token":"a","refresh_token":"r"}"#), 200),
            ])
            let clock = Clock()
            let tokens = try await MicrosoftAuth.poll(code, endpoints(http, clock))
            check(tokens.accessToken == "a", "a lost poll is tried again")
            check(http.requests.count == 3, "each retry is a request")
        } catch {
            check(false, "network retry: \(error)")
        }

        // A server error is tried again, then given up on.
        do {
            let http = FakeHTTP([
                .data(json("upstream"), 503),
                .data(json(#"{"access_token":"a","refresh_token":"r"}"#), 200),
            ])
            let clock = Clock()
            let tokens = try await MicrosoftAuth.poll(code, endpoints(http, clock))
            check(tokens.accessToken == "a", "a 5xx poll is tried again")
        } catch {
            check(false, "5xx retry: \(error)")
        }
        do {
            let http = FakeHTTP(Array(repeating: .failure(URLError(.notConnectedToInternet)),
                                      count: MicrosoftAuth.pollFailureLimit))
            let clock = Clock()
            let error = await caught { _ = try await MicrosoftAuth.poll(code, endpoints(http, clock)) }
            check(isNetwork(error), "a sign-in with no network fails as a network error")
            check(http.requests.count == MicrosoftAuth.pollFailureLimit, "the failures are bounded")
        }

        // Microsoft's own answers.
        do {
            let http = FakeHTTP([.data(json(#"{"error":"expired_token"}"#), 400)])
            let error = await caught { _ = try await MicrosoftAuth.poll(code, endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .expired, "an expired code is reported")
        }
        do {
            let http = FakeHTTP([.data(json(#"{"error":"authorization_declined"}"#), 400)])
            let error = await caught { _ = try await MicrosoftAuth.poll(code, endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .declined, "a declined sign-in is reported")
        }
        do {
            let http = FakeHTTP([.data(json(#"{"error":"bad_verification_code"}"#), 400)])
            let error = await caught { _ = try await MicrosoftAuth.poll(code, endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .expired, "a bad code is reported as expired")
        }
        do {
            let expired = MicrosoftAuth.DeviceCode(device_code: "dc", user_code: "U",
                                                   verification_uri: "https://microsoft.com/link",
                                                   expires_in: 0, interval: 1)
            let http = FakeHTTP([])
            let error = await caught { _ = try await MicrosoftAuth.poll(expired, endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .expired, "a code that is already expired is reported")
            check(http.requests.isEmpty, "an expired code is not polled")
        }

        // Cancelling the sheet stops the polling.
        do {
            let http = FakeHTTP([])
            let endpoints = MicrosoftAuth.Endpoints(clientID: "client", http: http,
                                                    sleep: { _ in throw CancellationError() })
            let error = await caught { _ = try await MicrosoftAuth.poll(code, endpoints) }
            check(error is CancellationError, "cancelling stops the poll")
        }

        // A refresh keeps the refresh token Microsoft does not send again.
        do {
            let http = FakeHTTP([.data(json(#"{"access_token":"new-access"}"#), 200)])
            let clock = Clock()
            let tokens = try await MicrosoftAuth.refresh(MicrosoftAuth.MicrosoftTokens(accessToken: "old-access",
                                                                                     refreshToken: "kept"),
                                                         endpoints(http, clock))
            check(tokens.accessToken == "new-access", "refresh returns the new access token")
            check(tokens.refreshToken == "kept", "refresh keeps the old refresh token")
        } catch {
            check(false, "refresh: \(error)")
        }

        // A refresh that fails on the network is tried again.
        do {
            let http = FakeHTTP([
                .failure(URLError(.timedOut)),
                .data(json(#"{"access_token":"new-access","refresh_token":"new-refresh"}"#), 200),
            ])
            let clock = Clock()
            let tokens = try await MicrosoftAuth.refresh(MicrosoftAuth.MicrosoftTokens(accessToken: "a", refreshToken: "r"),
                                                         endpoints(http, clock))
            check(tokens.refreshToken == "new-refresh", "refresh after a lost request")
            check(clock.intervals.count == 1, "a lost refresh waits before the next")
        } catch {
            check(false, "refresh retry: \(error)")
        }

        // Microsoft's reason for a refused refresh is shown.
        do {
            let http = FakeHTTP([.data(json(#"{"error":"invalid_grant","error_description":"The refresh token has expired"}"#), 400)])
            let error = await caught {
                _ = try await MicrosoftAuth.refresh(MicrosoftAuth.MicrosoftTokens(accessToken: "a", refreshToken: "r"),
                                                    endpoints(http, Clock()))
            }
            check(error as? MicrosoftAuth.AuthError == .http("The refresh token has expired"),
                  "a refused refresh keeps Microsoft's words")
            check(http.requests.count == 1, "a refused refresh is not retried")
        }

        // Xbox Live → Minecraft, with the owner check.
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token","DisplayClaims":{"xui":[{"uhs":"user-hash","xid":"12345"}]}}"#), 200),
                .data(json(#"{"access_token":"mc-token","expires_in":86400}"#), 200),
                .data(json(#"{"items":[{"name":"game_minecraft"}]}"#), 200),
                .data(json(#"{"id":"uuid","name":"Steve"}"#), 200),
            ])
            let session = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock()))
            check(session.name == "Steve" && session.uuid == "uuid", "the profile becomes the session")
            check(session.accessToken == "mc-token", "the session carries Minecraft's token")
            check(session.xuid == "12345", "the session carries the xuid")
            check(http.requests.count == 5, "Xbox, XSTS, Minecraft, entitlements, profile")
        } catch {
            check(false, "minecraft session: \(error)")
        }

        // An account without Java Edition is refused before the profile is asked for.
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token","DisplayClaims":{"xui":[{"uhs":"user-hash"}]}}"#), 200),
                .data(json(#"{"access_token":"mc-token","expires_in":86400}"#), 200),
                .data(json(#"{"items":[]}"#), 200),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .doesNotOwn, "an account without the game is refused")
            check(http.requests.count == 4, "no profile is asked for an account that does not own the game")
        }


        // A device-code request Microsoft refuses keeps Microsoft's reason.
        do {
            let http = FakeHTTP([.data(json(#"{"error":"invalid_client","error_description":"bad app"}"#), 401)])
            let error = await caught { _ = try await MicrosoftAuth.deviceCode(endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .http("bad app"), "a refused device code keeps Microsoft's words")
        }
        do {
            let http = FakeHTTP([.data(json("not json"), 200)])
            let error = await caught { _ = try await MicrosoftAuth.deviceCode(endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .http("Microsoft's device code response could not be read"),
                  "a malformed device code is reported")
        }

        // Polling and refreshing need the app's own client ID.
        do {
            let endpoints = MicrosoftAuth.Endpoints(clientID: nil, http: FakeHTTP([]), sleep: { _ in })
            let pollError = await caught { _ = try await MicrosoftAuth.poll(code, endpoints) }
            check(pollError as? MicrosoftAuth.AuthError == .notConfigured, "poll without a client ID is refused")
            let refreshError = await caught {
                _ = try await MicrosoftAuth.refresh(MicrosoftAuth.MicrosoftTokens(accessToken: "a", refreshToken: "r"),
                                                    endpoints)
            }
            check(refreshError as? MicrosoftAuth.AuthError == .notConfigured, "refresh without a client ID is refused")
        }
        do {
            let http = FakeHTTP([.data(json(#"{"error":"invalid_grant","error_description":"bad code"}"#), 400)])
            let error = await caught { _ = try await MicrosoftAuth.poll(code, endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .http("bad code"), "a refused poll keeps Microsoft's words")
        }

        // A transient 5xx refresh is retried, and a run of them ends as a network error.
        do {
            let http = FakeHTTP([
                .data(json("busy"), 503),
                .data(json(#"{"access_token":"new-access"}"#), 200),
            ])
            let clock = Clock()
            let tokens = try await MicrosoftAuth.refresh(MicrosoftAuth.MicrosoftTokens(accessToken: "a", refreshToken: "r"),
                                                         endpoints(http, clock))
            check(tokens.accessToken == "new-access", "a 5xx refresh is tried again")
            check(clock.intervals.count == 1, "the retry waits before asking again")
        } catch {
            check(false, "5xx refresh retry: \(error)")
        }
        do {
            let http = FakeHTTP(Array(repeating: .data(json("busy"), 503), count: MicrosoftAuth.refreshAttempts))
            let clock = Clock()
            let error = await caught {
                _ = try await MicrosoftAuth.refresh(MicrosoftAuth.MicrosoftTokens(accessToken: "a", refreshToken: "r"),
                                                    endpoints(http, clock))
            }
            check(isNetwork(error), "a refresh that keeps answering 5xx ends as a network error")
            check(http.requests.count == MicrosoftAuth.refreshAttempts, "refresh attempts are bounded")
        }

        // Xbox Live and XSTS rejections map to the message the player needs.
        do {
            let http = FakeHTTP([.data(json(#"{"error":"unauthorized"}"#), 401)])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .http("HTTP 401 user.auth.xboxlive.com"),
                  "an Xbox Live rejection names the step and status")
            check(http.requests.count == 1, "a rejected Xbox Live token stops the exchange")
        }
        for (xerr, expected, label) in [
            (2148916233, MicrosoftAuth.AuthError.noXbox, "no Xbox profile"),
            (2148916235, MicrosoftAuth.AuthError.region, "unsupported region"),
            (2148916236, MicrosoftAuth.AuthError.adultVerification, "adult verification"),
            (2148916237, MicrosoftAuth.AuthError.adultVerification, "adult verification (variant)"),
            (2148916238, MicrosoftAuth.AuthError.child, "child account"),
        ] {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"XErr":\#(xerr)}"#), 401),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == expected, "XSTS reports \(label)")
            check(http.requests.count == 2, "an XSTS rejection stops before Minecraft")
        }
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"XErr":2148916234}"#), 401),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .http("XSTS: 2148916234"), "an unknown XSTS code is kept")
        }
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token"}"#), 200),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .http("XSTS sign-in failed"),
                  "an XSTS answer without a user hash is refused")
        }

        // Minecraft's answers: app review, a bad token, entitlements, and the profile.
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token","DisplayClaims":{"xui":[{"uhs":"user-hash"}]}}"#), 200),
                .data(json(#"{"error":"invalid_app_registration"}"#), 403),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .notApproved, "an unapproved app is reported")
        }
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token","DisplayClaims":{"xui":[{"uhs":"user-hash"}]}}"#), 200),
                .data(json("unauthorized"), 401),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .http("Minecraft rejected the Xbox sign-in (HTTP 401)."),
                  "a rejected Xbox identity token names the step")
        }
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token","DisplayClaims":{"xui":[{"uhs":"user-hash"}]}}"#), 200),
                .data(json(#"{"access_token":"mc-token"}"#), 200),
                .data(json("unauthorized"), 401),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .http("Minecraft entitlement check failed (HTTP 401)."),
                  "an entitlement failure names the step")
        }
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token","DisplayClaims":{"xui":[{"uhs":"user-hash"}]}}"#), 200),
                .data(json(#"{"access_token":"mc-token"}"#), 200),
                .data(json(#"{"items":[{"name":"product_minecraft"}]}"#), 200),
                .data(json(#"{"error":"not found"}"#), 404),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .noProfile, "a 404 profile asks for a profile")
        }
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token","DisplayClaims":{"xui":[{"uhs":"user-hash"}]}}"#), 200),
                .data(json(#"{"access_token":"mc-token"}"#), 200),
                .data(json(#"{"items":[{"name":"product_minecraft"}]}"#), 200),
                .data(json("unavailable"), 500),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .http("Minecraft profile request failed (HTTP 500)."),
                  "a profile server error is not reported as a missing profile")
        }
        do {
            let http = FakeHTTP([
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token","DisplayClaims":{"xui":[{"uhs":"user-hash"}]}}"#), 200),
                .data(json(#"{"access_token":"mc-token"}"#), 200),
                .data(json(#"{"items":[{"name":"product_minecraft"}]}"#), 200),
                .data(json(#"{"id":"uuid"}"#), 200),
            ])
            let error = await caught { _ = try await MicrosoftAuth.minecraft("ms-access", endpoints(http, Clock())) }
            check(error as? MicrosoftAuth.AuthError == .noProfile, "a profile without a name asks for a profile")
        }

        // The whole sequence: device code, poll, Xbox, XSTS, Minecraft, entitlements, profile.
        do {
            let http = FakeHTTP([
                .data(json(#"{"device_code":"dc","user_code":"ABCD-EFGH","verification_uri":"https://microsoft.com/link","expires_in":900,"interval":1}"#), 200),
                .data(json(#"{"access_token":"ms-access","refresh_token":"ms-refresh"}"#), 200),
                .data(json(#"{"Token":"xbl-token"}"#), 200),
                .data(json(#"{"Token":"xsts-token","DisplayClaims":{"xui":[{"uhs":"user-hash","xid":"12345"}]}}"#), 200),
                .data(json(#"{"access_token":"mc-token","expires_in":86400}"#), 200),
                .data(json(#"{"items":[{"name":"game_minecraft"}]}"#), 200),
                .data(json(#"{"id":"uuid","name":"Steve"}"#), 200),
            ])
            let clock = Clock()
            let endpoints = endpoints(http, clock)
            let device = try await MicrosoftAuth.deviceCode(endpoints)
            let ms = try await MicrosoftAuth.poll(device, endpoints)
            let session = try await MicrosoftAuth.minecraft(ms.accessToken, endpoints)
            check(device.user_code == "ABCD-EFGH", "the end-to-end sign-in shows a code")
            check(ms.refreshToken == "ms-refresh", "the end-to-end sign-in keeps the refresh token")
            check(session.name == "Steve" && session.uuid == "uuid", "the end-to-end sign-in returns a session")
            check(http.requests.count == 7, "the end-to-end sign-in makes every exchange")
            check(clock.intervals == [1_000_000_000], "the end-to-end sign-in waits one poll interval")
        } catch {
            check(false, "end-to-end sign-in: \(error)")

        }

        if failures == 0 {
            print("Microsoft sign-in tests passed")
        } else {
            print("\(failures) Microsoft sign-in test(s) failed")
            exit(1)
        }
    }

    private static func endpoints(_ http: FakeHTTP, _ clock: Clock) -> MicrosoftAuth.Endpoints {
        MicrosoftAuth.Endpoints(clientID: "test-client", http: http, sleep: { try await clock.sleep($0) })
    }

    private static func json(_ text: String) -> Data {
        Data(text.utf8)
    }
}

/// Answers the sign-in's requests in order, and records them.
final class FakeHTTP: MicrosoftAuth.Transport, @unchecked Sendable {
    enum Answer {
        case data(Data, Int)
        case failure(Error)
    }

    private let lock = NSLock()
    private var answers: [Answer]
    private var asked: [URLRequest] = []

    init(_ answers: [Answer]) {
        self.answers = answers
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let answer = next(request)
        switch answer {
        case .data(let data, let code):
            let response = HTTPURLResponse(url: request.url!, statusCode: code,
                                           httpVersion: "HTTP/1.1", headerFields: nil)!
            return (data, response)
        case .failure(let error):
            throw error
        }
    }

    /// Records the request and takes its answer; sync so the lock is not taken from async code.
    private func next(_ request: URLRequest) -> Answer {
        lock.lock()
        defer { lock.unlock() }
        asked.append(request)
        return answers.isEmpty ? Answer.failure(URLError(.cannotConnectToHost)) : answers.removeFirst()
    }
}

/// Records the waits instead of sleeping, so a 15-minute code polls in a moment.
final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var slept: [UInt64] = []

    var intervals: [UInt64] {
        lock.lock()
        defer { lock.unlock() }
        return slept
    }

    func sleep(_ nanoseconds: UInt64) async throws {
        record(nanoseconds)
    }

    /// Sync, so the lock is not taken from async code.
    private func record(_ nanoseconds: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        slept.append(nanoseconds)
    }
}
