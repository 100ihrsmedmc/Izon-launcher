import Foundation

/// The thermal states, named as `ProcessInfo` names them, so the policy is testable without UIKit.
enum ThermalLevel: String, Codable, Equatable {
    case nominal
    case fair
    case serious
    case critical
}

/// What the display and the OS allow, and what the player chose. Pure: no UIKit, so it is tested on
/// the host toolchain and reused by the launcher and the assistant.
struct FrameRateDecision: Equatable {
    let supports120: Bool
    let maxRefresh: Int
    /// The rate the game is configured for. Never above what the display/OS can deliver.
    let effective: Int
    /// True only when a 120 Hz device has not been asked yet.
    let shouldAsk: Bool
    /// Why the effective rate is lower than the choice, when it is.
    let limitation: String?
}

enum FrameRatePolicy {
    static let sixty = 60
    static let oneTwenty = 120

    static func decide(maxRefresh: Int, choice: Int?, lowPowerMode: Bool,
                       thermal: ThermalLevel) -> FrameRateDecision {
        let refresh = max(30, min(240, maxRefresh))
        let supports120 = refresh >= 120
        let wanted = choice == oneTwenty ? oneTwenty : choice == sixty ? sixty : nil

        if !supports120 {
            return FrameRateDecision(
                supports120: false, maxRefresh: refresh, effective: min(sixty, refresh),
                shouldAsk: false,
                limitation: "The display tops out at \(refresh) Hz, so 60 FPS is the highest option.")
        }
        if lowPowerMode {
            return FrameRateDecision(
                supports120: true, maxRefresh: refresh, effective: sixty, shouldAsk: false,
                limitation: "Low Power Mode caps the display at 60 Hz.")
        }
        if thermal == .critical {
            return FrameRateDecision(
                supports120: true, maxRefresh: refresh, effective: sixty, shouldAsk: false,
                limitation: "The device is too hot: iOS is limiting performance, so 60 FPS is used.")
        }
        guard let wanted else {
            return FrameRateDecision(supports120: true, maxRefresh: refresh,
                                     effective: oneTwenty, shouldAsk: true, limitation: nil)
        }
        return FrameRateDecision(
            supports120: true, maxRefresh: refresh, effective: wanted, shouldAsk: false,
            limitation: thermal == .serious && wanted == oneTwenty
                ? "The device is warm: 120 FPS is selected, but iOS may drop frames until it cools."
                : nil)
    }

    /// The refresh the game reports it is actually presenting at (`state.display.refresh_hz`), or 0
    /// when the game is not running. Used before claiming 120 FPS.
    static func delivers120(measuredRefresh: Int) -> Bool { measuredRefresh >= 115 }

    /// The stored choice, ignoring anything that is not one of the two offered rates.
    static func normalizedChoice(_ stored: Int?) -> Int? {
        guard let stored else { return nil }
        return stored == oneTwenty ? oneTwenty : stored == sixty ? sixty : nil
    }
}
