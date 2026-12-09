import Foundation

/// Run with FrameRatePolicy.swift and OptimizationPlan.swift.
@main
struct OptimizationPlanTests {
    static func facts(model: String, chip: String, cores: Int, memoryGiB: Double,
                      family: String, width: Int = 852, height: Int = 393,
                      refresh: Int = 120, lowPower: Bool = false,
                      thermal: ThermalLevel = .nominal, availableGiB: Double = 4) -> DeviceFacts {
        DeviceFacts(
            modelIdentifier: model, modelName: model, chip: chip, cpuCores: cores,
            memoryBytes: UInt64(memoryGiB * 1_073_741_824),
            availableMemoryBytes: UInt64(availableGiB * 1_073_741_824),
            gpuName: "Apple GPU", gpuFamily: family, gpuWorkingSetBytes: 0,
            displayWidth: width, displayHeight: height, displayScale: 3,
            maxRefreshRate: refresh, lowPowerMode: lowPower, thermal: thermal,
            osVersion: "iOS 26.0")
    }

    static func main() {
        var prefs = LauncherGraphicsPrefs.defaults
        prefs.frameRateChoice = 120

        let phone = facts(model: "iPhone17,1", chip: "A18 Pro", cores: 6, memoryGiB: 8, family: "apple9")
        let phonePlan = OptimizationPlanner.plan(OptimizationInput(
            facts: phone, prefs: prefs, graphics: [:], shaderPack: ""))
        precondition(phonePlan.tier == .ultra)
        precondition(phonePlan.renderDistance == 16)
        precondition(phonePlan.resolutionScale == 100)
        precondition(phonePlan.targetFps == 120)
        precondition(phonePlan.frameGeneration == false)
        precondition(phonePlan.changes.contains { $0.key == "renderDistance" })
        precondition(phonePlan.changes.allSatisfy { !$0.reason.isEmpty })
        precondition(phonePlan.summary.contains("iPhone17,1"))

        let pad = facts(model: "iPad14,6", chip: "M2", cores: 8, memoryGiB: 16, family: "apple9",
                        width: 1366, height: 1024)
        let padPlan = OptimizationPlanner.plan(OptimizationInput(
            facts: pad, prefs: prefs, graphics: [:], shaderPack: ""))
        precondition(padPlan.tier == .ultra)
        precondition(padPlan.renderDistance > phonePlan.renderDistance)

        let old = facts(model: "iPhone11,8", chip: "A12", cores: 6, memoryGiB: 3, family: "apple5",
                        refresh: 60, availableGiB: 0.8)
        var oldPrefs = prefs
        oldPrefs.frameRateChoice = nil
        let oldPlan = OptimizationPlanner.plan(OptimizationInput(
            facts: old, prefs: oldPrefs, graphics: [:], shaderPack: ""))
        precondition(oldPlan.tier == .base)
        precondition(oldPlan.targetFps == 60)
        precondition(oldPlan.renderDistance <= 6)
        precondition(oldPlan.resolutionScale <= 75)
        precondition(oldPlan.textureBudgetMiB <= 384)

        let lowPower = facts(model: "iPhone17,1", chip: "A18 Pro", cores: 6, memoryGiB: 8,
                             family: "apple9", lowPower: true)
        let lowPowerPlan = OptimizationPlanner.plan(OptimizationInput(
            facts: lowPower, prefs: prefs, graphics: [:], shaderPack: ""))
        precondition(lowPowerPlan.targetFps == 60)
        precondition(lowPowerPlan.batteryMode)

        let hot = facts(model: "iPhone17,1", chip: "A18 Pro", cores: 6, memoryGiB: 8,
                        family: "apple9", thermal: .critical)
        let hotPlan = OptimizationPlanner.plan(OptimizationInput(
            facts: hot, prefs: prefs, graphics: [:], shaderPack: ""))
        precondition(hotPlan.targetFps == 60)
        precondition(hotPlan.renderDistance <= 4)
        precondition(hotPlan.resolutionScale <= 70)
        precondition(hotPlan.batteryMode)

        let tight = facts(model: "iPhone17,1", chip: "A18 Pro", cores: 6, memoryGiB: 8,
                          family: "apple9", availableGiB: 0.8)
        let tightPlan = OptimizationPlanner.plan(OptimizationInput(
            facts: tight, prefs: prefs, graphics: [:], shaderPack: ""))
        precondition(tightPlan.renderDistance < phonePlan.renderDistance)
        precondition(tightPlan.textureBudgetMiB <= 256)
        precondition(tightPlan.lodDistance == 0)

        // Applying a plan writes the same values the file gets.
        let applied = phonePlan.applying(to: prefs)
        precondition(applied.renderDistance == phonePlan.renderDistance)
        precondition(applied.resolutionScale == phonePlan.resolutionScale)
        precondition(applied.dynamicResolution == phonePlan.dynamicResolution)
        precondition(applied.gpuCulling == phonePlan.gpuCulling)
        precondition(phonePlan.graphicsValues.contains { $0.0 == "targetFps" && $0.1 == "120" })

        // A shader pack does not change the plan's visual choices silently; it is reported, not forced.
        let shaderPlan = OptimizationPlanner.plan(OptimizationInput(
            facts: phone, prefs: prefs, graphics: ["shaderPack": "bliss"], shaderPack: "bliss"))
        precondition(shaderPlan.targetFps == 120)

        precondition(OptimizationPlanner.gpuRank("apple9") == 9)
        precondition(OptimizationPlanner.gpuRank("unknown") == 0)

        print("Optimization plan tests passed")
    }
}
