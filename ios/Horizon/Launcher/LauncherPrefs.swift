import Foundation



/// The launcher's settings, kept in Library/<launcher>/launcher.json. Each launcher has its own.
struct LauncherPrefs: Codable {
    var renderDistance: Double = 8
    var sensitivity: Double = 0.25
    var controlScale: Double = 1
    var controlOpacity: Double = 1
    /// How fast a drag moves the menus' virtual cursor, and how large it is drawn.
    var cursorSpeed: Double = 1.4
    var cursorScale: Double = 1.5
    var lastWorld: String = ""
    /// Optional horizon-prepare service address; empty means Download + Import.
    var prepareService: String = ""
    /// Performance mode: the world renders at 75 % and rises to 100 % while the frame rate holds.
    var performanceMode: Bool = true
    /// FSR 3.1 frame interpolation: every second frame is made from its neighbours.
    var frameGeneration: Bool = false
    /// A hot phone gets a shorter render distance until it cools.
    var thermalGuard: Bool = true
    /// What `applyGraphics` last wrote, so an unchanged profile is not rewritten.
    var appliedGraphics: String = ""

    // Explicit graphics values. `resolutionScale == 0` means "follow performanceMode"; the other
    // zeros and empty strings are the game's own defaults, so an old launcher file behaves as before.
    var resolutionScale: Int = 0
    var dynamicResolution: Bool = false
    var lodDistance: Int = 0
    var textureBudgetMiB: Int = 0
    var workers: Int = 0
    var pacing: String = "efficient"
    var gpuCulling: String = "off"
    var batteryMode: Bool = false
    var shaderRenderDistance: Int = 0
    var shadowCache: Bool = false
    /// 0 follows the 120/60 choice; an optimiser plan may lower it for heat or memory.
    var targetFps: Int = 0

    /// The player's 60/120 answer. Nil until asked.
    var frameRateChoice: Int? = nil
    /// What the last Auto Optimize did, for the Play page and the explanation sheet.
    var optimized: Bool = false
    var optimizationSummary: String = ""
    var optimizationDate: Date? = nil
    /// The name nearby devices see.
    var nearbyName: String = ""

    init() {}

    /// Keys a file from an older launcher lacks keep their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        renderDistance = try c.decodeIfPresent(Double.self, forKey: .renderDistance) ?? renderDistance
        sensitivity = try c.decodeIfPresent(Double.self, forKey: .sensitivity) ?? sensitivity
        controlScale = try c.decodeIfPresent(Double.self, forKey: .controlScale) ?? controlScale
        controlOpacity = try c.decodeIfPresent(Double.self, forKey: .controlOpacity) ?? controlOpacity
        cursorSpeed = try c.decodeIfPresent(Double.self, forKey: .cursorSpeed) ?? cursorSpeed
        cursorScale = try c.decodeIfPresent(Double.self, forKey: .cursorScale) ?? cursorScale
        lastWorld = try c.decodeIfPresent(String.self, forKey: .lastWorld) ?? lastWorld
        prepareService = try c.decodeIfPresent(String.self, forKey: .prepareService) ?? prepareService
        performanceMode = try c.decodeIfPresent(Bool.self, forKey: .performanceMode) ?? performanceMode
        frameGeneration = try c.decodeIfPresent(Bool.self, forKey: .frameGeneration) ?? frameGeneration
        thermalGuard = try c.decodeIfPresent(Bool.self, forKey: .thermalGuard) ?? thermalGuard
        appliedGraphics = try c.decodeIfPresent(String.self, forKey: .appliedGraphics) ?? appliedGraphics
        resolutionScale = try c.decodeIfPresent(Int.self, forKey: .resolutionScale) ?? resolutionScale
        dynamicResolution = try c.decodeIfPresent(Bool.self, forKey: .dynamicResolution) ?? dynamicResolution
        lodDistance = try c.decodeIfPresent(Int.self, forKey: .lodDistance) ?? lodDistance
        textureBudgetMiB = try c.decodeIfPresent(Int.self, forKey: .textureBudgetMiB) ?? textureBudgetMiB
        workers = try c.decodeIfPresent(Int.self, forKey: .workers) ?? workers
        pacing = try c.decodeIfPresent(String.self, forKey: .pacing) ?? pacing
        gpuCulling = try c.decodeIfPresent(String.self, forKey: .gpuCulling) ?? gpuCulling
        batteryMode = try c.decodeIfPresent(Bool.self, forKey: .batteryMode) ?? batteryMode
        shaderRenderDistance = try c.decodeIfPresent(Int.self, forKey: .shaderRenderDistance) ?? shaderRenderDistance
        shadowCache = try c.decodeIfPresent(Bool.self, forKey: .shadowCache) ?? shadowCache
        targetFps = try c.decodeIfPresent(Int.self, forKey: .targetFps) ?? targetFps
        frameRateChoice = try c.decodeIfPresent(Int.self, forKey: .frameRateChoice) ?? frameRateChoice
        optimized = try c.decodeIfPresent(Bool.self, forKey: .optimized) ?? optimized
        optimizationSummary = try c.decodeIfPresent(String.self, forKey: .optimizationSummary) ?? optimizationSummary
        optimizationDate = try c.decodeIfPresent(Date.self, forKey: .optimizationDate) ?? optimizationDate
        nearbyName = try c.decodeIfPresent(String.self, forKey: .nearbyName) ?? nearbyName
    }

    var graphicsPrefs: LauncherGraphicsPrefs {
        LauncherGraphicsPrefs(
            renderDistance: Int(renderDistance), performanceMode: performanceMode,
            frameGeneration: frameGeneration, thermalGuard: thermalGuard,
            resolutionScale: resolutionScale, dynamicResolution: dynamicResolution,
            lodDistance: lodDistance, textureBudgetMiB: textureBudgetMiB, workers: workers,
            pacing: pacing, gpuCulling: gpuCulling, batteryMode: batteryMode,
            frameRateChoice: frameRateChoice)
    }

    mutating func apply(graphics: LauncherGraphicsPrefs) {
        renderDistance = Double(graphics.renderDistance)
        performanceMode = graphics.performanceMode
        frameGeneration = graphics.frameGeneration
        thermalGuard = graphics.thermalGuard
        resolutionScale = graphics.resolutionScale
        dynamicResolution = graphics.dynamicResolution
        lodDistance = graphics.lodDistance
        textureBudgetMiB = graphics.textureBudgetMiB
        workers = graphics.workers
        pacing = graphics.pacing
        gpuCulling = graphics.gpuCulling
        batteryMode = graphics.batteryMode
    }
}

/// The game's graphics file, horizon-graphics.txt beside options.txt (`key:value` lines, graphics.rs).
enum GraphicsFile {
    static func text(at url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func values(at url: URL) -> [String: String] {
        var found: [String: String] = [:]
        for line in text(at: url).split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { found[key] = value }
        }
        return found
    }

    static func set(_ values: [(String, String)], at url: URL) {
        var lines = text(at: url).split(whereSeparator: \.isNewline).map(String.init)
        for (key, value) in values {
            lines.removeAll { $0.hasPrefix("\(key):") }
            lines.append("\(key):\(value)")
        }
        write(lines.joined(separator: "\n") + "\n", at: url)
    }

    static func write(_ text: String, at url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// options.txt is vanilla's: the launcher changes only the keys it owns and keeps every other line.
enum OptionsFile {
    static func text(at url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func int(_ key: String, at url: URL) -> Int? {
        for line in text(at: url).split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":"), line[..<colon] == key else { continue }
            return Int(line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    static func set(_ key: String, value: String, at url: URL) {
        var lines = text(at: url).split(whereSeparator: \.isNewline).map(String.init)
        if lines.isEmpty { lines.append("version:4000") }
        lines.removeAll { $0.hasPrefix("\(key):") }
        lines.append("\(key):\(value)")
        GraphicsFile.write(lines.joined(separator: "\n") + "\n", at: url)
    }
}

/// The files an Auto Optimize replaced, so Restore puts the exact previous configuration back.
struct OptimizationSnapshot: Codable {
    var date: Date
    var graphicsText: String
    var optionsText: String
    var prefs: LauncherPrefs
}

/// No AI: the game's own switch (`horizon-extras.txt`), read and written by the launcher too
/// (horizon-core/src/no_ai.rs). The assistant hides while it is on; LAN hosting is not AI and stays.
enum NoAISettings {
    static func isOn(_ profile: RuntimeProfile) -> Bool {
        let text = (try? String(contentsOf: profile.extrasFile, encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isNewline).contains { line in
            guard let colon = line.firstIndex(of: ":") else { return false }
            return line[..<colon].trimmingCharacters(in: .whitespaces) == "noAi"
                && line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) == "true"
        }
    }

    static func set(_ profile: RuntimeProfile, on: Bool) {
        var lines = ((try? String(contentsOf: profile.extrasFile, encoding: .utf8)) ?? "")
            .split(whereSeparator: \.isNewline).map(String.init)
        lines.removeAll { $0.hasPrefix("noAi:") }
        lines.append("noAi:\(on)")
        GraphicsFile.write(lines.joined(separator: "\n") + "\n", at: profile.extrasFile)
    }
}

