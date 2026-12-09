import Foundation

/// IZON is the single Minecraft Java experience in this app. AIR and the nearby launcher are
/// deferred until they can be shipped without mixing runtimes or half-finished UI.
enum LauncherKind: String, Codable, Hashable {
    case izon

    var title: String { "IZON" }

    var tagline: String { "Minecraft: Java Edition 26.3" }

    /// What the Play page says under the wordmark.
    var introduction: String {
        "Minecraft: Java Edition 26.3, rewritten in Rust. The same world, the same rules, no Java."
    }
}

/// Every path IZON owns. It keeps the paths earlier versions used, so an update does not move a
/// player's worlds.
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

    static func of(_: LauncherKind) -> RuntimeProfile {
        let documents = Paths.documents
        let library = Paths.library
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
