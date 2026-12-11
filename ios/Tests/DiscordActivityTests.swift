import Foundation

@main
struct DiscordActivityTests {
    static func main() {
        let started = Date(timeIntervalSince1970: 1_000)
        var builder = DiscordActivityBuilder(
            world: "My World", server: "play.example.net", started: started)
        let full = builder.makeActivity()
        precondition(full?.details == "Playing My World")
        precondition(full?.state == "Java Edition 26.3")
        precondition(full?.start == started)
        precondition(full?.largeImage == "izon")
        precondition(
            DiscordActivityBuilder(mode: "Singleplayer").makeActivity()?.state
                == "Singleplayer · Java Edition 26.3")

        builder.mode = "creative"
        precondition(builder.makeActivity()?.state == "Creative · Java Edition 26.3")
        builder.mode = "  "
        precondition(builder.makeActivity()?.state == "Java Edition 26.3")
        builder.mode = nil

        builder.shareWorld = false
        builder.shareMode = false
        builder.shareElapsed = false
        builder.shareServer = true
        let minimal = builder.makeActivity()
        precondition(minimal?.details == "Playing Minecraft")
        precondition(minimal?.state == nil)
        precondition(minimal?.start == nil)

        builder.shareActivity = false
        precondition(builder.makeActivity() == nil)

        builder.shareActivity = true
        builder.shareWorld = true
        builder.world = String(repeating: "x", count: 200)
        precondition(builder.makeActivity()?.details.count == "Playing ".count + 96)

        builder.shareMode = true
        builder.shareServer = false
        builder.server = "secret.example.net"
        precondition(builder.makeActivity()?.state?.contains("secret") == false)

        builder.shareServer = true
        precondition(builder.makeActivity()?.state?.contains("secret.example.net") == true)

        builder.world = "   "
        precondition(builder.makeActivity()?.details == "Playing Minecraft")

        print("Discord activity tests passed")
    }
}
