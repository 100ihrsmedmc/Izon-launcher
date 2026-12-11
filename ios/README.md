# IZON Launcher (Horizon for iOS)

IZON is a fork of Horizon's unofficial iOS port, built and named IZON: the Rust game as a static
library (`crates/horizon-ios`), with a SwiftUI launcher in Liquid Glass (iOS 26; a material fallback
from iOS 17) and touch controls. Upstream code, its MIT licence and attribution are unchanged; only
the app's display name and the launcher's title say IZON. The current build is IZON 10.0.0.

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

**Game files → Download…** (Play or Settings) downloads the pinned version's files from Mojang into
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

Without a computer, the **Prepare** workflow does the same on a GitHub runner and leaves the `26.3`
folder as the run's artifact: download it, unzip it on the phone, Import it. [PREPARATION.md](PREPARATION.md).

The download checks free space before it starts and says how much is missing; it keeps whole files,
resumes `.part` files and re-fetches a body that does not match Mojang's SHA-1.

## Local account

Enter a name and tap **Sign in** under Local. Names use 3–16 ASCII letters, digits or underscores;
spaces around the name are trimmed. The profile stays on this device between app launches until
**Sign out** is tapped. No Microsoft client ID or network request is needed for local sign-in.
Prepared resources are still required. Local profiles work in single player and on servers with
online authentication disabled; Microsoft-authenticated servers still need Microsoft sign-in.
In multiplayer, the game derives the offline UUID from the name, so changing it changes the player identity.

## Microsoft sign-in

Microsoft sign-in remains available for accounts that own Minecraft: Java Edition, and it works in
a build with no Azure registration of its own: `MicrosoftAuth.clientID` falls back to the public
client ID Pomme's launcher publishes for this same device-code flow
(`borrowedClientID` in `ios/Horizon/Account/MicrosoftAuth.swift`). That fallback is why the button
works out of the box, and it is borrowed, not owned: Microsoft can revoke it, and its owner sees
these sign-ins as theirs. Register your own before you ship to anyone else:

1. Azure portal → App registrations → New: personal Microsoft accounts only, *Allow public client
   flows: Yes*.
2. Apply for Minecraft API access with the App ID review form (https://aka.ms/mce-reviewappid).
   Until Mojang approves it, sign-in stops with "not approved by Mojang yet".
3. Put the client ID in the repository variable `HZ_MSA_CLIENT_ID` (Settings → Variables →
   Actions). The workflow passes it into `Info.plist`, and it wins over the borrowed one.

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

Mods > Horizon reads the public CDN index (`https://dl.playhorizon.dev/mods/pages/index.json`,
schema 1). The live index lists 303 projects; 79 install here: 59 content mods, 6 resource packs
and 14 shader packs. The other 224 are native mods and data packs. The 5.0.0 registry fix was
confirmed on an iPad Pro 11-inch M4, iPadOS 27.0. Mods > Modrinth installs content mods, resource
packs and shader packs that pass the version checks.

The four reported content mods — FPS Counter, Keystrokes, Zoom and Coordinates HUD — install from
Mods > Horizon. Minimap is a native Rust mod and cannot be installed at runtime. Recipes is not in
the live index. The private `horizon-rust/horizon-mods` clone still prevents bundling native mods
and a registry copy into the app: [MODS.md](MODS.md) lists the details and what restoring them
takes.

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

- Controllers: the Swift layer reads GameController.framework (Bluetooth controllers included) and sends the game's control lines, so the existing `pad.rs` bindings work. The Rust gilrs backend stays off on iOS because gilrs has no iOS backend. A physical-controller pass is still needed.
- Horizon's extras: Discord account linking is on, with the profile and privacy switches; Rich Presence is prepared but not published (see [Discord](#discord)). Friends and heartbeat are off.
- Quitting the game: iOS can't end an app programmatically, so winit ignores the request to stop
  its loop, and the app stays on the game's view. [Quitting the game](#quitting-the-game) below has
  what the code does and what a return to the launcher would take.
- The system clipboard: text copied in the game pastes only in the game.
- Preparing the resources on the device: `horizon-prepare` runs Java exporters, and iOS has no Java,
  so the downloaded files are prepared on a computer (Resources above, and
  [PREPARATION.md](PREPARATION.md) for what that would take).
- Native mods and a bundled registry index: the private `horizon-rust/horizon-mods` clone is not
  available to CI, so the app builds without `Registry/` and `native-content/`. The four content
  mods above still install from the live CDN; Minimap and other native mods do not.
- Microsoft sign-in runs on a borrowed public client ID until this fork registers its own
  ([AZURE_APP.md](AZURE_APP.md)). The code path, the device code request and the error texts are
  tested; a live account has not been tried on a device.
- What has been checked on a device: Mods > Horizon loads on an iPad Pro 11-inch M4, iPadOS 27.0
  (5.0.0). The 10.0.0 MetalFX, shader view-distance, living-cache, preloader, Liquid Glass, controller and Discord changes still need a device pass;
  live Microsoft sign-in, a full game-file download and gameplay remain unverified. When the iOS
  workflow runs (on `ios-port`, a version tag or a matching pull request), it builds the app and
  runs the Swift tests. The device checklist is [TESTING.md](TESTING.md).

## Quitting the game

**What happens now.** The game saves the world, then asks the event loop to end
(`poll_closing_save` → `event_loop.exit()` in `game/window_handler.rs`). On iOS that request does
nothing: winit's backend logs "`ControlFlow::Exit` ignored on iOS"
(`winit-0.30.13/src/platform_impl/ios/event_loop.rs`) and its `run` ends in `unreachable!()` after
`UIApplicationMain`, so `ApplicationHandler::exiting` — and with it `Game::shut_down` — is never
delivered. The world is already saved by then, so nothing is lost; the app simply stays on the
game's view, and leaving it takes the app switcher.

**A return to the launcher is possible, and the loop does not have to restart.** `crates/horizon-client/src/ios.rs`
already runs the launcher and the game on one loop, holds the game as `Root { game: Option<Box<dyn
Handoff>> }`, and already goes back to the launcher when a game fails (`error_text` → `game_failed`
→ `hz_swift_game_failed` → `AppBridge.gameFailed()` → `showLauncher()`). A quit needs the same trip,
with four pieces:

1. `Handoff` grows `fn finished(&mut self) -> bool`; the game sets it where it asks the loop to end
   after a quit save (the `Ok(true) => event_loop.exit()` arm of `idle`).
2. `Root::about_to_wait` sees it, calls a `Handoff::shut_down` (because `exiting` never arrives),
   drops the game, and clears `window`, `PLAYING` and `ARGS`.
3. A new hook `game_finished` → `hz_swift_game_finished` → `AppBridge.gameFinished()`: hide and drop
   the controls window, then `showLauncher()` (which recreates the launcher window `gameStarted()`
   set to nil).
4. Play again: `entry::main()` runs a second time in the same loop. The hooks it installs are
   `OnceLock`s set to the same functions, `logging::init` keeps the first logger, and `Options::read`
   re-reads the game's folder, so a second start reuses all of it.

**What makes it a device-only question.** Dropping the game has to release the Metal surface, the
GPU device, the audio output, the world's threads and the game's winit window, and the next Play has
to create a window and a renderer again in the same process. Nothing in CI exercises that pair of
steps, and a leak would show as a lower `os_proc_available_memory` headroom on the second start
(§2 of [TESTING.md](TESTING.md)). The controls overlay must be dropped with it, or it keeps sending
`hz_input` lines to a game that is gone.

Size: about 80–100 lines across `crates/horizon-client/src/ios.rs`, `game/window_handler.rs`,
`game/loading_screen.rs`, `crates/horizon-ios/src/lib.rs` and `ios/Horizon/App/AppBridge.swift`, and
a device round. It is not in this branch; it should be its own change, after the device round says
what a quit does today.

**If the stuck view can't wait**, the smallest honest change is to end the process deliberately on
quit (`std::process::exit(0)`), which is what this page used to claim happens. Apple's guidance is
against ending an app yourself, and it still loses the launcher, so it is a stopgap, not the fix.

