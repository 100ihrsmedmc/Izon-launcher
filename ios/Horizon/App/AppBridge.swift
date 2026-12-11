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
    let hub = LauncherHub()
    var launcher: LauncherModel { hub.active }
    /// True from Play until the game stops; the assistant does not poll while it is false.
    private(set) var isGameRunning = false
    private var gameModel: LauncherModel?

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
        hub.active.profile.ensure()
        isGameRunning = false
        GameControllerInput.shared.stop()
        hub.discord.endSession()
        controlsWindow?.isHidden = true
        if launcherWindow == nil {
            let window = makeWindow(level: .normal + 2)
            let host = UIHostingController(rootView: LauncherView()
                .environmentObject(hub)
                .environmentObject(hub.account)
                .environmentObject(hub.discord))
            window.rootViewController = host
            launcherWindow = window
        }
        launcherWindow?.isHidden = false
        launcherWindow?.makeKeyAndVisible()
    }

    /// The local player's game mode, from the game (`hz_swift_game_mode`), for Rich Presence.
    func gameMode(_ mode: String?) {
        (gameModel ?? launcher).discord.setMode(mode)
    }

    func gameStarted() {
        isGameRunning = true
        gameModel = launcher
        GameControllerInput.shared.start()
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
        startHeat()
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

    private var heatLimited = false
    private var heatObserver: NSObjectProtocol?

    private func applyHeat() {
        guard let settings = gameModel?.settings else { return }
        guard settings.thermalGuard else { return }
        let chosen = Int(settings.renderDistance)
        let limit: Int?
        switch ProcessInfo.processInfo.thermalState {
        case .serious: limit = 6
        case .critical: limit = 4
        default: limit = nil
        }
        if let limit, limit < chosen {
            gameInput("render-distance \(limit)")
            heatLimited = true
        } else if heatLimited {
            gameInput("render-distance \(chosen)")
            heatLimited = false
        }
    }

    private static func noteDisplay(_ event: String) {
        let line = "display \(event): up to \(UIScreen.main.maximumFramesPerSecond) Hz"
        line.withCString { hz_note($0) }
    }

    func gameFailed() {
        isGameRunning = false
        gameModel = nil
        GameControllerInput.shared.stop()
        hub.discord.endSession()
        stopHeat()
        let reason = hz_last_error().map { String(cString: $0) }
        launcher.status = reason.map { String(localized: "The game did not start: \($0)") }
            ?? String(localized: "The game did not start. Log: Files → IZON → logs.")
        showLauncher()
    }

    private func startHeat() {
        guard heatObserver == nil else { return }
        heatObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { AppBridge.shared.applyHeat() }
        }
        applyHeat()
    }

    private func stopHeat() {
        if let heatObserver {
            NotificationCenter.default.removeObserver(heatObserver)
            self.heatObserver = nil
        }
        heatLimited = false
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

@_cdecl("hz_swift_game_mode")
func hz_swift_game_mode(_ mode: UnsafePointer<CChar>?) {
    let text = mode.map { String(cString: $0) }
    // The mode changes on the game's own thread and, in single player, on the server thread.
    Task { @MainActor in AppBridge.shared.gameMode(text) }
}

/// Sends a control line to the game.
func gameInput(_ line: String) {
    line.withCString { hz_input($0) }
}
