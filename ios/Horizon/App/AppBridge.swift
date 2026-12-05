import SwiftUI
import UIKit

/// The windows the Swift side owns above the game's: the launcher before Play, the touch
/// controls after. winit owns the app delegate and the game's own window.
@_silgen_name("hz_note")
private func hz_note(_ line: UnsafePointer<CChar>)

@MainActor
final class AppBridge {
    static let shared = AppBridge()

    private var launcherWindow: UIWindow?
    private var controlsWindow: UIWindow?
    let launcher = LauncherModel()

    private func makeWindow(level: UIWindow.Level) -> UIWindow {
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: UIScreen.main.bounds)
        }
        window.windowLevel = level
        return window
    }

    func showLauncher() {
        Paths.ensure()
        controlsWindow?.isHidden = true
        if launcherWindow == nil {
            let window = makeWindow(level: .normal + 2)
            let host = UIHostingController(rootView: LauncherView().environmentObject(launcher)
                .environmentObject(launcher.account).environmentObject(launcher.controls))
            window.rootViewController = host
            launcherWindow = window
        }
        launcherWindow?.isHidden = false
        launcherWindow?.makeKeyAndVisible()
    }

    func gameStarted() {
        launcherWindow?.isHidden = true
        launcherWindow = nil
        // The game's window (winit's) comes next; the controls go above it and let every
        // touch that misses a control through to it.
        let window = PassthroughWindow(frame: UIScreen.main.bounds)
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window.windowScene = scene
        }
        window.windowLevel = .normal + 1
        let controller = TouchControlsController(layout: launcher.controls, settings: launcher.settings)
        window.rootViewController = controller
        window.isHidden = false
        controlsWindow = window
        watchDisplayRate()
    }

    private var rateObservers: [NSObjectProtocol] = []

    /// What the display allows and what it is set to, written into the game's log on launch and on
    /// every trip to the background: the perf line's p50 says which rate a run got (8.2 ms is
    /// 120 Hz, 16.8 ms is 60), so a run that stays at 60 after returning can be read against these.
    private func watchDisplayRate() {
        AppBridge.noteDisplay("on start")
        guard rateObservers.isEmpty else { return }
        let pairs: [(Notification.Name, String)] = [
            (UIApplication.didBecomeActiveNotification, "active"),
            (UIApplication.willResignActiveNotification, "inactive"),
        ]
        for (name, event) in pairs {
            let observer = NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { AppBridge.noteDisplay(event) }
            }
            rateObservers.append(observer)
        }
    }

    private static func noteDisplay(_ event: String) {
        let line = "display \(event): up to \(UIScreen.main.maximumFramesPerSecond) Hz"
        line.withCString { hz_note($0) }
    }

    func gameFailed() {
        let reason = hz_last_error().map { String(cString: $0) }
        launcher.status = reason.map { String(localized: "The game did not start: \($0)") }
            ?? String(localized: "The game did not start. Log: Files → Horizon → logs.")
        showLauncher()
    }
}

/// A window that takes only the touches its views claim.
final class PassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self || hit === rootViewController?.view ? nil : hit
    }
}

// Called by Rust (crates/horizon-ios) on the main thread.

@_cdecl("hz_swift_show_launcher")
func hz_swift_show_launcher() {
    MainActor.assumeIsolated { AppBridge.shared.showLauncher() }
}

@_cdecl("hz_swift_game_started")
func hz_swift_game_started() {
    MainActor.assumeIsolated { AppBridge.shared.gameStarted() }
}

@_cdecl("hz_swift_game_failed")
func hz_swift_game_failed() {
    MainActor.assumeIsolated { AppBridge.shared.gameFailed() }
}

/// Sends a control line to the game.
func gameInput(_ line: String) {
    line.withCString { hz_input($0) }
}
