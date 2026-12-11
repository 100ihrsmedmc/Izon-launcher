import Foundation
import GameController
import UIKit

/// The control protocol's names for the keys a hardware keyboard reports. The game's key
/// names are the same ones the touch layouts use (`key.keyboard.…`).
enum HardwareKeys {
    static func name(for key: UIKey) -> String? {
        switch key.keyCode {
        case .keyboardEscape: return "escape"
        case .keyboardReturnOrEnter: return "enter"
        case .keyboardSpacebar: return "space"
        case .keyboardTab: return "tab"
        case .keyboardDeleteOrBackspace: return "backspace"
        case .keyboardDeleteForward: return "delete"
        case .keyboardLeftArrow: return "left"
        case .keyboardRightArrow: return "right"
        case .keyboardUpArrow: return "up"
        case .keyboardDownArrow: return "down"
        case .keyboardHome: return "home"
        case .keyboardEnd: return "end"
        case .keyboardPageUp: return "page.up"
        case .keyboardPageDown: return "page.down"
        case .keyboardInsert: return "insert"
        case .keyboardCapsLock: return "caps.lock"
        case .keyboardLeftShift: return "left.shift"
        case .keyboardRightShift: return "right.shift"
        case .keyboardLeftControl: return "left.control"
        case .keyboardRightControl: return "right.control"
        case .keyboardLeftAlt: return "left.alt"
        case .keyboardRightAlt: return "right.alt"
        case .keyboardLeftGUI: return "left.win"
        case .keyboardRightGUI: return "right.win"
        case .keyboardF1: return "f1"
        case .keyboardF2: return "f2"
        case .keyboardF3: return "f3"
        case .keyboardF4: return "f4"
        case .keyboardF5: return "f5"
        case .keyboardF6: return "f6"
        case .keyboardF7: return "f7"
        case .keyboardF8: return "f8"
        case .keyboardF9: return "f9"
        case .keyboardF10: return "f10"
        case .keyboardF11: return "f11"
        case .keyboardF12: return "f12"
        case .keyboardHyphen: return "minus"
        case .keyboardEqualSign: return "equal"
        case .keyboardOpenBracket: return "left.bracket"
        case .keyboardCloseBracket: return "right.bracket"
        case .keyboardBackslash: return "backslash"
        case .keyboardSemicolon: return "semicolon"
        case .keyboardQuote: return "apostrophe"
        case .keyboardComma: return "comma"
        case .keyboardPeriod: return "period"
        case .keyboardSlash: return "slash"
        case .keyboardGraveAccentAndTilde: return "grave.accent"
        default: break
        }
        // Letters, digits and the number row come through their characters, whatever the
        // keyboard's language; the game's names are the US layout's, as Minecraft's are.
        let text = key.charactersIgnoringModifiers.lowercased()
        if text.count == 1, let c = text.first, c.isLetter || c.isNumber {
            return String(c)
        }
        return nil
    }
}

/// Hardware keyboards and Bluetooth game controllers over the running game. Both feed the
/// same control lines as the touch controls (`hz_input`), so the game's existing key binding
/// and `pad.rs` paths see them; nothing here assumes a chip or a controller model.
@MainActor
final class GameControllerInput {
    static let shared = GameControllerInput()

    /// Degrees a second at full right-stick deflection.
    var lookSpeed: Double = 240

    private var observers: [NSObjectProtocol] = []
    private var controllers: [GCController] = []
    private var held: Set<String> = []
    private var link: CADisplayLink?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        let centre = NotificationCenter.default
        observers.append(centre.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) {
            [weak self] note in
            MainActor.assumeIsolated {
                guard let controller = note.object as? GCController else { return }
                self?.attach(controller)
            }
        })
        observers.append(centre.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) {
            [weak self] note in
            MainActor.assumeIsolated {
                guard let controller = note.object as? GCController else { return }
                self?.detach(controller)
            }
        })
        for controller in GCController.controllers() { attach(controller) }
        GCController.startWirelessControllerDiscovery {}
        let link = CADisplayLink(target: self, selector: #selector(tick))
        // Ask for the display's fastest rate; `tick` measures its own delta, so the look speed
        // is the same at 60 and 120 Hz.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        guard started else { return }
        started = false
        releaseAll()
        link?.invalidate()
        link = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        for controller in controllers {
            controller.extendedGamepad?.valueChangedHandler = nil
            controller.microGamepad?.valueChangedHandler = nil
        }
        controllers.removeAll()
        GCController.stopWirelessControllerDiscovery()
    }

    /// The glyph family the game's pad shows for this controller (`pad family` in `pad.rs`).
    private func family(_ controller: GCController) -> String {
        let category = controller.productCategory.lowercased()
        if category.contains("dualsense") || category.contains("dualshock")
            || category.contains("playstation") {
            return "playstation"
        }
        if category.contains("xbox") { return "xbox" }
        if category.contains("switch") || category.contains("nintendo") { return "nintendo" }
        return "auto"
    }

    private func attach(_ controller: GCController) {
        guard !controllers.contains(where: { $0 === controller }) else { return }
        controllers.append(controller)
        controller.handlerQueue = .main
        gameInput("pad family \(family(controller))")
        if let pad = controller.extendedGamepad {
            pad.valueChangedHandler = { [weak self] pad, _ in
                MainActor.assumeIsolated { self?.buttons(pad) }
            }
        } else if let pad = controller.microGamepad {
            pad.valueChangedHandler = { [weak self] pad, _ in
                MainActor.assumeIsolated { self?.buttons(pad) }
            }
        }
    }

    private func detach(_ controller: GCController) {
        controllers.removeAll { $0 === controller }
        controller.extendedGamepad?.valueChangedHandler = nil
        controller.microGamepad?.valueChangedHandler = nil
        releaseAll()
    }

    private func buttons(_ pad: GCExtendedGamepad) {
        key("space", pad.buttonA.isPressed)
        key("left.shift", pad.buttonB.isPressed)
        key("e", pad.buttonX.isPressed)
        key("f", pad.buttonY.isPressed)
        key("left.control", pad.leftShoulder.isPressed)
        key("q", pad.rightShoulder.isPressed)
        mouse("left", pad.leftTrigger.isPressed)
        mouse("right", pad.rightTrigger.isPressed)
        key("escape", pad.buttonMenu.isPressed)
        key("escape", pad.buttonOptions?.isPressed ?? false)
        key("up", pad.dpad.up.isPressed)
        key("down", pad.dpad.down.isPressed)
        key("left", pad.dpad.left.isPressed)
        key("right", pad.dpad.right.isPressed)
    }

    private func buttons(_ pad: GCMicroGamepad) {
        key("space", pad.buttonA.isPressed)
        key("escape", pad.buttonX.isPressed)
        key("left", pad.dpad.left.isPressed)
        key("right", pad.dpad.right.isPressed)
        key("up", pad.dpad.up.isPressed)
        key("down", pad.dpad.down.isPressed)
    }

    @objc private func tick() {
        guard hz_playing(), let pad = controllers.compactMap({ $0.extendedGamepad }).first else {
            // A quit with a stick held must not leave the key down for the next world.
            releaseAll()
            return
        }
        let move = pad.leftThumbstick
        let dead: Float = 0.22
        let moveX = move.xAxis.value
        let moveY = move.yAxis.value
        key("w", moveY > dead)
        key("s", moveY < -dead)
        key("a", moveX < -dead)
        key("d", moveX > dead)
        let look = pad.rightThumbstick
        let lookX = look.xAxis.value
        let lookY = look.yAxis.value
        let magnitude = max(abs(lookX), abs(lookY))
        if magnitude > 0.15 {
            // ProMotion fires this link up to 120 times a second: scale by the frame the link
            // measured, not by an assumed 60, or a 120 Hz screen turns twice as fast.
            let dt = link.map { min(max($0.targetTimestamp - $0.timestamp, 1.0 / 240.0), 0.1) }
                ?? (1.0 / 60.0)
            let step = lookSpeed * dt
            gameInput(String(format: "turn %.3f %.3f", Double(lookX) * step, Double(lookY) * step))
        }
    }

    private func key(_ name: String, _ down: Bool) {
        let id = "key.keyboard.\(name)"
        guard down != held.contains(id) else { return }
        if down { held.insert(id) } else { held.remove(id) }
        gameInput(KeyCatalog.line(id, down: down))
    }

    private func mouse(_ button: String, _ down: Bool) {
        let id = "mouse.\(button)"
        guard down != held.contains(id) else { return }
        if down { held.insert(id) } else { held.remove(id) }
        gameInput(KeyCatalog.line(id, down: down))
    }

    private func releaseAll() {
        for id in held { gameInput(KeyCatalog.line(id, down: false)) }
        held.removeAll()
    }
}
