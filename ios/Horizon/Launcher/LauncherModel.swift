import Foundation
import SwiftUI

/// The launcher's settings, kept in Library/Horizon/launcher.json.
struct LauncherPrefs: Codable {
    var renderDistance: Double = 8
    var sensitivity: Double = 0.25
    var controlScale: Double = 1
    var controlOpacity: Double = 1
    var lastWorld: String = ""
    /// A hot phone gets a shorter render distance until it cools.
    var thermalGuard: Bool = true
    /// A prepare service the owner runs themselves; empty means Download + Import.
    var prepareService: String = ""

    init() {}

    /// Keys a file from an older launcher lacks keep their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        renderDistance = try c.decodeIfPresent(Double.self, forKey: .renderDistance) ?? renderDistance
        sensitivity = try c.decodeIfPresent(Double.self, forKey: .sensitivity) ?? sensitivity
        controlScale = try c.decodeIfPresent(Double.self, forKey: .controlScale) ?? controlScale
        controlOpacity = try c.decodeIfPresent(Double.self, forKey: .controlOpacity) ?? controlOpacity
        lastWorld = try c.decodeIfPresent(String.self, forKey: .lastWorld) ?? lastWorld
        thermalGuard = try c.decodeIfPresent(Bool.self, forKey: .thermalGuard) ?? thermalGuard
        prepareService = try c.decodeIfPresent(String.self, forKey: .prepareService) ?? prepareService
    }
}

@MainActor
final class LauncherSettings: ObservableObject {
    @Published var prefs: LauncherPrefs

    init(_ prefs: LauncherPrefs = LauncherPrefs()) { self.prefs = prefs }

    var renderDistance: Double { get { prefs.renderDistance } set { prefs.renderDistance = newValue } }
    var sensitivity: Double { get { prefs.sensitivity } set { prefs.sensitivity = newValue } }
    var controlScale: Double { get { prefs.controlScale } set { prefs.controlScale = newValue } }
    var controlOpacity: Double { get { prefs.controlOpacity } set { prefs.controlOpacity = newValue } }
    var lastWorld: String { get { prefs.lastWorld } set { prefs.lastWorld = newValue } }
    var thermalGuard: Bool { get { prefs.thermalGuard } set { prefs.thermalGuard = newValue } }
    var prepareService: String { get { prefs.prepareService } set { prefs.prepareService = newValue } }

    /// The most chunks this device's memory allows (`hz_max_render_distance`, the same figure
    /// the game caps itself with; 0 means iOS reports no limit, and 32 is the launcher's own cap).
    static let memoryRenderDistance: Int = {
        let limit = Int(hz_max_render_distance())
        return limit > 0 ? limit : 32
    }()

    static func load() -> LauncherSettings {
        let data = try? Data(contentsOf: Paths.settings)
        var prefs = data.flatMap { try? JSONDecoder().decode(LauncherPrefs.self, from: $0) } ?? LauncherPrefs()
        // A distance saved on a phone with more room is capped here: the game caps itself too,
        // but the slider should not offer what this device cannot hold.
        prefs.renderDistance = min(prefs.renderDistance, Double(memoryRenderDistance))
        return LauncherSettings(prefs)
    }

    func save() {
        try? FileManager.default.createDirectory(at: Paths.settings.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(prefs) { try? data.write(to: Paths.settings, options: .atomic) }
    }
}

/// The launcher's state and its Play.
@MainActor
final class LauncherModel: ObservableObject {
    let account = AccountStore()
    let gameFiles = GameFilesStore()
    let controls = ControlLayout()
    let settings = LauncherSettings.load()

    @Published var resourcesReady = Paths.resourcesReady
    @Published var status: String?
    @Published var importing = false
    /// What the last "Test" of the prepare service address said.
    @Published var prepareServiceStatus: String?
    @Published var worlds: [String] = []

    init() { refreshWorlds() }

    func refreshWorlds() {
        let saves = Paths.gameDir.appendingPathComponent("saves")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: saves.path)) ?? []
        worlds = names.filter { !$0.hasPrefix(".") }.sorted()
        resourcesReady = Paths.resourcesReady
    }

    var canPlay: Bool {
        account.hasAccount && resourcesReady
    }

    /// Asks the address in Settings whether it answers, without preparing anything.
    func testPrepareService() async {
        guard let address = PrepareService.address(settings.prepareService) else {
            prepareServiceStatus = String(localized: "No address")
            return
        }
        prepareServiceStatus = String(localized: "Checking…")
        prepareServiceStatus = await PrepareService.healthy(address)
            ? String(localized: "Answered ok")
            : String(localized: "No answer")
    }

    /// Copies a prepared resources folder (`.local/horizon-client/26.3`) picked in Files.
    func importResources(from url: URL) {
        importing = true
        status = nil
        Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var source = url
            // The parent folder (horizon-client/) picked instead of 26.3 itself.
            let nested = url.appendingPathComponent("26.3")
            if !FileManager.default.fileExists(atPath: url.appendingPathComponent("horizon-resources.json").path),
               FileManager.default.fileExists(atPath: nested.appendingPathComponent("horizon-resources.json").path) {
                source = nested
            }
            let message: String?
            if !FileManager.default.fileExists(atPath: source.appendingPathComponent("horizon-resources.json").path) {
                message = String(localized: "This folder has no horizon-resources.json. Choose the .local/horizon-client/26.3 folder horizon-prepare made.")
            } else {
                do {
                    try? FileManager.default.removeItem(at: Paths.resources)
                    try FileManager.default.createDirectory(at: Paths.resources.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: source, to: Paths.resources)
                    message = nil
                } catch {
                    message = error.localizedDescription
                }
            }
            await MainActor.run {
                self.importing = false
                self.status = message
                self.refreshWorlds()
            }
        }
    }

    /// Play with a local name or a fresh Microsoft session.
    func play(world: String?) {
        status = nil
        settings.save()
        controls.save()
        Task {
            do {
                let accountArgs = try await account.launchArguments()
                var args = [
                    "--game-dir", Paths.gameDir.path,
                    "--home", Paths.home.path,
                    "--resources", Paths.resources.path,
                    "--render-distance", String(Int(settings.renderDistance)),
                    "--fullscreen",
                ] + accountArgs
                if let world, !world.isEmpty {
                    args += ["--quickPlaySingleplayer", world]
                    settings.lastWorld = world
                    settings.save()
                }
                let json = String(data: try JSONSerialization.data(withJSONObject: args), encoding: .utf8)!
                if !json.withCString({ hz_play($0) }) {
                    status = String(localized: "The arguments could not be passed to the game.")
                }
            } catch {
                status = error.localizedDescription
            }
        }
    }
}
