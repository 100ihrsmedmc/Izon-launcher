import SwiftUI

/// Account linking and the privacy switches for Discord. Rich Presence itself is sent by the
/// Discord Social SDK when it is linked into the build; this sheet never claims otherwise.
struct DiscordSheet: View {
    @EnvironmentObject var discord: DiscordStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            HZ.page.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        PageHead(title: "Discord",
                                 subtitle: "Link your Discord account. The password is entered on Discord's own page; IZON never sees it.")
                        Button("Done") { dismiss() }.buttonStyle(HZButton(kind: .pill))
                    }
                    if !discord.configured {
                        Text("This build has no Discord application ID. Set DISCORD_CLIENT_ID when building to enable linking.")
                            .font(HZ.sans(13)).foregroundStyle(HZ.warn)
                    }
                    switch discord.state {
                    case .signedOut:
                        Text("Not linked. Linking shows your Discord name and avatar in IZON and lets the Social SDK publish what you are playing.")
                            .font(HZ.sans(13)).foregroundStyle(HZ.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Link Discord") { discord.link() }
                            .buttonStyle(HZButton(kind: .accent))
                            .disabled(!discord.configured)
                    case .working:
                        HStack(spacing: 10) { ProgressView(); Text("Waiting for Discord…").font(HZ.sans(13)).foregroundStyle(HZ.muted) }
                            .padding(.vertical, 16)
                    case .linked(let user):
                        HStack(spacing: 14) {
                            AsyncImage(url: user.avatarURL) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Circle().fill(HZ.pill)
                            }
                            .frame(width: 56, height: 56)
                            .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(user.displayName).font(HZ.sans(18, .medium)).foregroundStyle(HZ.ink)
                                Text("@\(user.username)").font(HZ.mono(12)).foregroundStyle(HZ.muted)
                            }
                            Spacer()
                            Button("Unlink") { discord.unlink() }.buttonStyle(HZButton(kind: .text))
                        }
                        .padding(.vertical, 6)

                        Hairline()
                        Text("WHAT IZON SHARES").font(HZ.mono(11)).kerning(0.6).foregroundStyle(HZ.faint)
                        privacyRow("Share activity", "The master switch. Off sends nothing.", $discord.shareActivity)
                        privacyRow("World name", "The world or server name you are in.", $discord.shareWorld)
                            .disabled(!discord.shareActivity)
                        privacyRow("Game and version", "Java Edition 26.3 and singleplayer or multiplayer.", $discord.shareMode)
                            .disabled(!discord.shareActivity)
                        privacyRow("Session time", "How long you have been playing.", $discord.shareElapsed)
                            .disabled(!discord.shareActivity)
                        privacyRow("Server address", "Off by default; a server address can be private.", $discord.shareServer)
                            .disabled(!discord.shareActivity)
                        if let status = discord.presenceStatus {
                            Text(status).font(HZ.sans(12))
                                .foregroundStyle(discord.presenceStatus == "Shown on Discord" ? HZ.ready : HZ.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("On iOS, Discord Rich Presence is published through the Discord Social SDK, not desktop RPC. The SDK needs a Discord application with the Social SDK enabled and a mobile redirect URI.")
                            .font(HZ.sans(11)).foregroundStyle(HZ.faint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let error = discord.error {
                        Text(error).font(HZ.sans(12)).foregroundStyle(HZ.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(24)
                .frame(maxWidth: 640, alignment: .leading)
                .glassCard(cornerRadius: 28)
            }
        }
    }

    private func privacyRow(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(HZ.sans(13, .medium)).foregroundStyle(HZ.ink)
                Text(detail).font(HZ.sans(11)).foregroundStyle(HZ.muted)
            }
            Spacer()
            HZToggle(isOn: value)
        }
        .padding(.vertical, 8)
    }
}
