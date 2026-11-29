import Foundation

/// What the launcher writes into horizon-graphics.txt, apart from UIKit so the tests build it
/// too: the switches, and the one-shot preset request that has the game apply a preset's whole
/// table (`presetRequest`, graphics.rs and graphics_preset.rs).
enum GraphicsPrefs {
    /// The lines for these settings, in a stable order.
    ///
    /// The request is what makes the game apply the Performance preset's table on its next load:
    /// render distance 8, simulation distance 6, no clouds, minimal particles, no entity shadows,
    /// no biome blend, no mipmaps, entity distance 0.5, cutout leaves off, weather radius 3, LOD
    /// off, asynchronous entity and particle culling, GPU culling Auto, cave culling on, every
    /// block-entity cache on, unthrottled mesh uploads, sky/fog/weather/animated textures on,
    /// native resolution, no TAA. Without it the file names only the switches below.
    static func lines(performanceMode: Bool, frameGeneration: Bool, fps: Int) -> [(String, String)] {
        var lines = [
            ("resolutionScale", performanceMode ? "75" : "100"),
            ("dynamicResolution", performanceMode ? "true" : "false"),
            ("targetFps", String(min(max(fps, 30), 240))),
            ("frameGeneration", frameGeneration ? "fsr3.1" : "off"),
        ]
        if performanceMode { lines.append(("presetRequest", "performance")) }
        return lines
    }

    /// `text` with `values` set (each key replaced, or added) and `remove`'s keys dropped; every
    /// other line stays as the game wrote it.
    static func edited(_ text: String, set values: [(String, String)],
                       remove keys: [String] = []) -> String {
        var lines = text.split(whereSeparator: \.isNewline).map(String.init)
        for (key, value) in values {
            lines.removeAll { $0.hasPrefix("\(key):") }
            lines.append("\(key):\(value)")
        }
        lines.removeAll { line in keys.contains { line.hasPrefix("\($0):") } }
        return lines.joined(separator: "\n") + "\n"
    }
}
