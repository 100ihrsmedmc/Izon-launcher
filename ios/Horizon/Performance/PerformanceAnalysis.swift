import Foundation

/// The measurements the game reports, normalized. `measured` is false when the game is not
/// running or the control channel did not answer: the assistant then explains device facts only.
struct PerformanceSample: Equatable {
    var measured: Bool
    var frames: Int
    var avgFps: Double
    var low1Fps: Double
    var p50: Double
    var p95: Double
    var p99: Double
    var maxMs: Double
    var cpuP50: Double?
    var cpuP95: Double?
    var gpuP50: Double?
    var gpuP95: Double?
    var phases: [String: Double]
    var slowPhases: [String: Double]
    var allocKiBPerFrame: Double?
    var renderDistance: Int
    var pendingChunks: Int
    var mobs: Int
    var refreshHz: Int
    var residentMB: Double?
    var availableMB: Double?
    var targetFps: Int
    var thermal: ThermalLevel
    var lowPowerMode: Bool
    var shaderPack: String
    var frameGeneration: Bool
    var dynamicResolution: Bool
    var resolutionScale: Int
    var shadowCache: Bool
    var lodDistance: Int
    var textureBudgetMiB: Int
    var shaderRenderDistance: Int

    static func from(stats: [String: Any], state: [String: Any]?, memory: [String: Any]?,
                     context: AnalysisContext) -> PerformanceSample {
        let frames = int(stats["frames"]) ?? 0
        let cpu = stats["cpu"] as? [String: Any]
        let gpu = stats["gpu"] as? [String: Any]
        let phases = doubles(stats["phases_avg_ms"])
        let slowPhases = doubles(stats["slow_phases_avg_ms"])
        let alloc = stats["alloc"] as? [String: Any]
        let window = alloc?["window_thread"] as? [String: Any]
        let allocFrame = window?["kib_per_frame"] as? [String: Any]
        let display = state?["display"] as? [String: Any]
        let process = memory?["process"] as? [String: Any]
        let measured = frames > 0
        return PerformanceSample(
            measured: measured,
            frames: frames,
            avgFps: double(stats["avg_fps"]) ?? 0,
            low1Fps: double(stats["low_1pct_fps"]) ?? 0,
            p50: double(stats["p50_ms"]) ?? 0,
            p95: double(stats["p95_ms"]) ?? 0,
            p99: double(stats["p99_ms"]) ?? 0,
            maxMs: double(stats["max_ms"]) ?? 0,
            cpuP50: double(cpu?["p50_ms"]),
            cpuP95: double(cpu?["p95_ms"]),
            gpuP50: double(gpu?["p50_ms"]),
            gpuP95: double(gpu?["p95_ms"]),
            phases: phases,
            slowPhases: slowPhases,
            allocKiBPerFrame: double(allocFrame?["p50"]),
            renderDistance: int(state?["render_distance"]) ?? context.renderDistance,
            pendingChunks: int(state?["pending_chunks"]) ?? 0,
            mobs: int(state?["mobs"]) ?? 0,
            refreshHz: int(display?["refresh_hz"]) ?? context.facts.maxRefreshRate,
            residentMB: double(process?["resident_mb"]),
            availableMB: context.facts.availableMemoryBytes > 0
                ? Double(context.facts.availableMemoryBytes) / 1_048_576 : nil,
            targetFps: context.targetFps,
            thermal: context.facts.thermal,
            lowPowerMode: context.facts.lowPowerMode,
            shaderPack: context.shaderPack,
            frameGeneration: context.frameGeneration,
            dynamicResolution: context.dynamicResolution,
            resolutionScale: context.resolutionScale,
            shadowCache: context.shadowCache,
            lodDistance: context.lodDistance,
            textureBudgetMiB: context.textureBudgetMiB,
            shaderRenderDistance: context.shaderRenderDistance)
    }

    private static func int(_ value: Any?) -> Int? {
        if let n = value as? Int { return n }
        if let n = value as? Double { return Int(n) }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func double(_ value: Any?) -> Double? {
        if let n = value as? Double { return n }
        if let n = value as? Int { return Double(n) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func doubles(_ value: Any?) -> [String: Double] {
        guard let map = value as? [String: Any] else { return [:] }
        return map.compactMapValues { double($0) }
    }
}

struct AnalysisContext: Equatable {
    var facts: DeviceFacts
    var targetFps: Int
    var renderDistance: Int
    var resolutionScale: Int
    var dynamicResolution: Bool
    var frameGeneration: Bool
    var shaderPack: String
    var shadowCache: Bool
    var lodDistance: Int
    var textureBudgetMiB: Int
    var shaderRenderDistance: Int
}

enum Bottleneck: String, Equatable {
    case gpu
    case cpu
    case memory
    case display
    case thermal
    case streaming
    case shader
    case balanced
    case unknown

    var label: String {
        switch self {
        case .gpu: return "GPU-bound"
        case .cpu: return "CPU-bound"
        case .memory: return "Memory pressure"
        case .display: return "Display cap"
        case .thermal: return "Thermal throttling"
        case .streaming: return "World streaming"
        case .shader: return "Shader cost"
        case .balanced: return "Balanced"
        case .unknown: return "Not enough data"
        }
    }
}

enum FindingSeverity: String, Equatable {
    case info
    case warning
    case critical
}

struct PerformanceFinding: Identifiable, Equatable {
    var severity: FindingSeverity
    var title: String
    var detail: String
    var id: String { "\(severity.rawValue):\(title)" }
}

struct SettingChange: Identifiable, Equatable {
    var key: String
    var label: String
    var from: String
    var to: String
    /// True when the running game can take it now through the in-process control channel.
    var appliesLive: Bool
    var id: String { key }
}

struct PerformanceRecommendation: Identifiable, Equatable {
    var title: String
    var detail: String
    var changes: [SettingChange]
    var id: String { title }
}

struct PerformanceReport: Equatable {
    var bottleneck: Bottleneck
    var headline: String
    var findings: [PerformanceFinding]
    var recommendations: [PerformanceRecommendation]
    var measured: Bool

    /// Every recommendation's changes, one per key (the last recommendation wins).
    var mergedChanges: [SettingChange] {
        var order: [String] = []
        var byKey: [String: SettingChange] = [:]
        for recommendation in recommendations {
            for change in recommendation.changes {
                if byKey[change.key] == nil { order.append(change.key) }
                byKey[change.key] = change
            }
        }
        return order.compactMap { byKey[$0] }
    }
}

enum PerformanceAnalyzer {
    static func analyze(_ sample: PerformanceSample) -> PerformanceReport {
        var findings: [PerformanceFinding] = []
        var recommendations: [PerformanceRecommendation] = []
        let targetMs = 1000.0 / Double(max(30, sample.targetFps))
        let overBudget = sample.measured && sample.p95 > targetMs * 0.95

        func change(_ key: String, _ label: String, _ from: String, _ to: String,
                    live: Bool = false) -> SettingChange {
            SettingChange(key: key, label: label, from: from, to: to, appliesLive: live)
        }

        // Device facts that always matter, measured or not.
        if sample.thermal == .critical {
            findings.append(PerformanceFinding(
                severity: .critical, title: "The device is thermally limited",
                detail: "iOS reports the critical thermal state. It lowers clocks and can hold the display at 60 Hz; no setting can restore the lost performance until it cools."))
        } else if sample.thermal == .serious {
            findings.append(PerformanceFinding(
                severity: .warning, title: "The device is warm",
                detail: "iOS reports the serious thermal state: clocks and the display may drop. A lower render distance or frame target keeps frames steadier."))
        }
        if sample.lowPowerMode {
            findings.append(PerformanceFinding(
                severity: .warning, title: "Low Power Mode is on",
                detail: "iOS caps ProMotion displays at 60 Hz in Low Power Mode, so 120 FPS cannot be delivered until it is turned off."))
        }
        if let resident = sample.residentMB, let available = sample.availableMB, resident > 0 {
            let total = resident + available
            let share = total > 0 ? resident / total : 0
            if available < 400 || share > 0.85 {
                findings.append(PerformanceFinding(
                    severity: .critical, title: "Memory is nearly full",
                    detail: String(format: "The game holds %.0f MB with %.0f MB left before iOS ends it. Worlds, textures and far terrain compete for the same limit.", resident, available)))
            } else if share > 0.7 {
                findings.append(PerformanceFinding(
                    severity: .warning, title: "Memory headroom is shrinking",
                    detail: String(format: "%.0f MB resident, %.0f MB left. A large render distance or texture budget can push iOS to terminate the app.", resident, available)))
            }
        }

        guard sample.measured else {
            return PerformanceReport(
                bottleneck: .unknown,
                headline: "No live measurements yet",
                findings: findings + [PerformanceFinding(
                    severity: .info, title: "The game is not running",
                    detail: "Open a world, then run the analysis again to see frame times, the CPU/GPU split and stutter. The device facts above are still checked offline.")],
                recommendations: [], measured: false)
        }

        // Frame time shape.
        let jitter = sample.p50 > 0 ? sample.p99 / sample.p50 : 0
        let spike = sample.p95 > 0 ? sample.maxMs / sample.p95 : 0
        let stutter = jitter > 1.7 || spike > 2.2
        findings.append(PerformanceFinding(
            severity: .info, title: "Frame times",
            detail: String(format: "p50 %.1f ms · p95 %.1f ms · p99 %.1f ms · max %.1f ms over %d frames. Budget at %d FPS is %.1f ms.",
                           sample.p50, sample.p95, sample.p99, sample.maxMs, sample.frames,
                           sample.targetFps, targetMs)))
        if stutter {
            findings.append(PerformanceFinding(
                severity: .warning, title: "Frame pacing is uneven",
                detail: String(format: "p99 is %.1fx p50 and max is %.1fx p95. That is stutter, not a low average: the low 1%% average is %.1f FPS.",
                               jitter, spike, sample.low1Fps)))
        }

        let cpu = sample.cpuP95 ?? 0
        let gpu = sample.gpuP95 ?? 0
        let gpuBound = gpu > 0 && (cpu <= 0 || gpu > cpu * 1.15)
        let cpuBound = cpu > 0 && (gpu <= 0 || cpu > gpu * 1.15)
        if cpu > 0 || gpu > 0 {
            findings.append(PerformanceFinding(
                severity: .info, title: "CPU and GPU",
                detail: String(format: "p95 CPU %.1f ms · p95 GPU %.1f ms. The larger one is the limit.",
                               cpu, gpu)))
        }
        if let phase = sample.slowPhases.max(by: { $0.value < $1.value }), phase.value > 0 {
            findings.append(PerformanceFinding(
                severity: .info, title: "Where slow frames go",
                detail: String(format: "%@ takes %.1f ms on average in the slowest frames.",
                               phase.key, phase.value)))
        }
        if !sample.shaderPack.isEmpty {
            findings.append(PerformanceFinding(
                severity: gpuBound ? .warning : .info, title: "Shader pack: \(sample.shaderPack)",
                detail: gpuBound
                    ? "A shader pack is active and the GPU is the limit. Its render distance and the world resolution are the two levers that matter."
                    : "A shader pack is active but the GPU is not the current limit."))
        }
        if sample.pendingChunks > 40 {
            findings.append(PerformanceFinding(
                severity: .warning, title: "Chunks are still arriving",
                detail: "\(sample.pendingChunks) chunks are pending. Stutter while the world fills is streaming, not a bad graphics setting; let it settle before judging."))
        }
        if sample.frameGeneration && sample.p50 > targetMs {
            findings.append(PerformanceFinding(
                severity: .warning, title: "Frame generation is not helping",
                detail: String(format: "Real frames take %.1f ms against a %.1f ms budget. Interpolation adds latency on top of a frame rate it cannot raise.", sample.p50, targetMs)))
        }
        if sample.dynamicResolution && sample.resolutionScale < 55 {
            findings.append(PerformanceFinding(
                severity: .warning, title: "Dynamic resolution is near its floor",
                detail: "The scale is \(sample.resolutionScale)%, so the picture is soft and the GPU is still behind. Lower distance or the target instead of shrinking further."))
        }
        if sample.refreshHz > 0 && sample.refreshHz < sample.targetFps {
            findings.append(PerformanceFinding(
                severity: .warning, title: "The display is capped",
                detail: "The game reports \(sample.refreshHz) Hz while the target is \(sample.targetFps) FPS. iOS or the device is limiting the refresh rate."))
        }

        // The primary cause, in the order that decides what a setting can change.
        let bottleneck: Bottleneck
        if sample.thermal == .critical {
            bottleneck = .thermal
        } else if let resident = sample.residentMB, let available = sample.availableMB,
                  available < 400 || (resident > 0 && resident / (resident + available) > 0.85) {
            bottleneck = .memory
        } else if sample.refreshHz > 0 && sample.refreshHz + 5 < sample.targetFps {
            bottleneck = .display
        } else if !sample.shaderPack.isEmpty && gpuBound {
            bottleneck = .shader
        } else if gpuBound {
            bottleneck = .gpu
        } else if cpuBound {
            bottleneck = .cpu
        } else if sample.pendingChunks > 40 && overBudget {
            bottleneck = .streaming
        } else if overBudget {
            bottleneck = gpu >= cpu ? .gpu : .cpu
        } else {
            bottleneck = .balanced
        }

        switch bottleneck {
        case .gpu:
            let scale = max(60, sample.resolutionScale - 10)
            recommendations.append(PerformanceRecommendation(
                title: "Give the GPU fewer pixels",
                detail: "The GPU is the limit. A lower world resolution and a smaller far-terrain range are the cheapest wins and keep the world's detail.",
                changes: [
                    change("resolutionScale", "Resolution scale", String(sample.resolutionScale), String(scale)),
                    change("dynamicResolution", "Dynamic resolution", sample.dynamicResolution ? "true" : "false", "true"),
                    change("lodDistance", "Far terrain", String(sample.lodDistance), String(max(0, sample.lodDistance - 8)), live: true),
                    change("frameGeneration", "Frame generation", sample.frameGeneration ? "fsr3.1" : "off", "off"),
                ]))
        case .cpu:
            let distance = max(2, sample.renderDistance - 2)
            recommendations.append(PerformanceRecommendation(
                title: "Give the CPU less world to tick",
                detail: "The CPU is the limit. Fewer loaded chunks and far tiles cut simulation, meshing and draw submission; GPU culling only helps where it is offered.",
                changes: [
                    change("renderDistance", "Render distance", String(sample.renderDistance), String(distance), live: true),
                    change("lodDistance", "Far terrain", String(sample.lodDistance), String(max(0, sample.lodDistance - 8)), live: true),
                    change("gpuCulling", "GPU culling", "off", "auto", live: true),
                ]))
        case .shader:
            recommendations.append(PerformanceRecommendation(
                title: "Reduce the shader pack's load",
                detail: "The shader pack is active and the GPU is the limit. Shader render distance and world resolution are its two strongest cost controls.",
                changes: [
                    change("shaderRenderDistance", "Shader render distance", String(sample.shaderRenderDistance), String(max(2, sample.shaderRenderDistance - 2))),
                    change("resolutionScale", "Resolution scale", String(sample.resolutionScale), String(max(60, sample.resolutionScale - 10))),
                    change("dynamicResolution", "Dynamic resolution", sample.dynamicResolution ? "true" : "false", "true"),
                ]))
        case .memory:
            recommendations.append(PerformanceRecommendation(
                title: "Make room in memory",
                detail: "The game is close to the iOS memory limit. Shorter distance, a smaller texture budget and no far terrain are the safe reductions.",
                changes: [
                    change("renderDistance", "Render distance", String(sample.renderDistance), String(max(2, sample.renderDistance - 2)), live: true),
                    change("textureBudgetMiB", "Texture budget", String(sample.textureBudgetMiB), "512"),
                    change("lodDistance", "Far terrain", String(sample.lodDistance), "0", live: true),
                    change("dynamicResolution", "Dynamic resolution", sample.dynamicResolution ? "true" : "false", "true"),
                ]))
        case .thermal:
            recommendations.append(PerformanceRecommendation(
                title: "Ease off while the device cools",
                detail: "Heat, not settings, is the limit. A 60 FPS target, shorter distance and battery mode lower the power draw until the device recovers.",
                changes: [
                    change("targetFps", "Target FPS", String(sample.targetFps), "60"),
                    change("maxFps", "Max framerate", "", "60"),
                    change("renderDistance", "Render distance", String(sample.renderDistance), "6", live: true),
                    change("batteryMode", "Battery mode", "false", "true"),
                    change("frameGeneration", "Frame generation", sample.frameGeneration ? "fsr3.1" : "off", "off"),
                ]))
        case .display:
            recommendations.append(PerformanceRecommendation(
                title: "Match the display",
                detail: "The display cannot present the configured rate right now. Match it so the limiter and the display agree.",
                changes: [
                    change("targetFps", "Target FPS", String(sample.targetFps), String(max(30, sample.refreshHz))),
                    change("maxFps", "Max framerate", "", String(max(30, sample.refreshHz))),
                ]))
        case .streaming:
            findings.append(PerformanceFinding(
                severity: .info, title: "Wait for the world to settle",
                detail: "The pending-chunk backlog explains the spikes. No graphics setting fixes first-load streaming."))
        case .balanced:
            recommendations.append(PerformanceRecommendation(
                title: "Hold the current profile",
                detail: "Frames are inside the budget and no CPU, GPU, memory, shader or thermal limit stands out. No change is recommended.",
                changes: []))
        case .unknown:
            break
        }

        if stutter {
            recommendations.append(PerformanceRecommendation(
                title: "Steady the frame pacing",
                detail: "The tail is much slower than the median. Removing interpolation, keeping dynamic resolution on and dropping far terrain smooths the tail.",
                changes: [
                    change("frameGeneration", "Frame generation", sample.frameGeneration ? "fsr3.1" : "off", "off"),
                    change("dynamicResolution", "Dynamic resolution", sample.dynamicResolution ? "true" : "false", "true"),
                    change("shadowCache", "Shadow cache", sample.shadowCache ? "true" : "false", "false"),
                ]))
        }

        let headline: String
        switch bottleneck {
        case .balanced:
            headline = String(format: "Holding the target: p95 %.1f ms of %.1f ms.", sample.p95, targetMs)
        case .unknown:
            headline = "Measurements are incomplete."
        default:
            headline = String(format: "%@: p95 %.1f ms against a %.1f ms budget at %d FPS.",
                              bottleneck.label, sample.p95, targetMs, sample.targetFps)
        }
        return PerformanceReport(bottleneck: bottleneck, headline: headline,
                                 findings: findings, recommendations: recommendations,
                                 measured: true)
    }
}
