import SwiftUI
import UIKit

/// Over the game's window, two modes:
/// - in the world with no screen open (`hz_playing`): the touch controls; a drag turns the view
///   and does nothing else, actions are buttons (LMB breaks and attacks, RMB uses and places);
/// - on every screen (menus, inventory, chests): the virtual mouse, a cursor moved like a
///   trackpad, under the menu layout's buttons (LMB, RMB, Back, the wheel, the keyboard: the
///   editor's "In menu" tab). A tap clicks at the cursor.
/// No finger reaches the game itself (horizon_client::ios drops winit's touches).
@MainActor
final class TouchControlsController: UIViewController {
    private let layout: ControlLayout
    private let settings: LauncherSettings
    private let look = LookView()
    private let mouse = VirtualMouseView()
    private var controls: [UIView] = []
    private var menuControls: [UIView] = []
    private let keyboard = KeyboardInputView()
    private var link: CADisplayLink?
    private var playing = false

    init(layout: ControlLayout, settings: LauncherSettings) {
        self.layout = layout
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        look.sensitivity = settings.sensitivity
        for v in [look, mouse] as [UIView] {
            v.frame = view.bounds
            v.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(v)
        }
        keyboard.frame = CGRect(x: -10, y: -10, width: 1, height: 1)
        view.addSubview(keyboard)
        rebuild()
        setPlaying(false)
        link = CADisplayLink(target: self, selector: #selector(tick))
        // A display link that asks for nothing gets whatever ProMotion decides, and on a scene
        // that changes little it steps down - 120, then 90, then 60, then 30 - which the game's
        // log showed as frames falling away with the GPU three quarters idle. Asking for the
        // range it actually needs keeps the display there.
        link?.preferredFrameRateRange = CAFrameRateRange(
            minimum: 60,
            maximum: Float(UIScreen.main.maximumFramesPerSecond),
            preferred: Float(UIScreen.main.maximumFramesPerSecond)
        )
        link?.add(to: .main, forMode: .common)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        place()
    }

    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var prefersStatusBarHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    /// A hardware keyboard's keys reach the game as the same control lines a touch button
    /// sends, so the game's own bindings decide what they do. Unmapped keys fall through.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key, let name = HardwareKeys.name(for: key) else { continue }
            gameInput(KeyCatalog.line("key.keyboard.\(name)", down: true))
            handled = true
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key, let name = HardwareKeys.name(for: key) else { continue }
            gameInput(KeyCatalog.line("key.keyboard.\(name)", down: false))
            handled = true
        }
        if !handled { super.pressesEnded(presses, with: event) }
    }

    @objc private func tick() {
        let now = hz_playing()
        if now != playing { setPlaying(now) }
        mouse.speed = CGFloat(settings.cursorSpeed)
        mouse.cursorScale = CGFloat(settings.cursorScale)
    }

    private func setPlaying(_ on: Bool) {
        playing = on
        // Between the world and a screen nothing stays held (a lost release keeps the player walking).
        gameInput("release")
        for case let b as ControlButtonView in controls + menuControls { b.reset() }
        (controls.first { $0 is JoystickView } as? JoystickView)?.reset()
        look.reset()
        mouse.reset()
        if !on { mouse.centre() }
        if on { keyboard.hide() }
        UIView.animate(withDuration: 0.15) { self.applyAlpha() }
        for v in controls + [look] { v.isUserInteractionEnabled = on }
        for v in menuControls + [mouse] { v.isUserInteractionEnabled = !on }
    }

    func rebuild() {
        controls.forEach { $0.removeFromSuperview() }
        menuControls.forEach { $0.removeFromSuperview() }
        controls = layout.buttons.map { button in
            let v: UIView
            switch button.action {
            case .joystick: v = JoystickView(button: button)
            case .hotbar: v = HotbarView(button: button)
            default: v = makeButton(button, pointer: false)
            }
            v.isUserInteractionEnabled = playing
            view.insertSubview(v, belowSubview: mouse)
            return v
        }
        // Over the mouse: a touch on one of these doesn't move the cursor.
        menuControls = layout.menu.compactMap { button in
            switch button.action {
            case .joystick, .hotbar: return nil
            default:
                let v = makeButton(button, pointer: true)
                v.isUserInteractionEnabled = !playing
                view.insertSubview(v, aboveSubview: mouse)
                return v
            }
        }
        place()
    }

    private func makeButton(_ button: ControlButton, pointer: Bool) -> ControlButtonView {
        let b = ControlButtonView(button: button)
        b.pointer = pointer
        b.onChat = { [weak self] in self?.chat() }
        b.onEdit = { [weak self] in self?.editLayout() }
        b.onKeyboard = { [weak self] in self?.keyboard.toggle() }
        return b
    }

    private var menuButtons: [ControlButton] {
        layout.menu.filter { $0.action != .joystick && $0.action != .hotbar }
    }

    private func place() {
        let bounds = view.bounds
        let scale = settings.controlScale
        for (v, b) in zip(controls, layout.buttons) {
            let w = b.size * scale
            let h = b.action == .hotbar ? w / 9 : w * b.aspect
            v.bounds = CGRect(x: 0, y: 0, width: w, height: h)
            v.center = CGPoint(x: bounds.width * b.x, y: bounds.height * b.y)
        }
        for (v, b) in zip(menuControls, menuButtons) {
            let w = b.size * scale
            v.bounds = CGRect(x: 0, y: 0, width: w, height: w * b.aspect)
            v.center = CGPoint(x: bounds.width * b.x, y: bounds.height * b.y)
        }
        mouse.layoutArea()
        applyAlpha()
    }

    /// The world's controls at their own opacity while playing; the mouse on the screens.
    private func applyAlpha() {
        look.alpha = playing ? 1 : 0
        mouse.alpha = playing ? 0 : 1
        for (v, b) in zip(controls, layout.buttons) {
            v.alpha = playing ? b.opacity * settings.controlOpacity : 0
        }
        for (v, b) in zip(menuControls, menuButtons) {
            v.alpha = playing ? 0 : b.opacity * settings.controlOpacity
        }
    }

    private func chat() {
        gameInput("key t tap")
        let alert = UIAlertController(title: String(localized: "Chat"), message: nil, preferredStyle: .alert)
        alert.addTextField { $0.placeholder = String(localized: "A message or /command") }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in
            gameInput("key esc tap")
        })
        alert.addAction(UIAlertAction(title: String(localized: "Send"), style: .default) { _ in
            let text = alert.textFields?.first?.text ?? ""
            if text.isEmpty {
                gameInput("key esc tap")
            } else {
                gameInput("type \(text)")
                gameInput("key enter tap")
            }
        })
        present(alert, animated: true)
    }

    private func editLayout() {
        gameInput("key esc tap") // pause while the layout changes
        let editor = UIHostingController(rootView: ControlEditorView(onDone: { [weak self] in
            self?.dismiss(animated: true)
            self?.rebuild()
        }).environmentObject(layout).environmentObject(settings))
        editor.modalPresentationStyle = .fullScreen
        editor.view.backgroundColor = .clear
        present(editor, animated: true)
    }
}

// MARK: - The view: a drag turns it, nothing else

/// Behind the other controls, over the whole screen, in the world: a drag turns the view
/// (`turn`). Taps and holds do nothing: breaking, attacking, using and placing are buttons.
final class LookView: UIView {
    var sensitivity: Double = 0.25
    private var finger: UITouch?
    private var last: CGPoint = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func reset() { finger = nil }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard finger == nil, let t = touches.first else { return }
        finger = t
        last = t.location(in: self)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        let p = t.location(in: self)
        let dx = p.x - last.x, dy = p.y - last.y
        last = p
        if dx != 0 || dy != 0 {
            gameInput(String(format: "turn %.3f %.3f", dx * sensitivity, dy * sensitivity))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let t = finger, touches.contains(t) { reset() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { reset() }
}

// MARK: - Virtual mouse

/// The screens' mouse: a drag anywhere moves the cursor (like a trackpad), a tap clicks at it,
/// two fingers up or down scroll. LMB and RMB can be held while another finger drags (moving
/// stacks in the inventory).
final class VirtualMouseView: UIView {
    private let cursor = UIImageView()
    private var position = CGPoint(x: 200, y: 200)
    private var finger: UITouch?
    private var last: CGPoint = .zero
    private var travelled: CGFloat = 0
    private var started = Date()
    private var scrollFrom: CGFloat?
    var speed: CGFloat = 1.4
    var cursorScale: CGFloat = 1.5 {
        didSet {
            guard cursorScale != oldValue else { return }
            cursor.image = Self.arrow(scale: cursorScale)
            cursor.sizeToFit()
            clamp()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        cursor.image = Self.arrow(scale: cursorScale)
        cursor.sizeToFit()
        cursor.isUserInteractionEnabled = false
        addSubview(cursor)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The Windows arrow: white with a black outline, tip at the top left.
    static func arrow(scale: CGFloat = 1.5) -> UIImage {
        let points: [CGPoint] = [(0, 0), (0, 17), (4, 13), (7, 20), (10, 19), (7, 12), (12, 12)]
            .map { CGPoint(x: CGFloat($0.0) * scale + 1, y: CGFloat($0.1) * scale + 1) }
        let size = CGSize(width: 13 * scale + 2, height: 21 * scale + 2)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let path = UIBezierPath()
            path.move(to: points[0])
            points.dropFirst().forEach { path.addLine(to: $0) }
            path.close()
            path.lineJoinStyle = .miter
            path.lineWidth = 1.2 * scale
            UIColor.white.setFill()
            UIColor.black.setStroke()
            path.fill()
            path.stroke()
        }
    }

    func layoutArea() { clamp() }

    func reset() {
        finger = nil
        scrollFrom = nil
    }

    func centre() {
        position = CGPoint(x: bounds.midX, y: bounds.midY)
        clamp()
        send()
    }

    /// The game's view: winit's window, below this one.
    private func gameView() -> UIView? {
        let windows = window?.windowScene?.windows ?? []
        return windows.first { !($0 is PassthroughWindow) && !$0.isHidden && $0.windowLevel == .normal }?
            .rootViewController?.view
    }

    private func clamp() {
        var area = bounds
        if let game = gameView() { area = game.convert(game.bounds, to: self) }
        position.x = min(max(position.x, area.minX), area.maxX - 1)
        position.y = min(max(position.y, area.minY), area.maxY - 1)
        // The arrow's tip is the hot spot, as on Windows.
        cursor.frame.origin = CGPoint(x: position.x - 1, y: position.y - 1)
    }

    /// The cursor to the game, in its view's pixels.
    private func send() {
        guard let game = gameView() else {
            // No game view found: the screen's pixels, which it fills on most devices.
            let scale = window?.screen.nativeScale ?? 2
            hz_pointer_move(Double(position.x * scale), Double(position.y * scale))
            return
        }
        let p = game.convert(position, from: self)
        let scale = game.contentScaleFactor
        // The game's picture has the safe area's size (winit's inner size: 724x355 points on a
        // notched 812x375 screen), stretched over the whole view: the view's points scale down to
        // it, or a click lands right of (and below) the cursor, the more so the further right.
        let safe = game.safeAreaLayoutGuide.layoutFrame.size
        let sx = safe.width > 0 && game.bounds.width > 0 ? safe.width / game.bounds.width : 1
        let sy = safe.height > 0 && game.bounds.height > 0 ? safe.height / game.bounds.height : 1
        hz_pointer_move(Double(p.x * sx * scale), Double(p.y * sy * scale))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let active = event?.allTouches?.filter { $0.view === self && $0.phase != .ended && $0.phase != .cancelled } ?? []
        if active.count >= 2 {
            // Two fingers: scroll.
            finger = nil
            scrollFrom = active.map { $0.location(in: self).y }.reduce(0, +) / CGFloat(active.count)
            return
        }
        guard finger == nil, let t = touches.first else { return }
        finger = t
        last = t.location(in: self)
        travelled = 0
        started = Date()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let from = scrollFrom {
            let active = event?.allTouches?.filter { $0.view === self } ?? []
            guard !active.isEmpty else { return }
            let y = active.map { $0.location(in: self).y }.reduce(0, +) / CGFloat(active.count)
            if abs(y - from) > 24 {
                hz_pointer_wheel(y > from ? 1 : -1)
                scrollFrom = y
            }
            return
        }
        guard let t = finger, touches.contains(t) else { return }
        let p = t.location(in: self)
        let dx = p.x - last.x, dy = p.y - last.y
        last = p
        travelled += hypot(dx, dy)
        position.x += dx * speed
        position.y += dy * speed
        clamp()
        send()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if scrollFrom != nil {
            let left = event?.allTouches?.filter { $0.view === self && $0.phase != .ended && $0.phase != .cancelled } ?? []
            if left.isEmpty { scrollFrom = nil }
            return
        }
        guard let t = finger, touches.contains(t) else { return }
        finger = nil
        // A tap clicks where the cursor is.
        if travelled < 10 && Date().timeIntervalSince(started) < 0.3 {
            send()
            hz_pointer_button(0, true)
            hz_pointer_button(0, false)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        finger = nil
        scrollFrom = nil
    }
}

/// A virtual mouse button on glass: held while the finger is down.
final class MouseButtonView: UIView {
    enum Kind {
        case button(UInt8)
        case key(String)
        case wheel(Float)
    }

    private let kind: Kind
    private var down = false

    init(title: String, symbol: String, kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        clipsToBounds = true
        layer.cornerCurve = .continuous
        layer.borderColor = UIColor.white.withAlphaComponent(0.55).cgColor
        layer.borderWidth = 1.5
        backgroundColor = UIColor.black.withAlphaComponent(0.45)
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        blur.isUserInteractionEnabled = false
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(blur)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 2
        stack.isUserInteractionEnabled = false
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = .white
        let label = UILabel()
        label.text = String(localized: String.LocalizationValue(title))
        label.textColor = .white
        label.font = .systemFont(ofSize: 11, weight: .bold)
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(label)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.width * 0.18
        subviews.first?.frame = bounds
    }

    private func highlight(_ on: Bool) {
        backgroundColor = on ? UIColor.white.withAlphaComponent(0.45) : UIColor.black.withAlphaComponent(0.45)
        transform = on ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity
    }

    func release() {
        if down, case .button(let b) = kind { hz_pointer_button(b, false) }
        down = false
        highlight(false)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        highlight(true)
        switch kind {
        case .button(let b):
            down = true
            hz_pointer_button(b, true)
        case .key(let k):
            gameInput("key \(k) tap")
        case .wheel(let lines):
            hz_pointer_wheel(lines)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        release()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        release()
    }
}

// MARK: - Movement stick

final class JoystickView: UIView {
    private let base = UIView()
    private let knob = UIView()
    private var finger: UITouch?
    private var held: Set<String> = []

    init(button: ControlButton) {
        super.init(frame: .zero)
        for v in [base, knob] {
            v.isUserInteractionEnabled = false
            v.layer.borderColor = UIColor.white.withAlphaComponent(0.5).cgColor
            v.layer.borderWidth = 1
            addSubview(v)
        }
        base.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        knob.backgroundColor = UIColor.white.withAlphaComponent(0.45)
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        blur.isUserInteractionEnabled = false
        blur.clipsToBounds = true
        base.insertSubview(blur, at: 0)
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        base.frame = bounds
        base.layer.cornerRadius = bounds.width / 2
        base.subviews.first?.frame = base.bounds
        base.subviews.first?.layer.cornerRadius = bounds.width / 2
        if finger == nil { centreKnob() }
    }

    private func centreKnob() {
        let k = bounds.width * 0.42
        knob.frame = CGRect(x: (bounds.width - k) / 2, y: (bounds.height - k) / 2, width: k, height: k)
        knob.layer.cornerRadius = k / 2
    }

    func reset() {
        finger = nil
        set([])
        centreKnob()
    }

    private func set(_ keys: Set<String>) {
        for k in held.subtracting(keys) { gameInput("key \(k) up") }
        for k in keys.subtracting(held) { gameInput("key \(k) down") }
        held = keys
    }

    private func update(_ p: CGPoint) {
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = bounds.width / 2
        var v = CGVector(dx: p.x - c.x, dy: p.y - c.y)
        let len = hypot(v.dx, v.dy)
        if len > r { v = CGVector(dx: v.dx / len * r, dy: v.dy / len * r) }
        knob.center = CGPoint(x: c.x + v.dx, y: c.y + v.dy)
        let m = min(len / r, 1)
        guard m > 0.25 else { set([]); return }
        // Eight directions, 45° each.
        let angle = atan2(-v.dy, v.dx) // 0 = right, π/2 = up
        let sector = Int((angle + .pi * 2 + .pi / 8).truncatingRemainder(dividingBy: .pi * 2) / (.pi / 4))
        let dirs: [Set<String>] = [["d"], ["w", "d"], ["w"], ["w", "a"], ["a"], ["s", "a"], ["s"], ["s", "d"]]
        var keys = dirs[sector % 8]
        // Pushed to the rim straight ahead: sprint.
        if m > 0.97 && sector == 2 { keys.insert("ctrl") }
        set(keys)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard finger == nil, let t = touches.first else { return }
        finger = t
        update(t.location(in: self))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        update(t.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = finger, touches.contains(t) else { return }
        reset()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        reset()
    }
}

// MARK: - Buttons

/// A button in the launcher-classic style: a dark translucent rounded square with a thin light
/// border and a white label (an SF Symbol above it, when set). Held while the finger is down,
/// or toggled by each tap; a combo presses its keys in order and releases them in reverse.
final class ControlButtonView: UIView {
    let button: ControlButton
    var onChat: (() -> Void)?
    var onEdit: (() -> Void)?
    var onKeyboard: (() -> Void)?
    /// Over the virtual mouse: mouse buttons press at its cursor.
    var pointer = false
    private static let textKeys = [
        "key.keyboard.escape": "escape", "key.keyboard.backspace": "backspace", "key.keyboard.enter": "enter",
    ]
    private var on = false
    private let icon = UIImageView()
    private let label = UILabel()

    init(button: ControlButton) {
        self.button = button
        super.init(frame: .zero)
        backgroundColor = UIColor.black.withAlphaComponent(0.45)
        layer.borderColor = UIColor.white.withAlphaComponent(0.55).cgColor
        layer.borderWidth = 1.5
        layer.cornerCurve = .continuous
        if let symbol = button.symbol, let image = UIImage(systemName: symbol) {
            icon.image = image
            icon.tintColor = .white
            icon.contentMode = .scaleAspectFit
            addSubview(icon)
        }
        label.text = button.label.isEmpty ? nil : button.label
        label.textColor = .white
        label.font = .systemFont(ofSize: 13, weight: .bold)
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.5
        label.textAlignment = .center
        label.shadowColor = .black
        label.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.width, bounds.height) * 0.18
        let inner = bounds.insetBy(dx: 5, dy: 5)
        if icon.image != nil && label.text != nil {
            icon.frame = CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: inner.height * 0.55)
            label.frame = CGRect(x: inner.minX, y: inner.minY + inner.height * 0.58, width: inner.width, height: inner.height * 0.42)
        } else {
            icon.frame = inner.insetBy(dx: inner.width * 0.18, dy: inner.height * 0.18)
            label.frame = inner
        }
    }

    func reset() {
        if on { send(false) }
        on = false
        highlight(false)
    }

    private func highlight(_ down: Bool) {
        backgroundColor = down ? UIColor.white.withAlphaComponent(0.45) : UIColor.black.withAlphaComponent(0.45)
        label.textColor = down ? .black : .white
        icon.tintColor = down ? .black : .white
    }

    private func send(_ down: Bool) {
        let parts = button.action.parts
        for part in down ? parts : parts.reversed() {
            if pointer, part.hasPrefix("mouse.") {
                let index: UInt8 = part == "mouse.right" ? 1 : part == "mouse.middle" ? 2 : 0
                hz_pointer_button(index, down)
            } else if pointer, let name = Self.textKeys[part] {
                // Over the screens Escape, Backspace and Enter work on the title's too (`text-key`).
                if down { gameInput("text-key \(name)") }
            } else {
                gameInput(KeyCatalog.line(part, down: down))
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        switch button.action {
        case .chat: highlight(true); onChat?()
        case .editLayout: highlight(true); onEdit?()
        case .keyboard: highlight(true); onKeyboard?()
        case .wheel(let lines): highlight(true); hz_pointer_wheel(Float(lines))
        default:
            if button.toggle {
                on.toggle()
                highlight(on)
                send(on)
            } else {
                highlight(true)
                send(true)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        switch button.action {
        case .chat, .editLayout, .keyboard, .wheel: highlight(false)
        default:
            if !button.toggle {
                highlight(false)
                send(false)
            }
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesEnded(touches, with: event)
    }
}

// MARK: - Hotbar

/// Nine slots over the game's hotbar: a touch selects the slot under it. Resize it in the
/// editor to sit exactly over the game's (it depends on the GUI scale).
final class HotbarView: UIView {
    init(button: ControlButton) {
        super.init(frame: .zero)
        layer.borderColor = UIColor.white.withAlphaComponent(0.5).cgColor
        layer.borderWidth = 1
        layer.cornerRadius = 6
    }

    required init?(coder: NSCoder) { fatalError() }

    private var slot = -1

    private func select(_ t: UITouch) {
        let x = t.location(in: self).x
        let s = min(max(Int(x / bounds.width * 9), 0), 8)
        if s != slot {
            slot = s
            UISelectionFeedbackGenerator().selectionChanged()
            gameInput("hotbar \(s + 1)")
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        slot = -1
        touches.first.map(select)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        touches.first.map(select)
    }
}

// MARK: - Keyboard

/// The system keyboard for the game, as PojavLauncher's: what is typed goes to whatever the game has
/// focused (a server's name or address, a world's name, a sign, a book), with Backspace and Enter.
final class KeyboardInputView: UIView, UIKeyInput {
    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var keyboardAppearance: UIKeyboardAppearance = .dark
    var returnKeyType: UIReturnKeyType = .done

    func toggle() { isFirstResponder ? hide() : show() }

    func show() {
        // The keyboard needs this window to be the key one.
        window?.makeKey()
        becomeFirstResponder()
    }

    func hide() {
        guard isFirstResponder else { return }
        resignFirstResponder()
        // The game's window takes the keys back.
        let game = window?.windowScene?.windows.first { !($0 is PassthroughWindow) && !$0.isHidden && $0.windowLevel == .normal }
        game?.makeKey()
    }

    func insertText(_ text: String) {
        if text == "\n" {
            gameInput("text-key enter")
            return
        }
        gameInput("text \(text)")
    }

    func deleteBackward() {
        gameInput("text-key backspace")
    }
}
