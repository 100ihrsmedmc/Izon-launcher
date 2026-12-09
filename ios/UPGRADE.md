# IZON 3 upgrade: audit, architecture, and verification

This document is the audit and the implementation plan for the dual-launcher, nearby
multiplayer, device optimisation, frame-rate and performance-assistant work. It also records what
was verified, what needs a physical device, and what the platform does not allow.

## 1. What the repository actually is

- `crates/horizon-client` is Minecraft: Java Edition 26.3 rewritten in Rust (wgpu/Metal on iOS).
- `crates/horizon-ios` is the static library the Swift app links.
- `ios/` is the IZON app: a SwiftUI launcher in front of that Rust library, touch controls, a
  local/Microsoft account, Mojang file download, mods, and a game folder under `Documents/game`.
- There is no Java runtime, no JVM, and no LWJGL in this app. The game is the Rust engine.
- The AIR reference (`herbrine8403/Amethyst-iOS-MyRemastered`) is an Amethyst/Pojav-style
  **JVM** launcher: OpenJDK 8/17/21, LWJGL, MobileGlues/MoltenVK, Caciocavallo, JIT.

### The premise that has to be corrected

The request describes IZON as the Java launcher and AIR as the Rust one. In this repository the
opposite is true: IZON is already the Rust engine, and the AIR reference is the Java/JVM launcher.

The implementation follows the repository, not the inverted premise:

- **IZON** keeps the current experience and the current Rust runtime.
- **AIR** is a second, separately managed launcher experience for the same Rust runtime: its own
  instance folder, resources, worlds, mods, settings, controls and optimisation profile. It is
  not a rename and not a visual mode.
- Shipping the reference AIR's JVM stack inside this app would require bundling a JRE and a JIT
  (`MAP_JIT`, TrollStore/JIT entitlement). The app has neither, iOS does not grant JIT to ordinary
  sideloaded apps, and mixing a second runtime would break the single-window winit loop. That is
  recorded as a blocked remaining requirement in §8 rather than faked.

## 2. Bluetooth and nearby multiplayer: API audit

Checked against Apple's current public APIs:

| API | What it can do | Verdict for Minecraft |
| --- | --- | --- |
| CoreBluetooth (BLE) | GATT characteristics and L2CAP connection-oriented channels; no IP stack | BLE is for small peripheral traffic. It cannot carry Minecraft's TCP stream at playable throughput/latency, and there is no public IP-over-Bluetooth API on iOS. Not used. |
| Bluetooth PAN / RFCOMM | Desktop-style personal area networking | **Not available to third-party iOS apps.** No public API. |
| MultipeerConnectivity | Discovery and reliable streams over Apple's nearby transports (Wi-Fi peer-to-peer/AWDL, infrastructure Wi-Fi; the system may use Bluetooth for discovery) | Viable, but it carries its own stream protocol, not IP. It would need a byte-pump and cannot expose a TCP endpoint to Minecraft. Not used as the transport. |
| Network.framework + Bonjour + `includePeerToPeer` | TCP/UDP over infrastructure Wi-Fi and Wi-Fi peer-to-peer (AWDL), with Bonjour discovery and no router | **Chosen.** It gives a real TCP endpoint, so Minecraft's own networking is unchanged. Works without internet. iOS 17+ (deployment target). |
| Wi-Fi Aware | Android-style neighbour awareness | Not a public iOS API. Not used. |

Conclusion: Bluetooth cannot replace Minecraft's networking protocol. The supported no-internet
path on iOS is Wi-Fi peer-to-peer (AWDL) with Bonjour discovery, which Network.framework exposes
as ordinary TCP. The app therefore implements **Nearby Multiplayer** on that transport and states
this in the UI and docs; it does not claim Bluetooth transport.

## 3. Architecture

### 3.1 Launcher profiles

`LauncherKind` (`izon`, `air`) selects a `RuntimeProfile` with completely separate paths:

| | IZON | AIR |
| --- | --- | --- |
| game folder | `Documents/game` (unchanged) | `Documents/air/game` |
| resources | `Documents/resources/26.3` (unchanged) | `Documents/air/resources/26.3` |
| Mojang files | `Documents/minecraft` | `Documents/air/minecraft` |
| logs/home | `Documents/logs` | `Documents/air/logs` |
| settings | `Library/Horizon/launcher.json` | `Library/AIR/launcher.json` |
| controls | `Library/Horizon/controls-v2.json` | `Library/AIR/controls-v2.json` |
| mods manifest | `Library/Horizon/installed-mods.json` | `Library/AIR/installed-mods.json` |
| optimisation snapshot | `Library/Horizon/optimize-snapshot.json` | `Library/AIR/optimize-snapshot.json` |

The Microsoft/local account and the news feed are shared, because they are account/network
infrastructure, not runtime state. Nothing else is shared.

### 3.2 In-process game control

The game already has a line/JSON control protocol (`horizon-ctl`, `game/control.rs`) and a rich
`stats` reply: frame percentiles, CPU and GPU percentiles, phase averages, allocator counters.
On iOS the app cannot spawn `horizon-ctl`, so `crates/horizon-client/src/ios.rs` gains an
in-process queue, drained by the game thread beside the touch input, and `horizon-ios` exposes:

- `hz_command(line) -> json` — one control line, answered by the game (blocking, called off the
  main thread).
- `hz_available_memory()` — the jetsam headroom (`os_proc_available_memory`).

This is not the agent socket: it needs no socket file, does not mark the game as agent-started,
and keeps working with **No AI** on (LAN hosting and diagnostics are not AI features). The AI
assistant UI is hidden when `horizon-extras.txt` says `noAi:true`.

### 3.3 Nearby multiplayer

- Host: play a world, wait until the game reports `screen: Playing`, send `lan open <port>` over
  the in-process channel, then advertise `_izon-nearby._tcp` with an `NWListener` whose
  `NWParameters.includePeerToPeer = true`. Each accepted connection is proxied byte-for-byte to
  `127.0.0.1:<lan port>`.
- Guest: browse `_izon-nearby._tcp` with `NWBrowser` (peer-to-peer enabled), join, open a loopback
  `NWListener` on `127.0.0.1:0`, and proxy each connection to the host endpoint. The game is
  started with `--server 127.0.0.1:<loopback port>`.
- Method selection: Network.framework picks infrastructure Wi-Fi or AWDL for the same Bonjour
  endpoint. If the host also publishes a direct LAN address, the guest probes it with a short TCP
  connect and prefers it (lower latency) when reachable; otherwise it uses the peer-to-peer
  endpoint. Selection is a pure, tested policy.
- Loss/reconnect: the proxy reports state changes; the UI shows connected/reconnecting/failed.
  Reconnection uses bounded exponential backoff. A Minecraft TCP session cannot be resumed after
  the transport dies (the protocol is stateful), so the game returns to its disconnect screen and
  the launcher offers **Reconnect**; the proxy and discovery re-establish for the next join.

### 3.4 Optimisation

- `DeviceProfile` reads public APIs only: `sysctl` model identifier, `ProcessInfo` memory/cores/
  thermal/low-power, Metal device family and working-set size, `UIScreen` scale/size and
  `maximumFramesPerSecond`, and the game's measured `display.refresh_hz`.
- `OptimizationPlanner` is pure logic: device tier from GPU family + memory + cores + refresh,
  then a plan whose every value is in the range the game accepts. It also produces one reason per
  change. It is tested against several synthetic device profiles.
- Applying writes `horizon-graphics.txt`, the launcher's prefs and `options.txt` (`maxFps`) and
  snapshots the previous values. **Restore previous configuration** writes the snapshot back.

### 3.5 Frame rate

`FrameRatePolicy` is pure logic: 120 is offered only when `maximumFramesPerSecond >= 120` and Low
Power Mode/thermal limits do not cap it. The choice is persisted per launcher, shown once as a
dialog, changeable later in Settings, and written to `maxFps` (vanilla limiter) and `targetFps`
(dynamic resolution). The assistant additionally verifies the game's measured
`display.refresh_hz` before claiming 120.

### 3.6 Performance assistant

`PerformanceAnalyzer` consumes real measurements from `stats`, `state` and `memory`:

- bottleneck from CPU vs GPU p95 (and the phase averages when they are present);
- stutter from p99/p50 and max/p95 ratios and the low-1% FPS;
- memory pressure from resident memory and the jetsam headroom;
- thermal/low-power/display caps;
- shader cost when a shader pack is active and the GPU is the limit;
- chunk backlog and entity counts.

It produces findings with the numbers that caused them and recommendations with explicit changes.
Safe changes are applied live through `render-distance`, `lod-distance` and `gpu-culling`;
file-only changes are marked **next launch**. Nothing runs in the background: sampling happens
only while the assistant sheet is open. When the game is not running, the assistant falls back to
launcher-level facts and says measurements are unavailable.

This is a deterministic on-device analyser, not an LLM and not a fixed preset list. The UI says so
("on-device analysis; no cloud").

## 4. Performance audit and changes made

Launcher-side findings fixed in this change:

1. `applyGraphics()` ignored the player's frame-rate choice and Low Power Mode, always writing
   `max(60, maximumFramesPerSecond)`. It now uses `FrameRatePolicy` and writes `maxFps` too.
2. The heat observer was never removed when the game ended, and the heat guard did not account
   for Low Power Mode. The observer is now installed only while playing and removed on failure.
3. `GraphicsFile.set` rewrote the file through several temporary strings. It now parses once and
   writes once; the game keeps unknown lines.
4. The launcher had no way to stop background work on the Nearby page. Sessions, listeners,
   browsers and timers are now torn down on page exit and on launcher switch.
5. The AI sampler is a single `Task` with an explicit cancel; it does not run while gaming.

Game-side levers exposed (not reimplemented): dynamic resolution, frame generation, GPU culling,
section culling, entity/particle culling, chunk upload budgets, worker threads, battery mode,
shadow cache and shader render distance. The optimiser and assistant set these through the
documented file/control interfaces; no rendering code is changed, so visual output and shader
support are untouched unless the player accepts a change.

Not measured here: GPU/CPU timings, frame pacing and memory on a physical device. The container
has no Apple SDK, no iOS device, and no Metal. The CI job builds the app; §7 lists the device
benchmarks that remain.

## 5. Verification matrix

| Item | State |
| --- | --- |
| Profile separation (IZON/AIR paths, settings, controls, mods) | Implemented; pure path/merge tests in CI |
| Device detection (public APIs) | Implemented; requires device for real values |
| One-tap optimisation + explanation + restore | Implemented; planner and snapshot tested |
| 120/60 policy, dialog, persistence, Settings change | Implemented; policy tested |
| In-process control bridge (Rust) | Implemented; compiles in the iOS CI job (host toolchain cannot build `cfg(ios)`) |
| Performance monitor/analyser/apply | Implemented; analyser tested on synthetic measurements |
| Nearby discovery/host/join/proxy | Implemented; policy and framing tested; two-device run needs hardware |
| Discord account linking (OAuth2 + PKCE) | Implemented; OAuth/SHA-256 tests in CI |
| Discord application ID and redirect | Verified against Discord: the token endpoint accepts the client and `izon://discord-callback` with PKCE, returning `invalid_grant` for a fake code |
| Discord Rich Presence | Awaiting Discord Social SDK; iOS requires the SDK and account linking, not desktop RPC |
| Bluetooth transport | Blocked by iOS (no public IP-over-Bluetooth); documented, not claimed |
| AIR as a JVM launcher | Blocked (needs bundled JRE + JIT); AIR is the separate Rust instance |
| Rust `cargo check`/tests | Not runnable in this container (no Rust toolchain/Apple SDK); CI job covers it |
| iOS build / IPA | Not runnable here (no macOS/Xcode); CI job covers it |
| Physical-device FPS, pacing, memory, thermal | Awaiting device |

## 6. What the UI adds

- Launcher selector at the top: **IZON** / **AIR**, with the active one marked and a one-line
  identity for each.
- Play page: **Auto Optimize My Device**, **AI Optimize FPS**, frame-rate row, Nearby row.
- Nearby page: host switch, discovered worlds, connection state, method explanation.
- Settings: frame rate (60/120), optimisation and restore, assistant, per-launcher identity and
  advanced AIR renderer switches.
- Settings and Play: **Discord** row with link state, avatar, username and privacy switches.
- Sheets: first-run 120/60 choice, optimisation result/restore, assistant analysis/apply,
  Discord account linking and what-is-shared switches.

## 7. Device checklist for the new features

1. On a ProMotion iPhone, the first launch after updating shows the 120/60 dialog once; choosing
   60 writes `maxFps:60`; changing it in Settings survives a relaunch.
2. On a 60 Hz device the dialog never appears and Settings shows 60 only.
3. Auto Optimize on an A17 Pro and on an older A12 produce different plans; the explanation lists
   the detected device facts; Restore returns the exact previous files.
4. With the game running, the assistant shows measured p50/p95/p99, CPU/GPU split and a
   bottleneck; a GPU-bound scene recommends resolution/dynamic-resolution changes.
5. Two devices on the same Wi-Fi, and two devices with Wi-Fi but no router (AWDL), can discover
   each other and join; the host's world is playable; killing Wi-Fi shows a reconnect state.
6. Switching IZON/AIR shows different worlds/settings and never mixes folders.

## 8. Remaining requirements (explicitly not claimed)

- **Bluetooth as an IP transport**: impossible with public iOS APIs. Nearby uses AWDL/Wi-Fi.
- **A true JVM AIR** (the reference implementation): needs an embedded JRE, JIT entitlement and a
  separate event loop; out of scope for this app and not shippable through ordinary sideloading.
- **Seamless mid-session reconnection** of a Minecraft TCP connection: not possible without
  protocol-level resume; the launcher reconnects the transport and the player rejoins.
- **120 FPS on every scene**: the target is a cap, not a guarantee; the assistant reports the
  measured rate instead of claiming it.
- **Discord Rich Presence without the Social SDK**: not possible on iOS. Discord documents
  Rich Presence RPC for desktop and, from Social SDK 1.10, Android; iOS requires the Social SDK
  and a linked account. The launcher therefore links the account and prepares the activity, but
  does not claim the status was published until the SDK adapter is present.

## 9. Discord: what works now and what the build needs

Implemented in `ios/Horizon/Discord/`:

- OAuth2 authorization-code flow with PKCE (S256), public client, no client secret in the app.
  `ASWebAuthenticationSession` opens Discord's own page; IZON never sees the password.
- Token storage in the existing Keychain, refresh on expiry, revoke on unlink.
- Profile (`/users/@me`) with username, display name and avatar.
- Privacy switches: master activity switch, world name, game/version, session time, server
  address (off by default). The activity builder filters these before anything is sent.
- A presence seam (`DiscordPresenceReporting`) so the Social SDK adapter can be added without
  changing the account or UI code.

To enable linking in a build:

1. Create a Discord application and a developer team.
2. In OAuth2, enable **Public Client** and add the redirect URI
   `izon://discord-callback`.
3. Build with `DISCORD_CLIENT_ID=<application id>`; the repository default is the IZON
   application ID `1580251646125154438`, and the `DISCORD_CLIENT_ID` repository variable
   overrides it. Without any ID, the Discord row says the build is not configured.

To publish Rich Presence on iOS, additionally:

1. Enable **Discord Social SDK** in the application's Developer Portal page and download the
   iOS C++ SDK.
2. Add the SDK to the Xcode target and implement `DiscordPresenceReporting` with its
   `Client::UpdateRichPresence` call. Discord requires account linking before presence on iOS.
3. Register the Social SDK mobile redirect URI `discord-<application id>:/authorize/callback`
   and add that URL scheme to `ios/project.yml` (the current `izon://` scheme is for the OAuth2
   flow above).

The code deliberately does not use a user token with Discord's Gateway to fake presence: that is
a self-bot, against Discord's terms, and would risk the player's account.
