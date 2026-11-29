import Foundation

/// Run with GraphicsPrefs.swift: what the launcher writes into horizon-graphics.txt, and how it
/// keeps the lines the game wrote itself.
@main
struct GraphicsPrefsTests {
    static func main() {
        var failures = 0
        func check(_ condition: Bool, _ what: String) {
            if !condition {
                print("FAIL: \(what)")
                failures += 1
            }
        }
        func value(_ lines: [(String, String)], _ key: String) -> String? {
            lines.first { $0.0 == key }?.1
        }

        // MARK: Performance mode asks for the preset, not just its switches

        let on = GraphicsPrefs.lines(performanceMode: true, frameGeneration: false, fps: 120)
        check(value(on, "presetRequest") == "performance",
              "performance mode asks for the Performance preset")
        check(value(on, "resolutionScale") == "75", "performance mode renders at 75 %")
        check(value(on, "dynamicResolution") == "true", "performance mode scales with the frame rate")
        check(value(on, "targetFps") == "120", "the screen's rate is the target")
        check(value(on, "frameGeneration") == "off", "frame generation off")

        let off = GraphicsPrefs.lines(performanceMode: false, frameGeneration: true, fps: 60)
        check(value(off, "presetRequest") == nil, "no preset is asked for when the mode is off")
        check(value(off, "resolutionScale") == "100", "full resolution when the mode is off")
        check(value(off, "dynamicResolution") == "false", "no scaling when the mode is off")
        check(value(off, "frameGeneration") == "fsr3.1", "frame generation on")

        // The game clamps these itself (graphics.rs); the launcher does not write what it rejects.
        check(value(GraphicsPrefs.lines(performanceMode: true, frameGeneration: false, fps: 1000),
                    "targetFps") == "240", "a rate over 240 is capped")
        check(value(GraphicsPrefs.lines(performanceMode: true, frameGeneration: false, fps: 10),
                    "targetFps") == "30", "a rate under 30 is raised")

        // MARK: The file keeps the game's own lines

        let written = """
        preset:quality
        lodDistance:64
        resolutionScale:100
        overlay:fps
        """
        let edited = GraphicsPrefs.edited(written, set: on, remove: ["presetRequest"])
        let lines = edited.split(whereSeparator: \.isNewline).map(String.init)
        check(lines.contains("preset:quality"), "a line the launcher does not set is kept")
        check(lines.contains("lodDistance:64"), "the far terrain's distance is kept")
        check(lines.contains("overlay:fps"), "the overlay is kept")
        check(lines.filter { $0.hasPrefix("resolutionScale:") } == ["resolutionScale:75"],
              "a key set twice is written once, with the launcher's value")
        check(edited.hasSuffix("\n"), "the file ends with a newline")
        check(!edited.contains("presetRequest"), "removed keys are gone")

        // Removing a key that is not there leaves the file as it was.
        check(GraphicsPrefs.edited("preset:custom\n", set: [], remove: ["presetRequest"])
                == "preset:custom\n", "removing a missing key changes nothing")

        // An empty or missing file becomes just the launcher's lines.
        let fresh = GraphicsPrefs.edited("", set: off)
        check(fresh.split(whereSeparator: \.isNewline).count == off.count, "an empty file holds only the switches")
        check(GraphicsPrefs.edited("\n\n", set: []).isEmpty == false, "blank lines do not break the write")

        if failures == 0 {
            print("GraphicsPrefsTests: all checks passed")
        } else {
            print("GraphicsPrefsTests: \(failures) failed")
            exit(1)
        }
    }
}
