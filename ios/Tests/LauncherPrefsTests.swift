import Foundation

@main
struct LauncherPrefsTests {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
    }

    static func main() throws {
        // An older launcher.json has only the keys that existed then. Everything new keeps its default,
        // and the old values survive.
        let old = """
        {"renderDistance":12,"sensitivity":0.4,"controlScale":1.1,"controlOpacity":0.8,
         "lastWorld":"World","performanceMode":false,"frameGeneration":true,"thermalGuard":false,
         "appliedGraphics":"old"}
        """.data(using: .utf8)!
        let prefs = try JSONDecoder().decode(LauncherPrefs.self, from: old)
        check(prefs.renderDistance == 12, "old render distance kept")
        check(prefs.performanceMode == false, "old performance mode kept")
        check(prefs.frameRateChoice == nil, "the 120/60 question is still unanswered")
        check(prefs.lodDistance == 0 && prefs.textureBudgetMiB == 0, "new graphics keys default to the engine's")
        check(prefs.nearbyName.isEmpty && !prefs.advancedGraphics, "new launcher keys default off")

        // A graphics file is a list of key:value lines. Setting two keys keeps the others and replaces
        // duplicates rather than appending a second copy.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let graphics = dir.appendingPathComponent("horizon-graphics.txt")
        try "shaderPack:bsl\nrenderDistance:8\nrenderDistance:6\n".write(to: graphics, atomically: true, encoding: .utf8)
        GraphicsFile.set([("renderDistance", "12"), ("targetFps", "60")], at: graphics)
        let values = GraphicsFile.values(at: graphics)
        check(values["renderDistance"] == "12", "render distance replaced")
        check(values["targetFps"] == "60", "new key written")
        check(values["shaderPack"] == "bsl", "unrelated shader key kept")
        check(GraphicsFile.text(at: graphics).components(separatedBy: "renderDistance:").count == 2,
              "one renderDistance line")

        // options.txt keeps vanilla's other options and only maxFps changes.
        let options = dir.appendingPathComponent("options.txt")
        try "version:4000\nfov:0.5\nmaxFps:120\nguiScale:3\n".write(to: options, atomically: true, encoding: .utf8)
        OptionsFile.set("maxFps", value: "60", at: options)
        check(OptionsFile.int("maxFps", at: options) == 60, "maxFps replaced")
        check(OptionsFile.int("guiScale", at: options) == 3, "other options kept")
        check(OptionsFile.text(at: options).components(separatedBy: "maxFps:").count == 2, "one maxFps line")

        // Restore is the exact bytes Auto Optimize replaced.
        let snapshot = OptimizationSnapshot(date: Date(), graphicsText: "old graphics",
                                            optionsText: "old options", prefs: prefs)
        let data = try JSONEncoder().encode(snapshot)
        let back = try JSONDecoder().decode(OptimizationSnapshot.self, from: data)
        check(back.graphicsText == "old graphics" && back.optionsText == "old options",
              "snapshot keeps the files")
        check(back.prefs.renderDistance == 12, "snapshot keeps the settings")

        try? FileManager.default.removeItem(at: dir)
        print("Launcher prefs tests passed")
    }
}
