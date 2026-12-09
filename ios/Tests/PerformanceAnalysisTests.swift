import Foundation

/// Run with FrameRatePolicy.swift and PerformanceAnalysis.swift.
@main
struct PerformanceAnalysisTests {
    static func sample(measured: Bool = true, p50: Double = 10, p95: Double = 12,
                       p99: Double = 14, maxMs: Double = 18, low1: Double = 55,
                       cpu95: Double? = 8, gpu95: Double? = 11, target: Int = 60,
                       renderDistance: Int = 12, pending: Int = 0, mobs: Int = 40,
                       refresh: Int = 60, resident: Double? = 900, available: Double? = 3000,
                       thermal: ThermalLevel = .nominal, lowPower: Bool = false,
                       shader: String = "", frameGeneration: Bool = false,
                       dynamic: Bool = false, scale: Int = 100,
                       shadowCache: Bool = false, lodDistance: Int = 8,
                       textureBudgetMiB: Int = 512, shaderRenderDistance: Int = 12) -> PerformanceSample {
        PerformanceSample(
            measured: measured, frames: measured ? 600 : 0,
            avgFps: measured ? 1000 / max(1, p50) : 0, low1Fps: low1,
            p50: p50, p95: p95, p99: p99, maxMs: maxMs,
            cpuP50: cpu95.map { $0 * 0.8 }, cpuP95: cpu95,
            gpuP50: gpu95.map { $0 * 0.8 }, gpuP95: gpu95,
            phases: ["update": 2, "tick": 3, "prepare": 2, "render": 5],
            slowPhases: ["render": 9], allocKiBPerFrame: 120,
            renderDistance: renderDistance, pendingChunks: pending, mobs: mobs,
            refreshHz: refresh, residentMB: resident, availableMB: available,
            targetFps: target, thermal: thermal, lowPowerMode: lowPower,
            shaderPack: shader, frameGeneration: frameGeneration,
            dynamicResolution: dynamic, resolutionScale: scale, shadowCache: shadowCache,
            lodDistance: lodDistance, textureBudgetMiB: textureBudgetMiB,
            shaderRenderDistance: shaderRenderDistance)
    }

    static func main() {
        // GPU-bound.
        let gpu = PerformanceAnalyzer.analyze(sample(p50: 22, p95: 26, p99: 30, maxMs: 40, low1: 35,
                                                     cpu95: 8, gpu95: 25))
        precondition(gpu.bottleneck == .gpu)
        precondition(gpu.headline.contains("GPU"))
        precondition(gpu.mergedChanges.contains { $0.key == "resolutionScale" })
        precondition(gpu.mergedChanges.contains { $0.key == "frameGeneration" && $0.to == "off" })

        // CPU-bound.
        let cpu = PerformanceAnalyzer.analyze(sample(p50: 20, p95: 24, p99: 28, maxMs: 35, low1: 40,
                                                     cpu95: 23, gpu95: 9))
        precondition(cpu.bottleneck == .cpu)
        precondition(cpu.mergedChanges.contains { $0.key == "renderDistance" && $0.appliesLive })
        precondition(cpu.mergedChanges.contains { $0.key == "gpuCulling" })

        // Stutter without a clear CPU/GPU split.
        let stutter = PerformanceAnalyzer.analyze(sample(p50: 10, p95: 12, p99: 40, maxMs: 120, low1: 30,
                                                         cpu95: 10, gpu95: 10))
        precondition(stutter.findings.contains { $0.title.contains("pacing") })
        precondition(stutter.recommendations.contains { $0.title.contains("pacing") })
        precondition(stutter.mergedChanges.contains { $0.key == "shadowCache" && $0.to == "false" })

        // Memory pressure.
        let memory = PerformanceAnalyzer.analyze(sample(resident: 3500, available: 200))
        precondition(memory.bottleneck == .memory)
        precondition(memory.findings.contains { $0.severity == .critical })
        precondition(memory.mergedChanges.contains { $0.key == "textureBudgetMiB" })

        // Thermal.
        let thermal = PerformanceAnalyzer.analyze(sample(p50: 20, p95: 30, thermal: .critical))
        precondition(thermal.bottleneck == .thermal)
        precondition(thermal.mergedChanges.contains { $0.key == "targetFps" && $0.to == "60" })
        precondition(thermal.mergedChanges.contains { $0.key == "batteryMode" && $0.to == "true" })

        // Display cap: target 120, measured 60.
        let display = PerformanceAnalyzer.analyze(sample(p50: 16, p95: 17, target: 120, refresh: 60))
        precondition(display.bottleneck == .display)
        precondition(display.mergedChanges.contains { $0.key == "maxFps" && $0.to == "60" })

        // Shader cost.
        let shader = PerformanceAnalyzer.analyze(sample(p50: 22, p95: 26, cpu95: 8, gpu95: 25,
                                                        shader: "bliss"))
        precondition(shader.bottleneck == .shader)
        precondition(shader.mergedChanges.contains { $0.key == "shaderRenderDistance" })

        // Balanced: inside budget, no changes.
        let balanced = PerformanceAnalyzer.analyze(sample(p50: 8, p95: 9, p99: 10, maxMs: 12, low1: 115,
                                                          cpu95: 7, gpu95: 7))
        precondition(balanced.bottleneck == .balanced)
        precondition(balanced.mergedChanges.isEmpty)

        // Offline fallback.
        let offline = PerformanceAnalyzer.analyze(sample(measured: false, p50: 0, p95: 0, thermal: .serious,
                                                         lowPower: true))
        precondition(!offline.measured)
        precondition(offline.bottleneck == .unknown)
        precondition(offline.findings.contains { $0.title.contains("not running") })
        precondition(offline.findings.contains { $0.title.contains("warm") })
        precondition(offline.recommendations.isEmpty)

        // Parsing the game's own reply shape.
        let context = AnalysisContext(
            facts: DeviceFacts.unknown, targetFps: 120, renderDistance: 12, resolutionScale: 100,
            dynamicResolution: true, frameGeneration: false, shaderPack: "", shadowCache: false,
            lodDistance: 8, textureBudgetMiB: 512, shaderRenderDistance: 12)
        let stats: [String: Any] = [
            "frames": 300, "avg_fps": 118.5, "low_1pct_fps": 96.0,
            "p50_ms": 8.4, "p95_ms": 9.2, "p99_ms": 11.0, "max_ms": 20.0,
            "cpu": ["p50_ms": 4.0, "p95_ms": 5.5],
            "gpu": ["p50_ms": 7.0, "p95_ms": 8.1],
            "phases_avg_ms": ["tick": 1.2, "render": 3.4],
            "slow_phases_avg_ms": ["render": 6.0],
            "alloc": ["window_thread": ["kib_per_frame": ["p50": 64.0]]],
        ]
        let state: [String: Any] = [
            "render_distance": 10, "pending_chunks": 3, "mobs": 55,
            "display": ["refresh_hz": 120],
        ]
        let memoryReply: [String: Any] = ["process": ["resident_mb": 1200.0]]
        let parsed = PerformanceSample.from(stats: stats, state: state, memory: memoryReply,
                                            context: context)
        precondition(parsed.measured)
        precondition(parsed.frames == 300)
        precondition(parsed.gpuP95 == 8.1)
        precondition(parsed.cpuP95 == 5.5)
        precondition(parsed.renderDistance == 10)
        precondition(parsed.refreshHz == 120)
        precondition(parsed.residentMB == 1200)
        precondition(parsed.phases["render"] == 3.4)
        precondition(parsed.allocKiBPerFrame == 64)

        let empty = PerformanceSample.from(stats: [:], state: nil, memory: nil, context: context)
        precondition(!empty.measured)

        print("Performance analysis tests passed")
    }
}
