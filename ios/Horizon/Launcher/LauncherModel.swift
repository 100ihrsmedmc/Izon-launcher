import Foundation
import SwiftUI
import UIKit

@MainActor
final class LauncherSettings: ObservableObject {
    @Published var prefs: LauncherPrefs
    let profile: RuntimeProfile

    init(profile: RuntimeProfile, prefs: LauncherPrefs = LauncherPrefs()) {
        self.profile = profile
        self.prefs = prefs
    }

    var renderDistance: Double { get { prefs.renderDistance } set { prefs.renderDistance = newValue } }
    var sensitivity: Double { get { prefs.sensitivity } set { prefs.sensitivity = newValue } }
    var controlScale: Double { get { prefs.controlScale } set { prefs.controlScale = newValue } }
    var controlOpacity: Double { get { prefs.controlOpacity } set { prefs.controlOpacity = newValue } }
    var cursorSpeed: Double { get { prefs.cursorSpeed } set { prefs.cursorSpeed = newValue } }
    var cursorScale: Double { get { prefs.cursorScale } set { prefs.cursorScale = newValue } }
    var lastWorld: String { get { prefs.lastWorld } set { prefs.lastWorld = newValue } }
    var prepareService: String { get { prefs.prepareService } set { prefs.prepareService = newValue } }
    var performanceMode: Bool { get { prefs.performanceMode } set { prefs.performanceMode = newValue } }
    var frameGeneration: Bool { get { prefs.frameGeneration } set { prefs.frameGeneration = newValue } }
    var thermalGuard: Bool { get { prefs.thermalGuard } set { prefs.thermalGuard = newValue } }

    /// What the display and the OS allow right now.
    var frameRateDecision: FrameRateDecision {
        FrameRatePolicy.decide(
            maxRefresh: UIScreen.main.maximumFramesPerSecond,
            choice: FrameRatePolicy.normalizedChoice(prefs.frameRateChoice),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermal: DeviceProbe.thermal(ProcessInfo.processInfo.thermalState))
    }

    var effectiveTargetFps: Int {
        let decision = frameRateDecision
        return prefs.targetFps > 0 ? min(prefs.targetFps, decision.effective) : decision.effective
    }

    var effectiveResolutionScale: Int {
        prefs.resolutionScale > 0 ? prefs.resolutionScale : (prefs.performanceMode ? 75 : 100)
    }

    var effectiveDynamicResolution: Bool {
        prefs.resolutionScale > 0 ? prefs.dynamicResolution : prefs.performanceMode
    }

    /// Remembers a 120/60 answer and writes it now. The next Play uses it.
    func setFrameRate(_ rate: Int) {
        prefs.frameRateChoice = rate == FrameRatePolicy.oneTwenty ? FrameRatePolicy.oneTwenty : FrameRatePolicy.sixty
        prefs.targetFps = 0
        applyGraphics(force: true)
        save()
    }

    /// Writes the launcher's switches into horizon-graphics.txt and maxFps into options.txt, once
    /// per change: what the player sets in the game's own Graphics screen afterwards stays until a
    /// switch here is flipped again.
    func applyGraphics(force: Bool = false) {
        let fps = effectiveTargetFps
        let scale = effectiveResolutionScale
        let dynamic = effectiveDynamicResolution
        let values: [(String, String)] = [
            ("resolutionScale", String(scale)),
            ("dynamicResolution", dynamic ? "true" : "false"),
            ("targetFps", String(fps)),
            ("frameGeneration", "off"),
            ("lodDistance", String(prefs.lodDistance)),
            ("textureBudgetMiB", String(prefs.textureBudgetMiB)),
            ("workers", String(prefs.workers)),
            ("pacing", prefs.pacing),
            ("gpuCulling", prefs.gpuCulling),
            ("batteryMode", prefs.batteryMode ? "true" : "false"),
            ("shaderRenderDistance", String(prefs.shaderRenderDistance)),
            ("shadowCache", prefs.shadowCache ? "true" : "false"),
        ]
        let wanted = values.map { "\($0.0)=\($0.1)" }.joined(separator: "|") + "|maxFps=\(fps)"
        guard force || wanted != prefs.appliedGraphics else { return }
        GraphicsFile.set(values, at: profile.graphicsFile)
        OptionsFile.set("maxFps", value: String(fps), at: profile.optionsFile)
        prefs.appliedGraphics = wanted
        save()
    }

    /// The most chunks this device's memory allows (`hz_max_render_distance`, the same figure
    /// the game caps itself with; 0 means iOS reports no limit, and 32 is the launcher's own cap).
    static let memoryRenderDistance: Int = {
        let limit = Int(hz_max_render_distance())
        return limit > 0 ? limit : 32
    }()

    static func load(profile: RuntimeProfile) -> LauncherSettings {
        let data = try? Data(contentsOf: profile.settingsFile)
        let prefs = data.flatMap { try? JSONDecoder().decode(LauncherPrefs.self, from: $0) }
        return LauncherSettings(profile: profile, prefs: prefs ?? LauncherPrefs())
    }

    func save() {
        try? FileManager.default.createDirectory(at: profile.settingsFile.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(prefs) {
            try? data.write(to: profile.settingsFile, options: .atomic)
        }
    }
}

/// The launcher's state and its Play, for one launcher experience.
@MainActor
final class LauncherModel: ObservableObject {
    let profile: RuntimeProfile
    let account: AccountStore
    let gameFiles: GameFilesStore
    let controls: ControlLayout
    let settings: LauncherSettings
    let mods: ModsStore
    let discord: DiscordStore

    @Published var resourcesReady: Bool
    @Published var status: String?
    @Published var importing = false
    /// What the last "Test" of the prepare service address said.
    @Published var prepareServiceStatus: String?
    @Published var worlds: [String] = []
    @Published var optimizationPlan: OptimizationPlan?
    @Published var optimizationMessage: String?
    @Published var performanceReport: PerformanceReport?
    @Published var analyzing = false

    init(profile: RuntimeProfile, account: AccountStore, discord: DiscordStore) {
        self.profile = profile
        self.account = account
        self.discord = discord
        gameFiles = GameFilesStore(directory: profile.minecraft)
        controls = ControlLayout(profile: profile)
        settings = LauncherSettings.load(profile: profile)
        mods = ModsStore(profile: profile)
        resourcesReady = profile.resourcesReady
        refreshWorlds()
    }

    func refreshWorlds() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: profile.savesDir.path)) ?? []
        worlds = names.filter { !$0.hasPrefix(".") }.sorted()
        resourcesReady = profile.resourcesReady
    }

    var canPlay: Bool { account.hasAccount && resourcesReady }

    var noAI: Bool { NoAISettings.isOn(profile) }

    func setNoAI(_ on: Bool) {
        NoAISettings.set(profile, on: on)
        objectWillChange.send()
    }

    /// The name nearby devices see, defaulting to the account's.
    var nearbyName: String {
        if !settings.prefs.nearbyName.isEmpty { return settings.prefs.nearbyName }
        return account.displayName ?? "Player"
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
        let destination = profile.resources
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
                    try? FileManager.default.removeItem(at: destination)
                    try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: source, to: destination)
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

    /// Play with a local name or a fresh Microsoft session. `server` starts straight into a
    /// multiplayer world by address.
    func play(world: String?, server: String? = nil) {
        status = nil
        settings.save()
        controls.save()
        Task {
            do {
                var args = [
                    "--game-dir", profile.gameDir.path,
                    "--home", profile.home.path,
                    "--resources", profile.resources.path,
                    "--render-distance", String(Int(settings.renderDistance)),
                    "--fullscreen",
                ]
                if let server {
                    args += ["--server", server, "--name", account.displayName ?? "Player"]
                } else {
                    args += try await account.launchArguments()
                    if let world, !world.isEmpty {
                        args += ["--quickPlaySingleplayer", world]
                        settings.lastWorld = world
                        settings.save()
                    }
                }
                let json = String(data: try JSONSerialization.data(withJSONObject: args), encoding: .utf8)!
                if json.withCString({ hz_play($0) }) {
                    discord.beginSession(world: world, server: server)
                } else {
                    status = String(localized: "The arguments could not be passed to the game.")
                }
            } catch {
                status = error.localizedDescription
            }
        }
    }

    // MARK: Optimisation

    /// One tap: detect, plan, snapshot and apply. Returns the plan for the explanation sheet.
    @discardableResult
    func autoOptimize() -> OptimizationPlan {
        let facts = DeviceProbe.current()
        let graphics = GraphicsFile.values(at: profile.graphicsFile)
        let shader = graphics["shaderPack"].flatMap { $0.isEmpty ? nil : $0 } ?? ""
        let plan = OptimizationPlanner.plan(OptimizationInput(
            facts: facts, prefs: settings.prefs.graphicsPrefs, graphics: graphics, shaderPack: shader))

        let snapshot = OptimizationSnapshot(
            date: Date(),
            graphicsText: GraphicsFile.text(at: profile.graphicsFile),
            optionsText: OptionsFile.text(at: profile.optionsFile),
            prefs: settings.prefs)
        if let data = try? JSONEncoder().encode(snapshot) {
            try? FileManager.default.createDirectory(at: profile.optimizationSnapshot.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: profile.optimizationSnapshot, options: .atomic)
        }

        var prefs = settings.prefs
        prefs.apply(graphics: plan.applying(to: settings.prefs.graphicsPrefs))
        prefs.targetFps = plan.targetFps
        prefs.optimized = true
        prefs.optimizationSummary = plan.summary
        prefs.optimizationDate = Date()
        settings.prefs = prefs
        settings.applyGraphics(force: true)
        settings.save()
        optimizationPlan = plan
        optimizationMessage = plan.summary
        return plan
    }

    var canRestoreOptimization: Bool {
        FileManager.default.fileExists(atPath: profile.optimizationSnapshot.path)
    }

    /// Puts back the exact graphics and options files Auto Optimize replaced.
    @discardableResult
    func restoreOptimization() -> Bool {
        guard let data = try? Data(contentsOf: profile.optimizationSnapshot),
              let snapshot = try? JSONDecoder().decode(OptimizationSnapshot.self, from: data) else {
            return false
        }
        GraphicsFile.write(snapshot.graphicsText, at: profile.graphicsFile)
        GraphicsFile.write(snapshot.optionsText, at: profile.optionsFile)
        var prefs = snapshot.prefs
        prefs.appliedGraphics = ""
        prefs.optimized = false
        prefs.optimizationSummary = ""
        prefs.optimizationDate = nil
        settings.prefs = prefs
        settings.save()
        optimizationPlan = nil
        optimizationMessage = String(localized: "Previous configuration restored.")
        return true
    }

    // MARK: Assistant

    /// Analyses the running game. Sampling happens only when this is called (the sheet is open);
    /// nothing polls in the background. With the game closed, device facts are still checked.
    @discardableResult
    func analyzePerformance() async -> PerformanceReport {
        analyzing = true
        defer { analyzing = false }
        let facts = DeviceProbe.current()
        let graphics = GraphicsFile.values(at: profile.graphicsFile)
        let context = AnalysisContext(
            facts: facts,
            targetFps: settings.effectiveTargetFps,
            renderDistance: Int(settings.renderDistance),
            resolutionScale: settings.effectiveResolutionScale,
            dynamicResolution: settings.effectiveDynamicResolution,
            frameGeneration: settings.frameGeneration,
            shaderPack: graphics["shaderPack"].flatMap { $0.isEmpty ? nil : $0 } ?? "",
            shadowCache: graphics["shadowCache"] == "true",
            lodDistance: Int(graphics["lodDistance"] ?? "") ?? 0,
            textureBudgetMiB: Int(graphics["textureBudgetMiB"] ?? "") ?? 0,
            shaderRenderDistance: Int(graphics["shaderRenderDistance"] ?? "") ?? 0)

        var stats: [String: Any] = [:]
        var state: [String: Any]?
        var memory: [String: Any]?
        if AppBridge.shared.isGameRunning {
            stats = (try? await GameControl.shared.stats()) ?? [:]
            state = try? await GameControl.shared.state()
            memory = try? await GameControl.shared.memory()
        }
        let sample = PerformanceSample.from(stats: stats, state: state, memory: memory, context: context)
        let report = PerformanceAnalyzer.analyze(sample)
        performanceReport = report
        return report
    }

    /// Applies accepted changes. Live ones go to the running game now; the rest are written for
    /// the next launch, which the sheet says.
    @discardableResult
    func apply(changes: [SettingChange]) async -> [String] {
        var prefs = settings.prefs
        for change in changes {
            switch change.key {
            case "renderDistance": if let n = Int(change.to) { prefs.renderDistance = Double(n) }
            case "resolutionScale": if let n = Int(change.to) { prefs.resolutionScale = n }
            case "dynamicResolution": prefs.dynamicResolution = change.to == "true"
            case "targetFps", "maxFps": if let n = Int(change.to) { prefs.targetFps = n }
            case "frameGeneration": prefs.frameGeneration = change.to != "off"
            case "lodDistance": if let n = Int(change.to) { prefs.lodDistance = n }
            case "textureBudgetMiB": if let n = Int(change.to) { prefs.textureBudgetMiB = n }
            case "batteryMode": prefs.batteryMode = change.to == "true"
            case "gpuCulling": prefs.gpuCulling = change.to
            case "shadowCache": prefs.shadowCache = change.to == "true"
            case "shaderRenderDistance": if let n = Int(change.to) { prefs.shaderRenderDistance = n }
            default: break
            }
        }
        settings.prefs = prefs
        settings.applyGraphics(force: true)
        settings.save()

        var errors: [String] = []
        guard AppBridge.shared.isGameRunning else { return errors }
        for change in changes where change.appliesLive {
            do {
                switch change.key {
                case "renderDistance": try await GameControl.shared.send("render-distance \(change.to)")
                case "lodDistance": try await GameControl.shared.send("lod-distance \(change.to)")
                case "gpuCulling": try await GameControl.shared.send("gpu-culling \(change.to)")
                default: break
                }
            } catch {
                errors.append("\(change.label): \(error.localizedDescription)")
            }
        }
        return errors
    }
}

/// IZON's launcher state and the shared account.
@MainActor
final class LauncherHub: ObservableObject {
    let account: AccountStore
    let discord: DiscordStore
    let izon: LauncherModel

    init() {
        let account = AccountStore()
        let discord = DiscordStore()
        self.account = account
        self.discord = discord
        izon = LauncherModel(profile: .of(.izon), account: account, discord: discord)
        discord.restore()
    }

    var active: LauncherModel { izon }
}
