import Foundation

/// What the launcher can learn about the machine with public APIs. Kept free of UIKit so the
/// planner can be tested on any host.
struct DeviceFacts: Equatable {
    var modelIdentifier: String
    var modelName: String
    var chip: String
    var cpuCores: Int
    var memoryBytes: UInt64
    var availableMemoryBytes: UInt64
    var gpuName: String
    /// `apple7` … `apple10` (Metal family), or an empty string when unknown.
    var gpuFamily: String
    var gpuWorkingSetBytes: UInt64
    var displayWidth: Int
    var displayHeight: Int
    var displayScale: Double
    var maxRefreshRate: Int
    var lowPowerMode: Bool
    var thermal: ThermalLevel
    var osVersion: String

    var isPad: Bool { max(displayWidth, displayHeight) >= 1000 }
    var memoryGiB: Double { Double(memoryBytes) / 1_073_741_824 }
    var availableGiB: Double { Double(availableMemoryBytes) / 1_073_741_824 }

    static let unknown = DeviceFacts(
        modelIdentifier: "unknown", modelName: "Unknown device", chip: "Apple",
        cpuCores: ProcessInfo.processInfo.processorCount,
        memoryBytes: ProcessInfo.processInfo.physicalMemory, availableMemoryBytes: 0,
        gpuName: "", gpuFamily: "", gpuWorkingSetBytes: 0,
        displayWidth: 0, displayHeight: 0, displayScale: 1,
        maxRefreshRate: 60, lowPowerMode: false, thermal: .nominal,
        osVersion: ProcessInfo.processInfo.operatingSystemVersionString)
}

enum DeviceTier: String, Codable, CaseIterable {
    case base
    case mid
    case high
    case ultra

    var label: String {
        switch self {
        case .base: return "Base"
        case .mid: return "Balanced"
        case .high: return "High"
        case .ultra: return "Ultra"
        }
    }
}

/// The settings the launcher owns. `0` for `resolutionScale`, `lodDistance`, `textureBudgetMiB` and
/// `workers` means "the game's default", which is what the previous launcher wrote.
struct LauncherGraphicsPrefs: Equatable {
    var renderDistance: Int
    var performanceMode: Bool
    var frameGeneration: Bool
    var thermalGuard: Bool
    var resolutionScale: Int
    var dynamicResolution: Bool
    var lodDistance: Int
    var textureBudgetMiB: Int
    var workers: Int
    var pacing: String
    var gpuCulling: String
    var batteryMode: Bool
    var frameRateChoice: Int?

    static let defaults = LauncherGraphicsPrefs(
        renderDistance: 8, performanceMode: true, frameGeneration: false, thermalGuard: true,
        resolutionScale: 0, dynamicResolution: false, lodDistance: 0, textureBudgetMiB: 0,
        workers: 0, pacing: "efficient", gpuCulling: "off", batteryMode: false,
        frameRateChoice: nil)
}

struct OptimizationInput: Equatable {
    var facts: DeviceFacts
    var prefs: LauncherGraphicsPrefs
    /// `horizon-graphics.txt` as the game wrote it.
    var graphics: [String: String]
    var shaderPack: String
}

/// One setting the plan changes, with the reason a player can read.
struct PlanChange: Identifiable, Equatable {
    var key: String
    var label: String
    var from: String
    var to: String
    var reason: String
    /// False for settings the game reads only at start (the launcher writes the file).
    var appliesLive: Bool
    var id: String { key }
}

struct OptimizationPlan: Equatable {
    var tier: DeviceTier
    var renderDistance: Int
    var resolutionScale: Int
    var dynamicResolution: Bool
    var targetFps: Int
    var frameGeneration: Bool
    var lodDistance: Int
    var textureBudgetMiB: Int
    var workers: Int
    var pacing: String
    var gpuCulling: String
    var batteryMode: Bool
    var thermalGuard: Bool
    var changes: [PlanChange]
    var summary: String

    /// `horizon-graphics.txt` lines this plan writes.
    var graphicsValues: [(String, String)] {
        [
            ("resolutionScale", String(resolutionScale)),
            ("dynamicResolution", dynamicResolution ? "true" : "false"),
            ("targetFps", String(targetFps)),
            ("frameGeneration", frameGeneration ? "fsr3.1" : "off"),
            ("lodDistance", String(lodDistance)),
            ("textureBudgetMiB", String(textureBudgetMiB)),
            ("workers", String(workers)),
            ("pacing", pacing),
            ("gpuCulling", gpuCulling),
            ("batteryMode", batteryMode ? "true" : "false"),
        ]
    }

    func applying(to prefs: LauncherGraphicsPrefs) -> LauncherGraphicsPrefs {
        var next = prefs
        next.renderDistance = renderDistance
        next.performanceMode = dynamicResolution && resolutionScale < 100
        next.frameGeneration = frameGeneration
        next.thermalGuard = thermalGuard
        next.resolutionScale = resolutionScale
        next.dynamicResolution = dynamicResolution
        next.lodDistance = lodDistance
        next.textureBudgetMiB = textureBudgetMiB
        next.workers = workers
        next.pacing = pacing
        next.gpuCulling = gpuCulling
        next.batteryMode = batteryMode
        return next
    }
}

enum OptimizationPlanner {
    static func tier(for facts: DeviceFacts) -> DeviceTier {
        let family = gpuRank(facts.gpuFamily)
        let memory = facts.memoryGiB
        if family >= 9 && memory >= 7.5 { return .ultra }
        if family >= 8 && memory >= 5.5 { return .high }
        if family >= 7 && memory >= 4 { return .mid }
        if memory >= 6 && facts.cpuCores >= 6 { return .high }
        if memory >= 4 && facts.cpuCores >= 4 { return .mid }
        return .base
    }

    static func plan(_ input: OptimizationInput) -> OptimizationPlan {
        let facts = input.facts
        let tier = tier(for: facts)
        let decision = FrameRatePolicy.decide(
            maxRefresh: facts.maxRefreshRate,
            choice: FrameRatePolicy.normalizedChoice(input.prefs.frameRateChoice),
            lowPowerMode: facts.lowPowerMode,
            thermal: facts.thermal)

        var renderDistance: Int
        var scale: Int
        var lod: Int
        var texture: Int
        switch tier {
        case .ultra:
            renderDistance = facts.isPad ? 20 : 16
            scale = 100
            lod = 16
            texture = 1024
        case .high:
            renderDistance = facts.isPad ? 16 : 12
            scale = 100
            lod = 8
            texture = 768
        case .mid:
            renderDistance = facts.isPad ? 10 : 8
            scale = 90
            lod = 0
            texture = 512
        case .base:
            renderDistance = facts.isPad ? 8 : 6
            scale = 75
            lod = 0
            texture = 384
        }

        var target = decision.effective
        var battery = false
        let thermalGuard = true
        let dynamic = true
        let pacing = "efficient"

        // Memory headroom is the strongest device-specific constraint on iOS (jetsam).
        if facts.availableMemoryBytes > 0 && facts.availableGiB < 1.5 {
            renderDistance = max(2, renderDistance - 2)
            texture = min(texture, 256)
            lod = 0
        }
        if facts.memoryGiB > 0 && facts.memoryGiB <= 3.5 {
            renderDistance = min(renderDistance, 6)
            scale = min(scale, 75)
            texture = min(texture, 384)
        }
        switch facts.thermal {
        case .critical:
            renderDistance = min(renderDistance, 4)
            scale = min(scale, 70)
            target = min(target, FrameRatePolicy.sixty)
            battery = true
            lod = 0
        case .serious:
            renderDistance = max(2, renderDistance - 2)
            target = min(target, FrameRatePolicy.sixty)
            lod = min(lod, 8)
        default:
            break
        }
        if facts.lowPowerMode {
            target = min(target, FrameRatePolicy.sixty)
            battery = true
            scale = max(50, scale - 5)
            renderDistance = max(2, renderDistance - 1)
        }
        let frameGeneration = false
        let workers = 0
        let gpuCulling = "auto"
        renderDistance = clamp(renderDistance, 2, 128)
        scale = clamp(scale, 50, 200)
        lod = clamp(lod, 0, 64)
        texture = clamp(texture, 0, 4096)
        target = target == FrameRatePolicy.oneTwenty ? 120 : 60

        var changes: [PlanChange] = []
        let graphics = input.graphics
        func changed(_ key: String, _ label: String, _ from: String, _ to: String,
                     _ reason: String, live: Bool = false) {
            guard from != to else { return }
            changes.append(PlanChange(key: key, label: label, from: from, to: to,
                                      reason: reason, appliesLive: live))
        }
        changed("renderDistance", "Render distance",
                String(input.prefs.renderDistance), String(renderDistance),
                "\(tier.label) tier (\(facts.modelName), \(formattedGiB(facts.memoryGiB)) memory) keeps \(renderDistance) chunks resident.", live: true)
        changed("resolutionScale", "Resolution scale",
                graphics["resolutionScale"] ?? String(input.prefs.resolutionScale == 0 ? (input.prefs.performanceMode ? 75 : 100) : input.prefs.resolutionScale),
                String(scale),
                scale == 100 ? "The GPU can draw this device's native resolution."
                    : "\(scale)% keeps frame times stable on this GPU and memory size.")
        changed("dynamicResolution", "Dynamic resolution",
                graphics["dynamicResolution"] ?? (input.prefs.performanceMode ? "true" : "false"),
                "true",
                "The scale moves inside a small range to hold \(target) FPS instead of dropping frames.")
        changed("targetFps", "Target FPS", graphics["targetFps"] ?? "60", String(target),
                decision.limitation ?? "Matches the \(decision.maxRefresh) Hz display and the chosen frame rate.")
        changed("maxFps", "Max framerate", "", String(target),
                "Vanilla's limiter is set to the same rate so the frame grid stays stable.")
        changed("frameGeneration", "Frame generation",
                graphics["frameGeneration"] ?? (input.prefs.frameGeneration ? "fsr3.1" : "off"),
                "off",
                "Interpolated frames add latency; the plan earns frames with resolution and distance first.")
        changed("lodDistance", "Far terrain", graphics["lodDistance"] ?? "0", String(lod),
                lod == 0 ? "Far terrain is off for this GPU/memory tier." : "Far terrain up to \(lod) chunks, which this GPU holds at the target.")
        changed("textureBudgetMiB", "Texture budget",
                graphics["textureBudgetMiB"] ?? "0", String(texture),
                "\(texture) MiB for block textures leaves room for the world in \(formattedGiB(facts.memoryGiB)) of memory.")
        changed("gpuCulling", "GPU culling", graphics["gpuCulling"] ?? "off", gpuCulling,
                "Auto: the engine turns it on only while the CPU limits the frame and it helps.")
        changed("batteryMode", "Battery mode", graphics["batteryMode"] ?? "false",
                battery ? "true" : "false",
                battery ? "Low Power Mode or heat is limiting the device, so menus and windows draw less."
                    : "The device is not power-limited, so full frame rates stay available.")

        let summary = "\(facts.modelName) · \(tier.label) tier · \(renderDistance) chunks · \(scale)% resolution · \(target) FPS"
        return OptimizationPlan(
            tier: tier, renderDistance: renderDistance, resolutionScale: scale,
            dynamicResolution: dynamic, targetFps: target, frameGeneration: frameGeneration,
            lodDistance: lod, textureBudgetMiB: texture, workers: workers, pacing: pacing,
            gpuCulling: gpuCulling, batteryMode: battery, thermalGuard: thermalGuard,
            changes: changes, summary: summary)
    }

    /// A rough ordering of Metal GPU families (`apple7` … `apple10`), 0 when unknown.
    static func gpuRank(_ family: String) -> Int {
        guard family.hasPrefix("apple") else { return 0 }
        return Int(family.dropFirst("apple".count)) ?? 0
    }

    private static func clamp(_ value: Int, _ low: Int, _ high: Int) -> Int {
        min(high, max(low, value))
    }

    private static func formattedGiB(_ value: Double) -> String {
        String(format: "%.0f GB", value)
    }
}
