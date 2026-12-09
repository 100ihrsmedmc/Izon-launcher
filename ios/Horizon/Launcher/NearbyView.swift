import SwiftUI

/// Nearby play: one device hosts its open world, the others join. The transport is explained in
/// the page because iOS has no public IP-over-Bluetooth API; discovery and TCP use Wi-Fi and AWDL.
struct NearbyPage: View {
    @EnvironmentObject var nearby: NearbyCoordinator
    @ObservedObject var model: LauncherModel
    @State private var world: String?
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        PageScroll {
            PageHead(title: "Nearby",
                     subtitle: "Play with people in the same room, with or without a router. This uses Apple's Wi-Fi peer-to-peer (AWDL) and your Wi-Fi network; iOS has no public IP-over-Bluetooth API, so Bluetooth is not the transport.")
            HStack(spacing: 10) {
                worldMenu
                Button { host() } label: {
                    Text(nearby.hosting ? "Hosting" : "Host a world").frame(minWidth: 110)
                }
                .buttonStyle(HZButton(kind: .accent))
                .disabled(busy || nearby.hosting)
                Spacer()
            }
            .padding(.top, 16)
            .padding(.bottom, 12)
            if let message {
                Text(message).font(HZ.sans(12)).foregroundStyle(HZ.warn)
            } else if let error = nearby.error {
                Text(error).font(HZ.sans(12)).foregroundStyle(HZ.danger)
            } else if let method = nearby.method, nearby.connected {
                Text("Connected · \(method.label) · local port \(nearby.joinPort)")
                    .font(HZ.sans(12)).foregroundStyle(HZ.ready)
            } else {
                Text(nearby.status).font(HZ.sans(12)).foregroundStyle(HZ.muted)
            }
            Hairline().padding(.top, 8)
            if nearby.candidates.isEmpty {
                Text(nearby.hosting
                     ? "Your world is advertised. On the other device, open Nearby and join it."
                     : "No nearby worlds yet. Ask the host to open a world and host it; both devices need Wi-Fi turned on.")
                    .font(HZ.sans(13)).foregroundStyle(HZ.muted)
                    .padding(.vertical, 18)
            } else {
                ForEach(nearby.candidates) { candidate in
                    NumberedRow(number: 0, title: candidate.name, detail: candidate.detail) {
                        Button("Join") { join(candidate) }
                            .buttonStyle(HZButton(kind: .pill))
                            .disabled(busy || nearby.hosting)
                    }
                }
            }
            if nearby.hosting {
                HStack {
                    Text("Guests join the world already open on this device. Leaving this page stops advertising.")
                        .font(HZ.sans(12)).foregroundStyle(HZ.muted)
                    Spacer()
                    Button("Stop hosting") { nearby.stop() }.buttonStyle(HZButton(kind: .text))
                }
                .padding(.vertical, 12)
            }
            Footer()
        }
        .onAppear {
            if !AppBridge.shared.isGameRunning { nearby.stop() }
            world = model.settings.lastWorld.isEmpty ? model.worlds.first : model.settings.lastWorld
            nearby.startBrowsing()
        }
        .onDisappear {
            // Play hides the launcher while the game runs; the host listener and guest proxy
            // must outlive this page for that session.
            if !AppBridge.shared.isGameRunning && !nearby.hosting && !nearby.connected {
                nearby.stop()
            }
        }
    }

    private var worldMenu: some View {
        Menu {
            if model.worlds.isEmpty {
                Text("No worlds yet")
            } else {
                ForEach(model.worlds, id: \.self) { name in
                    Button(name) { world = name }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(world ?? "Choose a world").font(HZ.mono(13)).foregroundStyle(HZ.ink).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(HZ.muted)
            }
            .padding(.horizontal, 14).frame(minHeight: 40)
            .background(HZ.pill, in: Capsule())
        }
    }

    private func host() {
        guard let world else {
            message = "Choose a world to host."
            return
        }
        guard model.canPlay else {
            message = "Sign in and import the game resources before hosting."
            return
        }
        busy = true
        message = nil
        model.play(world: world)
        Task {
            do {
                _ = try await nearby.startHosting(name: model.nearbyName,
                                                  motd: "\(model.nearbyName)'s world")
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }

    private func join(_ candidate: NearbyCandidate) {
        busy = true
        message = nil
        Task {
            do {
                let port = try await nearby.join(candidate)
                model.play(world: nil, server: NearbyPolicy.loopback(port))
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}
