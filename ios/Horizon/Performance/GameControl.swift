import Foundation

enum GameControlError: LocalizedError, Equatable {
    case notRunning
    case noReply
    case invalidReply
    case game(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: return "The game is not running."
        case .noReply: return "The game did not answer."
        case .invalidReply: return "The game's answer was not valid JSON."
        case .game(let message): return message
        }
    }
}

/// The app's side of the in-process control channel (`hz_command`, crates/horizon-ios). One line
/// in, one JSON line out, exactly like `horizon-ctl`; serialized because the Rust reply buffer is
/// valid only until the next call.
final class GameControl {
    static let shared = GameControl()

    private let queue = DispatchQueue(label: "dev.neosay.izon.game-control", qos: .userInitiated)

    func send(_ line: String) async throws -> [String: Any] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String: Any], Error>) in
            queue.async {
                let reply: String? = line.withCString { pointer in
                    guard let answer = hz_command(pointer) else { return nil }
                    // The Rust buffer is reused by the next call: copy before leaving.
                    return String(cString: answer)
                }
                guard let reply else {
                    continuation.resume(throwing: GameControlError.noReply)
                    return
                }
                guard let data = reply.data(using: .utf8),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continuation.resume(throwing: GameControlError.invalidReply)
                    return
                }
                if let error = object["error"] as? String {
                    continuation.resume(throwing: GameControlError.game(error))
                } else {
                    continuation.resume(returning: object)
                }
            }
        }
    }

    func stats() async throws -> [String: Any] { try await send("stats") }
    func state() async throws -> [String: Any] { try await send("state") }
    func memory() async throws -> [String: Any] { try await send("memory") }

    /// The display refresh the game is actually presenting at, or 0 when it does not say.
    func measuredRefresh() async -> Int {
        guard let state = try? await state(),
              let display = state["display"] as? [String: Any] else { return 0 }
        if let hz = display["refresh_hz"] as? Int { return hz }
        if let hz = display["refresh_hz"] as? Double { return Int(hz) }
        return 0
    }
}
