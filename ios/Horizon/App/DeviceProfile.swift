import Foundation
import Metal
import UIKit

/// Reads the device with public APIs only: `sysctl` identifiers and memory, `ProcessInfo` for
/// cores/thermal/Low Power Mode, Metal for the GPU family and working set, `UIScreen` for the
/// display, and the Rust bridge for the jetsam headroom. No private API, no identifiers for
/// advertising, nothing sent off the device.
enum DeviceProbe {
    static func current() -> DeviceFacts {
        let identifier = sysctlString("hw.machine") ?? "unknown"
        let known = modelTable[identifier]
        let memory = sysctlUInt64("hw.memsize") ?? ProcessInfo.processInfo.physicalMemory
        let cores = ProcessInfo.processInfo.processorCount
        let screen = UIScreen.main
        let bounds = screen.bounds
        let gpu = gpuFacts()
        return DeviceFacts(
            modelIdentifier: identifier,
            modelName: known?.name ?? friendlyFallback(identifier),
            chip: known?.chip ?? "Apple",
            cpuCores: cores,
            memoryBytes: memory,
            availableMemoryBytes: hz_available_memory(),
            gpuName: gpu.name,
            gpuFamily: gpu.family,
            gpuWorkingSetBytes: gpu.workingSet,
            displayWidth: Int(max(bounds.width, bounds.height)),
            displayHeight: Int(min(bounds.width, bounds.height)),
            displayScale: Double(screen.nativeScale),
            maxRefreshRate: screen.maximumFramesPerSecond,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermal: thermal(ProcessInfo.processInfo.thermalState),
            osVersion: UIDevice.current.systemVersion)
    }

    static func thermal(_ state: ProcessInfo.ThermalState) -> ThermalLevel {
        switch state {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    private struct GPU {
        var name: String
        var family: String
        var workingSet: UInt64
    }

    private static func gpuFacts() -> GPU {
        guard let device = MTLCreateSystemDefaultDevice() else {
            return GPU(name: "Apple GPU", family: "", workingSet: 0)
        }
        let family: String
        if device.supportsFamily(.apple9) {
            family = "apple9"
        } else if device.supportsFamily(.apple8) {
            family = "apple8"
        } else if device.supportsFamily(.apple7) {
            family = "apple7"
        } else if device.supportsFamily(.apple6) {
            family = "apple6"
        } else if device.supportsFamily(.apple5) {
            family = "apple5"
        } else if device.supportsFamily(.apple4) {
            family = "apple4"
        } else {
            family = ""
        }
        return GPU(name: device.name, family: family,
                   workingSet: UInt64(device.recommendedMaxWorkingSetSize))
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [CChar](repeating: 0, count: size + 1)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }

    private static func sysctlUInt64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }

    private static func friendlyFallback(_ identifier: String) -> String {
        if identifier.hasPrefix("iPhone") { return "iPhone" }
        if identifier.hasPrefix("iPad") { return "iPad" }
        if identifier.hasPrefix("iPod") { return "iPod touch" }
        return "Apple device"
    }

    private struct Known {
        var name: String
        var chip: String
    }

    /// Marketing names for the identifiers players actually have. An unknown identifier is shown
    /// as "iPhone"/"iPad" rather than guessed; the tier still comes from GPU family and memory.
    private static let modelTable: [String: Known] = [
        "iPhone18,1": Known(name: "iPhone 17 Pro", chip: "A19 Pro"),
        "iPhone18,2": Known(name: "iPhone 17 Pro Max", chip: "A19 Pro"),
        "iPhone18,3": Known(name: "iPhone 17", chip: "A19"),
        "iPhone18,4": Known(name: "iPhone Air", chip: "A19 Pro"),
        "iPhone17,1": Known(name: "iPhone 16 Pro", chip: "A18 Pro"),
        "iPhone17,2": Known(name: "iPhone 16 Pro Max", chip: "A18 Pro"),
        "iPhone17,3": Known(name: "iPhone 16", chip: "A18"),
        "iPhone17,4": Known(name: "iPhone 16 Plus", chip: "A18"),
        "iPhone17,5": Known(name: "iPhone 16e", chip: "A18"),
        "iPhone16,1": Known(name: "iPhone 15 Pro", chip: "A17 Pro"),
        "iPhone16,2": Known(name: "iPhone 15 Pro Max", chip: "A17 Pro"),
        "iPhone16,3": Known(name: "iPhone 15", chip: "A16 Bionic"),
        "iPhone16,4": Known(name: "iPhone 15 Plus", chip: "A16 Bionic"),
        "iPhone15,2": Known(name: "iPhone 14 Pro", chip: "A16 Bionic"),
        "iPhone15,3": Known(name: "iPhone 14 Pro Max", chip: "A16 Bionic"),
        "iPhone15,4": Known(name: "iPhone 14", chip: "A15 Bionic"),
        "iPhone15,5": Known(name: "iPhone 14 Plus", chip: "A15 Bionic"),
        "iPhone14,2": Known(name: "iPhone 13 Pro", chip: "A15 Bionic"),
        "iPhone14,3": Known(name: "iPhone 13 Pro Max", chip: "A15 Bionic"),
        "iPhone14,4": Known(name: "iPhone 13 mini", chip: "A15 Bionic"),
        "iPhone14,5": Known(name: "iPhone 13", chip: "A15 Bionic"),
        "iPhone14,6": Known(name: "iPhone SE (3rd generation)", chip: "A15 Bionic"),
        "iPhone13,1": Known(name: "iPhone 12 mini", chip: "A14 Bionic"),
        "iPhone13,2": Known(name: "iPhone 12", chip: "A14 Bionic"),
        "iPhone13,3": Known(name: "iPhone 12 Pro", chip: "A14 Bionic"),
        "iPhone13,4": Known(name: "iPhone 12 Pro Max", chip: "A14 Bionic"),
        "iPhone12,1": Known(name: "iPhone 11", chip: "A13 Bionic"),
        "iPhone12,3": Known(name: "iPhone 11 Pro", chip: "A13 Bionic"),
        "iPhone12,5": Known(name: "iPhone 11 Pro Max", chip: "A13 Bionic"),
        "iPhone12,8": Known(name: "iPhone SE (2nd generation)", chip: "A13 Bionic"),
        "iPhone11,2": Known(name: "iPhone XS", chip: "A12 Bionic"),
        "iPhone11,4": Known(name: "iPhone XS Max", chip: "A12 Bionic"),
        "iPhone11,6": Known(name: "iPhone XS Max", chip: "A12 Bionic"),
        "iPhone11,8": Known(name: "iPhone XR", chip: "A12 Bionic"),
        "iPhone10,3": Known(name: "iPhone X", chip: "A11 Bionic"),
        "iPhone10,6": Known(name: "iPhone X", chip: "A11 Bionic"),
        "iPad16,3": Known(name: "iPad Pro 11-inch (M4)", chip: "M4"),
        "iPad16,4": Known(name: "iPad Pro 11-inch (M4)", chip: "M4"),
        "iPad16,5": Known(name: "iPad Pro 13-inch (M4)", chip: "M4"),
        "iPad16,6": Known(name: "iPad Pro 13-inch (M4)", chip: "M4"),
        "iPad14,3": Known(name: "iPad Pro 11-inch (M2)", chip: "M2"),
        "iPad14,4": Known(name: "iPad Pro 11-inch (M2)", chip: "M2"),
        "iPad14,5": Known(name: "iPad Pro 12.9-inch (M2)", chip: "M2"),
        "iPad14,6": Known(name: "iPad Pro 12.9-inch (M2)", chip: "M2"),
        "iPad13,8": Known(name: "iPad Pro 12.9-inch (M1)", chip: "M1"),
        "iPad13,9": Known(name: "iPad Pro 12.9-inch (M1)", chip: "M1"),
        "iPad13,10": Known(name: "iPad Pro 12.9-inch (M1)", chip: "M1"),
        "iPad13,11": Known(name: "iPad Pro 12.9-inch (M1)", chip: "M1"),
        "iPad13,4": Known(name: "iPad Pro 11-inch (M1)", chip: "M1"),
        "iPad13,5": Known(name: "iPad Pro 11-inch (M1)", chip: "M1"),
        "iPad13,6": Known(name: "iPad Pro 11-inch (M1)", chip: "M1"),
        "iPad13,7": Known(name: "iPad Pro 11-inch (M1)", chip: "M1"),
        "iPad13,18": Known(name: "iPad (10th generation)", chip: "A14 Bionic"),
        "iPad13,19": Known(name: "iPad (10th generation)", chip: "A14 Bionic"),
        "iPad14,8": Known(name: "iPad Air 11-inch (M2)", chip: "M2"),
        "iPad14,9": Known(name: "iPad Air 11-inch (M2)", chip: "M2"),
        "iPad14,10": Known(name: "iPad Air 13-inch (M2)", chip: "M2"),
        "iPad14,11": Known(name: "iPad Air 13-inch (M2)", chip: "M2"),
        "iPad13,1": Known(name: "iPad Air (4th generation)", chip: "A14 Bionic"),
        "iPad13,2": Known(name: "iPad Air (4th generation)", chip: "A14 Bionic"),
        "iPad13,16": Known(name: "iPad Air (5th generation)", chip: "M1"),
        "iPad13,17": Known(name: "iPad Air (5th generation)", chip: "M1"),
        "iPad12,1": Known(name: "iPad (9th generation)", chip: "A13 Bionic"),
        "iPad12,2": Known(name: "iPad (9th generation)", chip: "A13 Bionic"),
        "iPad11,6": Known(name: "iPad (8th generation)", chip: "A12 Bionic"),
        "iPad11,7": Known(name: "iPad (8th generation)", chip: "A12 Bionic"),
    ]
}
