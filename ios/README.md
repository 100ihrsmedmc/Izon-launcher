# IZON Launcher (Horizon for iOS)

IZON is a fork of Horizon's unofficial iOS port, built and named IZON: the Rust game as a static
library (`crates/horizon-ios`), with a SwiftUI launcher in Liquid Glass (iOS 26; a material fallback
from iOS 17) and touch controls. Upstream code, its MIT licence and attribution are unchanged; only
the app's display name and the launcher's title say IZON.

## Nearby play

**Nearby** hosts an open world over Network.framework: Bonjour discovery with
`includePeerToPeer` (Wi-Fi or Wi-Fi peer-to-peer/AWDL), with a loopback TCP proxy on the guest so
Minecraft's own networking is unchanged. It works without a router. iOS has no public
IP-over-Bluetooth API, so Bluetooth is not the transport and the UI does not claim it.

## How it fits together

- `main.swift` calls `hz_run()` (Rust). winit starts `UIApplicationMain` and calls back
  `hz_swift_show_launcher`, and Swift shows the launcher window.
- **Play** passes `--name` for a local profile, or gets a fresh Microsoft session and writes
  `--session-file` for Microsoft sign-in, then calls `hz_play([...args])`. The game starts inside the same event loop (`horizon_client::ios`): on iOS
  the game's handler is handed to the app's loop instead of opening a loop of its own.
- **Touch controls** are a pass-through window above the game's window. They send control-socket
  lines (`key w down`, `mouse left click`, `turn 2.5 -1`, `hotbar 3`) through `hz_input`, and the
  game runs them each frame as a replay would. They show only while `hz_playing()` (in the world
  with no screen open). Elsewhere the virtual mouse shows instead.

**Menus and inventory: the virtual mouse.** A cursor you move like a trackpad (drag anywhere),
a tap clicks at it, two fingers scroll; buttons LMB, RMB (hold them while another finger drags
stacks), Back (Esc) and the wheel. The game's own view never gets a finger.

## Controls

| Control | Action |
|---|---|
| Stick (left) | W A S D; pushed to the rim straight ahead: sprint |
| Drag anywhere | look around (nothing else: actions are buttons) |
| Attack (LMB) / Use (RMB) | break and attack / use and place |
| Jump, Attack, Use, Sneak (toggle), Sprint (toggle) | Space, left button, right button, Shift, Ctrl |
| Inventory, Drop, Chat, Pause, View | E, Q, T + system keyboard, Esc, F5 |
| Hotbar strip | `hotbar 1-9`; resize it in the editor to sit over the game's |
| Layout | the editor: drag, resize, opacity, toggle, add custom buttons (any key or mouse button) |

The layout lives in `Library/Horizon/controls.json`.

## Resources

The game needs the resources `horizon-prepare` builds from **your own** copy of Java Edition 26.3
(`.local/horizon-client/26.3`). Import that folder in the launcher (Files), or copy it to
`Documents/resources/26.3` with Finder (file sharing is on). Never commit or share it.

### Downloading Minecraft's own files

**Файлы игры → Скачать…** (Play or Settings) downloads the pinned version's files from Mojang into
`Documents/minecraft`, in the official launcher's layout: the version file, the client jar, the
libraries, the logging setup, the asset index and every asset object it names. Each file is checked
against the size and SHA-1 Mojang lists; a file already there and whole is not downloaded again, a
stopped download resumes from its `.part`, and a body that does not match is fetched again. The
downloader follows the launcher's own (`launcher/src/mojang.rs`), which lives in a desktop-only
workspace the app cannot link.

These are the **inputs** of preparation, not the prepared resources: `horizon-prepare` runs
vanilla's own exporters, which need a JDK, and iOS has no Java. Point
`horizon-prepare --minecraft-dir` at `Documents/minecraft` on a computer, then import the `26.3`
folder it writes as above. [PREPARATION.md](PREPARATION.md) records what those exporters are, why
the app cannot run them yet, and what an on-device preparation would need.

The download checks free space before it starts and says how much is missing; it keeps whole files,
resumes `.part` files and re-fetches a body that does not match Mojang's SHA-1.

## Local account

Enter a nickname and tap **Войти локально**. Names use 3–16 ASCII letters, digits or underscores;
spaces around the name are trimmed. The profile stays on this device between app launches until
**Выйти** is tapped. No Microsoft client ID or network request is needed for local sign-in.
Prepared resources are still required. Local profiles work in single player and on servers with
online authentication disabled; Microsoft-authenticated servers still need Microsoft sign-in.
In multiplayer, the game derives the offline UUID from the name, so changing it changes the player identity.

## Microsoft sign-in

Microsoft sign-in remains available for accounts that own Minecraft: Java Edition.
A port may not use Horizon's client ID (docs/forking.md). Register your own:

1. Azure portal → App registrations → New: personal Microsoft accounts only, *Allow public client
   flows: Yes*.
2. Apply for Minecraft API access with the App ID review form (https://aka.ms/mce-reviewappid).
   Until Mojang approves it, sign-in stops with "not approved by Mojang yet".
3. Put the client ID in the repository variable `HZ_MSA_CLIENT_ID` (Settings → Variables →
   Actions). The workflow passes it into `Info.plist`.

[AZURE_APP.md](AZURE_APP.md) has the full registration (public client flows, no secret, no redirect
URI, Mojang's App ID review) and shows how to test a registration with `curl` before building.

## Discord

Account linking uses Discord OAuth2 as a public client with PKCE; the app never holds a client
secret and the password is entered on Discord's page. Register your own application:

1. Discord Developer Portal → New Application, then OAuth2 → enable **Public Client**.
2. Add the redirect URI `izon://discord-callback`.
3. The repository default is the IZON application ID `1580251646125154438`; override it with the
   repository variable `DISCORD_CLIENT_ID` (Settings → Variables → Actions) if you use your own
   application. The workflow passes it into `Info.plist`.

Linking shows the Discord name, avatar and privacy switches. Rich Presence on iOS additionally
needs the **Discord Social SDK** (iOS 15.1+) enabled for the application and linked into the
target; without it the launcher says so and does not claim the status was published. See
[UPGRADE.md](UPGRADE.md#9-discord-what-works-now-and-what-the-build-needs).

## Mods

Content mods, resource packs and shader packs install from Modrinth. The built-in registry
(`horizon-rust/horizon-mods`) is private, so the six native mods it holds are not in this build:
[MODS.md](MODS.md) lists them and what restoring them takes.

## Build

GitHub Actions: **Actions → iOS → Run workflow**. It builds the Rust library, generates the Xcode
project and makes `IZON-unsigned.ipa` (an artifact). Sideload it with AltStore, SideStore,
Sideloadly or TrollStore.

What CI covers and what to check on a device: [TESTING.md](TESTING.md).

On a Mac:

```sh
ios/build-rust.sh                       # target/aarch64-apple-ios/ios/libhorizon_ios.a
cd ios && xcodegen generate && open Horizon.xcodeproj
```

## Not done yet

- Controllers (GameController.framework): gilrs has no iOS backend, so `controllers` is off.
- Horizon's extras (Discord, friends, heartbeat) are off.
- Quitting the game ends the app. iOS can't restart a winit loop, so there is no way back to the launcher.
- The system clipboard: text copied in the game pastes only in the game.
- Preparing the resources on the device: `horizon-prepare` runs Java exporters, and iOS has no Java,
  so the downloaded files are prepared on a computer (Resources above, and
  [PREPARATION.md](PREPARATION.md) for what that would take).
- The built-in native mods (FPS counter, Keystrokes, Zoom, Minimap, Recipes, Coordinates HUD) are
  missing: their registry is private ([MODS.md](MODS.md)).
- Microsoft sign-in needs this fork's own Azure app registration and Mojang's approval of it
  ([AZURE_APP.md](AZURE_APP.md)); until then only local accounts work.
- Nothing here has been run on a device: no live Microsoft sign-in, no full asset download, no
  gameplay check. CI builds the app and runs the Swift tests.
