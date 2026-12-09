import Foundation

/// The two launcher experiences in one app. IZON is the curated Minecraft Java experience; AIR is
/// the power-user experience for the same Rust runtime, with its own instance and settings.
enum LauncherKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case izon
    case air

    var id: String { rawValue }

    var title: String {
        switch self {
        case .izon: return "IZON"
        case .air: return "AIR"
        }
    }

    var tagline: String {
        switch self {
        case .izon: return "Minecraft: Java Edition 26.3"
        case .air: return "Rust runtime · power profile"
        }
    }

    /// What the Play page says under the wordmark.
    var introduction: String {
        switch self {
        case .izon:
            return "Minecraft: Java Edition 26.3, rewritten in Rust. The same world, the same rules, no Java."
        case .air:
            return "A separate AIR instance of the same Rust engine: its own worlds, packs, controls and renderer profile. Nothing here touches IZON."
        }
    }

    /// The stored choice, defaulting to IZON.
    static func saved() -> LauncherKind {
        let raw = UserDefaults.standard.string(forKey: "izon.launcher") ?? ""
        return LauncherKind(rawValue: raw) ?? .izon
    }

    func save() {
        UserDefaults.standard.set(rawValue, forKey: "izon.launcher")
    }
}

/// Every path one launcher owns. IZON keeps the paths earlier versions used, so an update does not
/// move a player's worlds; AIR gets its own tree beside them.
struct RuntimeProfile: Equatable {
    let kind: LauncherKind
    let gameDir: URL
    let resources: URL
    let minecraft: URL
    let home: URL
    let settingsFile: URL
    let controlsFile: URL
    let menuControlsFile: URL
    let modsManifest: URL
    let optimizationSnapshot: URL

    var optionsFile: URL { gameDir.appendingPathComponent("options.txt") }
    var graphicsFile: URL { gameDir.appendingPathComponent("horizon-graphics.txt") }
    var extrasFile: URL { gameDir.appendingPathComponent("horizon-extras.txt") }
    var modSwitchesFile: URL { gameDir.appendingPathComponent("horizon-mods.txt") }
    var savesDir: URL { gameDir.appendingPathComponent("saves", isDirectory: true) }

    static func of(_ kind: LauncherKind) -> RuntimeProfile {
        let documents = Paths.documents
        let library = Paths.library
        switch kind {
        case .izon:
            return RuntimeProfile(
                kind: .izon,
                gameDir: documents.appendingPathComponent("game", isDirectory: true),
                resources: documents.appendingPathComponent("resources/26.3", isDirectory: true),
                minecraft: documents.appendingPathComponent("minecraft", isDirectory: true),
                home: documents.appendingPathComponent("logs", isDirectory: true),
                settingsFile: library.appendingPathComponent("Horizon/launcher.json"),
                controlsFile: library.appendingPathComponent("Horizon/controls-v2.json"),
                menuControlsFile: library.appendingPathComponent("Horizon/controls-menu.json"),
                modsManifest: library.appendingPathComponent("Horizon/installed-mods.json"),
                optimizationSnapshot: library.appendingPathComponent("Horizon/optimize-snapshot.json"))
        case .air:
            let root = documents.appendingPathComponent("air", isDirectory: true)
            let settings = library.appendingPathComponent("AIR", isDirectory: true)
            return RuntimeProfile(
                kind: .air,
                gameDir: root.appendingPathComponent("game", isDirectory: true),
                resources: root.appendingPathComponent("resources/26.3", isDirectory: true),
                minecraft: root.appendingPathComponent("minecraft", isDirectory: true),
                home: root.appendingPathComponent("logs", isDirectory: true),
                settingsFile: settings.appendingPathComponent("launcher.json"),
                controlsFile: settings.appendingPathComponent("controls-v2.json"),
                menuControlsFile: settings.appendingPathComponent("controls-menu.json"),
                modsManifest: settings.appendingPathComponent("installed-mods.json"),
                optimizationSnapshot: settings.appendingPathComponent("optimize-snapshot.json"))
        }
    }

    var resourcesReady: Bool {
        FileManager.default.fileExists(atPath: resources.appendingPathComponent("horizon-resources.json").path)
    }

    func ensure() {
        for dir in [gameDir, resources.deletingLastPathComponent(), home,
                    settingsFile.deletingLastPathComponent()] {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
    }
}
