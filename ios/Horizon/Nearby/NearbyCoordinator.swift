import Darwin
import Foundation
import Network
import UIKit

/// Nearby play over Apple's supported no-internet transports: Bonjour discovery with
/// `includePeerToPeer` (Wi-Fi peer-to-peer/AWDL, or the same Wi-Fi network). Minecraft keeps
/// talking TCP: the host proxies accepted connections to its LAN world, and the guest exposes a
/// loopback TCP listener that Minecraft connects to. Bluetooth is not an IP transport on iOS and
/// is not claimed here (see ios/UPGRADE.md).
@MainActor
final class NearbyCoordinator: ObservableObject {
    @Published private(set) var candidates: [NearbyCandidate] = []
    @Published private(set) var hosting = false
    @Published private(set) var connected = false
    @Published private(set) var connecting = false
    @Published private(set) var status = "Not connected"
    @Published private(set) var error: String?
    @Published private(set) var method: NearbyMethod?
    @Published private(set) var hostPort = 0
    @Published private(set) var joinPort = 0

    private let queue = DispatchQueue(label: "dev.neosay.izon.nearby", qos: .userInitiated)
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var guestListener: NWListener?
    private var pumps: [ProxyPump] = []
    private var endpoints: [String: NWEndpoint] = [:]
    private var browseError: String?
    private var pendingEndpoint: NWEndpoint?

    deinit {
        listener?.cancel()
        browser?.cancel()
        guestListener?.cancel()
        pumps.forEach { $0.cancel() }
    }

    // MARK: Host

    /// Opens the current world to the network and advertises it. The game must already be in the
    /// world (Play starts it); this waits for it, then runs `lan open`.
    func startHosting(name: String, motd: String) async throws -> Int {
        stop()
        // Play starts the game on the next run loop; wait for it before opening the LAN world.
        for _ in 0..<240 {
            if AppBridge.shared.isGameRunning { break }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        guard AppBridge.shared.isGameRunning else {
            throw NearbyError.notPlaying
        }
        let port = try await openLan()
        hostPort = port
        let txt = NearbyPolicy.encodeTXT(NearbyPolicy.discoveryInfo(
            name: name, motd: motd, gamePort: port, directHost: Self.lanAddress(), directPort: port))
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        listener.service = NWListener.Service(name: name, type: NearbyPolicy.serviceType,
                                              domain: nil, txtRecord: txt)
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.acceptHost(connection) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.listenerState(state) }
        }
        listener.start(queue: queue)
        self.listener = listener
        hosting = true
        status = "Hosting on port \(port)"
        error = nil
        return port
    }

    private func acceptHost(_ connection: NWConnection) {
        guard let port = NWEndpoint.Port(rawValue: UInt16(hostPort)) else {
            connection.cancel()
            return
        }
        connection.start(queue: queue)
        let target = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        target.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                Task { @MainActor in self?.bridge(connection, target) }
            case .failed, .cancelled:
                connection.cancel()
            default:
                break
            }
        }
        target.start(queue: queue)
    }

    // MARK: Guest

    /// Joins a discovered host and returns the loopback port Minecraft should connect to. The
    /// proxy stays up after Play starts.
    func join(_ candidate: NearbyCandidate) async throws -> Int {
        stop(keepDiscovery: true)
        connecting = true
        defer { connecting = false }
        status = NearbyPolicy.stateText(connected: false, connecting: true, attempt: 0, lastError: nil)
        let resolved = try await resolveEndpoint(candidate)
        try await probe(resolved.endpoint)
        stopBrowsing()
        connected = true
        method = resolved.method
        status = "Connected to \(candidate.name) · \(resolved.method.label)"
        error = nil
        let port = try await startLoopback()
        joinPort = port
        pendingEndpoint = resolved.endpoint
        return port
    }

    private func resolveEndpoint(_ candidate: NearbyCandidate) async throws -> (endpoint: NWEndpoint, method: NearbyMethod) {
        if let host = candidate.directHost, let port = candidate.directPort,
           let directPort = NWEndpoint.Port(rawValue: UInt16(port)) {
            let direct = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: directPort)
            if await reachable(direct) {
                return (direct, .sameNetwork)
            }
        }
        if let endpoint = endpoints[candidate.id] {
            return (endpoint, .peerToPeer)
        }
        throw NearbyError.hostUnavailable
    }

    private func reachable(_ endpoint: NWEndpoint) async -> Bool {
        let connection = NWConnection(to: endpoint, using: Self.peerParameters())
        do {
            try await ready(connection, timeout: 2)
            connection.cancel()
            return true
        } catch {
            connection.cancel()
            return false
        }
    }

    private func probe(_ endpoint: NWEndpoint) async throws {
        let connection = NWConnection(to: endpoint, using: Self.peerParameters())
        do {
            try await ready(connection, timeout: 10)
            connection.cancel()
        } catch {
            connection.cancel()
            throw NearbyError.cannotConnect
        }
    }

    private func startLoopback() async throws -> Int {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredInterfaceType = .loopback
        let listener = try NWListener(using: params, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.acceptGuest(connection) }
        }
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                if case .failed(let error) = state {
                    self?.error = error.localizedDescription
                }
            }
        }
        listener.start(queue: queue)
        guestListener = listener
        return try await waitForPort(listener)
    }

    private func acceptGuest(_ connection: NWConnection) {
        guard let endpoint = pendingEndpoint else {
            connection.cancel()
            return
        }
        connection.start(queue: queue)
        let outbound = NWConnection(to: endpoint, using: Self.peerParameters())
        outbound.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                Task { @MainActor in self?.bridge(connection, outbound) }
            case .failed, .cancelled:
                connection.cancel()
            default:
                break
            }
        }
        outbound.start(queue: queue)
    }

    // MARK: Browse

    func startBrowsing() {
        stopBrowsing()
        let browser = NWBrowser(for: .bonjour(type: NearbyPolicy.serviceType, domain: nil),
                                using: Self.peerParameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.update(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .failed(let error):
                    self?.browseError = error.localizedDescription
                case .waiting(let error):
                    self?.browseError = error.localizedDescription
                default:
                    self?.browseError = nil
                }
            }
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var found: [NearbyCandidate] = []
        var map: [String: NWEndpoint] = [:]
        for result in results {
            guard case let .bonjour(txt) = result.metadata,
                  let candidate = NearbyPolicy.candidate(serviceName: String(describing: result.endpoint),
                                                         txt: NearbyPolicy.decodeTXT(txt.data)) else { continue }
            found.append(candidate)
            map[candidate.id] = result.endpoint
        }
        endpoints = map
        candidates = found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        if candidates.isEmpty, let browseError {
            status = browseError
        } else if !hosting && !connected {
            status = candidates.isEmpty ? "No nearby worlds yet" : "\(candidates.count) nearby"
        }
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
        candidates = []
        endpoints = [:]
        browseError = nil
    }

    /// Stops discovery, hosting and every proxy. Called when the page closes or the launcher changes.
    /// `keepDiscovery` lets Join keep the results it is about to connect to.
    func stop(keepDiscovery: Bool = false) {
        listener?.cancel()
        listener = nil
        guestListener?.cancel()
        guestListener = nil
        pumps.forEach { $0.cancel() }
        pumps = []
        if !keepDiscovery { stopBrowsing() }
        hosting = false
        connected = false
        connecting = false
        method = nil
        hostPort = 0
        joinPort = 0
        pendingEndpoint = nil
        status = "Not connected"
    }

    // MARK: Plumbing

    private func bridge(_ a: NWConnection, _ b: NWConnection) {
        let pump = ProxyPump(a: a, b: b) { [weak self] closedPump, error in
            Task { @MainActor in
                self?.pumps.removeAll { $0 === closedPump }
                if let error {
                    self?.error = error.localizedDescription
                    self?.status = NearbyPolicy.stateText(connected: false, connecting: false,
                                                          attempt: 0, lastError: error.localizedDescription)
                }
            }
        }
        pumps.append(pump)
        pump.start()
    }

    private func listenerState(_ state: NWListener.State) {
        switch state {
        case .failed(let error):
            self.error = error.localizedDescription
            hosting = false
        case .cancelled:
            hosting = false
        default:
            break
        }
    }

    private func openLan() async throws -> Int {
        // The world has to be open before `lan open` is accepted. Give a slow load a minute.
        var playing = false
        for _ in 0..<120 {
            if let state = try? await GameControl.shared.state(),
               let screen = state["screen"] as? String, screen == "Playing" {
                playing = true
                break
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        guard playing else { throw NearbyError.noWorld }
        let reply = try await GameControl.shared.send("lan open 25565")
        if let port = reply["port"] as? Int { return port }
        if let port = reply["port"] as? Double { return Int(port) }
        throw NearbyError.lanFailed
    }

    private func waitForPort(_ listener: NWListener) async throws -> Int {
        for _ in 0..<50 {
            if let port = listener.port?.rawValue { return Int(port) }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        throw NearbyError.loopbackFailed
    }

    private func ready(_ connection: NWConnection, timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let gate = ContinuationGate()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: gate.finish(continuation, .success(()))
                case .failed(let error): gate.finish(continuation, .failure(error))
                case .cancelled: gate.finish(continuation, .failure(NearbyError.cannotConnect))
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                gate.finish(continuation, .failure(NearbyError.cannotConnect))
            }
        }
    }

    private static func peerParameters() -> NWParameters {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        params.allowLocalEndpointReuse = true
        return params
    }

    /// The device's IPv4 address on the current Wi-Fi/Ethernet interface, for the direct fast path.
    static func lanAddress() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let interface = current.pointee
            guard interface.ifa_addr?.pointee.sa_family == UInt8(AF_INET) else {
                pointer = interface.ifa_next
                continue
            }
            let name = String(cString: interface.ifa_name)
            guard name == "en0" || name == "en1" else {
                pointer = interface.ifa_next
                continue
            }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len),
                           &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let text = String(cString: host)
                if !text.hasPrefix("169.254.") { address = text }
            }
            pointer = interface.ifa_next
        }
        return address
    }
}

enum NearbyError: LocalizedError {
    case notPlaying
    case noWorld
    case lanFailed
    case hostUnavailable
    case cannotConnect
    case loopbackFailed

    var errorDescription: String? {
        switch self {
        case .notPlaying: return "Start a world first, then host it nearby."
        case .noWorld: return "The world did not finish loading."
        case .lanFailed: return "The game did not open the world to the network."
        case .hostUnavailable: return "The host is no longer advertising. Search again."
        case .cannotConnect: return "Could not reach the host. Check that both devices are close and Wi-Fi is on."
        case .loopbackFailed: return "Could not open the local proxy for the game."
        }
    }
}

/// Resumes a checked continuation once, even when a state change and the timeout race.
private final class ContinuationGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func finish(_ continuation: CheckedContinuation<Void, Error>, _ result: Result<Void, Error>) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        continuation.resume(with: result)
    }
}

/// Copies bytes both ways between two TCP connections. Only reads again after the other side has
/// accepted the previous chunk, so a slow side applies backpressure instead of buffering without end.
final class ProxyPump {
    private let a: NWConnection
    private let b: NWConnection
    private let onClose: (ProxyPump, NWError?) -> Void
    private let queue = DispatchQueue(label: "dev.neosay.izon.nearby.pump", qos: .userInitiated)
    private var closed = false

    init(a: NWConnection, b: NWConnection, onClose: @escaping (ProxyPump, NWError?) -> Void) {
        self.a = a
        self.b = b
        self.onClose = onClose
    }

    func start() {
        receive(from: a, to: b)
        receive(from: b, to: a)
    }

    func cancel() {
        queue.async {
            guard !self.closed else { return }
            self.closed = true
            self.a.cancel()
            self.b.cancel()
        }
    }

    private func receive(from source: NWConnection, to sink: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            if let error {
                self.close(error)
                return
            }
            if let data, !data.isEmpty {
                sink.send(content: data, completion: .contentProcessed { [weak self] error in
                    guard let self else { return }
                    if let error {
                        self.close(error)
                    } else {
                        self.receive(from: source, to: sink)
                    }
                })
            } else if complete {
                self.close(nil)
            } else {
                self.receive(from: source, to: sink)
            }
        }
    }

    private func close(_ error: NWError?) {
        queue.async {
            guard !self.closed else { return }
            self.closed = true
            self.a.cancel()
            self.b.cancel()
            self.onClose(self, error)
        }
    }
}
