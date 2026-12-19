# Testing IZON: what CI covers, what only a device can

> 🤖 Published by 100ihrsmedmc's AI agent (OpenHands), not by 100ihrsmedmc personally.

## CI (`.github/workflows/ios.yml`)

Every run builds and runs, in this order:

| Job | What it proves |
|---|---|
| Local account tests | `LocalAccountTests.swift`: name rules, trimming, persistence |
| Launcher preferences tests | `LauncherPrefsTests.swift`: older `launcher.json` keeps its values and defaults the new keys, graphics-file edits replace one key, `options.txt` keeps the other options, and the Auto Optimize snapshot restores the exact files |
| Launcher text is English | `ios/check_text.py`: no Cyrillic in the launcher's sources |
| Frame rate, optimisation, assistant and nearby tests | `FrameRateTests.swift`, `OptimizationPlanTests.swift`, `PerformanceAnalysisTests.swift`, `NearbyPolicyTests.swift`: the 60/120 policy, the Auto Optimize plan and its restore, the assistant's analysis, and the Nearby privacy rules |
| Discord tests | `DiscordOAuthTests.swift` (PKCE, token exchange/refresh, errors) and `DiscordActivityTests.swift` (privacy switches, version, mode and session time) |
| Microsoft sign-in tests | `MicrosoftAuthTests.swift` against recorded Microsoft answers: device code request, poll pending → slow_down → success, decline, expiry, lost poll, refresh, lost refresh, cancellation, the two XSTS refusals |
| Prepare service address tests | `PrepareServiceTests.swift`: the GitHub Prepare workflow's address and inputs |
| Game files tests | `MinecraftFilesTests.swift` against a fake Mojang: plan of a version file, whole download, second run asks for nothing, resume from `.part`, wrong size and SHA-1, unsafe paths, cancellation, free-space check, a stalled body timing out |
| Registry tests | `RegistryTests.swift`: valid JSON, schema 2, HTML with 200, 403/404, empty, malformed, oversized, revoked ids and files, code mods, other game versions, foreign file hosts, the CDN rewrite, and the cache/built-in/retry paths |
| Rust for iOS | `crates/horizon-ios` and the game compile for `aarch64-apple-ios` |
| Xcode project, App, IPA | the app builds unsigned; `IZON-ios-unsigned-<run>` is uploaded |

A push to `ios-port`, a pull request into `ios-port`, `izon/**` or `openhands/**`, or a manual run
starts it. The IPA of a pull request's run is the code under review. The Release step needs a tag or
the manual input, so a pull request never publishes.

CI cannot sign in to Microsoft (no client ID, no account), cannot reach a device, and cannot play.

## Device checklist

Record, for each item: the device model, the iOS version, the commit and the workflow run the IPA
came from (`gh run download <id> -n IZON-ios-unsigned-<n>`), and every place the result differed from
the expectation. Times in seconds, memory in MiB.

Prerequisites: an iPhone or iPad on iOS 17+, a signing route (AltStore, SideStore, Sideloadly or
TrollStore), and — for sign-in — an Azure app of this fork's own ([AZURE_APP.md](AZURE_APP.md))
approved by Mojang.

Keep the app's folder at hand in the Files app: **Files → On My iPhone → Horizon**, holding `game`
(the game's own files), `logs`, `minecraft` (Mojang's files) and `resources`. Inside `logs`:
`logs/latest.log` is the game's log (the app's `--home` is `Documents/logs` and the game logs in
`home/logs`), `startup-trace.json` names the last step of the last start, `last-error.txt` is a start
that failed.

### 1. Install and first launch

| # | Do | Expect |
|---|---|---|
| 1.1 | Sideload the IPA | Home screen shows **IZON** with the blue Z/arrow icon; the launcher's top bar and heading read IZON; bundle `dev.neosay.horizon`, version 10.0.0 (20) |
| 1.2 | Launch cold, first time after install | The launcher appears within a few seconds, no white or black screen first; Play says “Files needed”; Settings and Play both offer «Файлы игры» |
| 1.3 | Kill from the app switcher, relaunch | Settings and the touch layout are as you left them (`Library/Horizon/launcher.json`, `controls-v2.json`) |
| 1.4 | Change a setting, kill, relaunch | It survived |

Record: cold-start seconds, and any entry under Settings → Privacy & Security → Analytics &
Improvements → Analytics Data that starts with `Horizon` (a crash report).

### 2. Memory, and what happens when iOS says it is low

The app logs the headroom iOS still allows every second, and whenever it falls by 32 MiB:
`Horizon iOS: N MiB left before the memory limit` in `logs/latest.log`. That number is what
`os_proc_available_memory` returns, and the render-distance ceiling is built on it.

| # | Do | Expect |
|---|---|---|
| 2.1 | Read the log with the launcher idle, at the title screen, and in a world at the default distance | Three different baselines; write them down |
| 2.2 | Walk or fly for 5 minutes with the slider at its maximum | The number falls and then settles; turning around frees the chunks behind you and it recovers somewhat |
| 2.3 | Provoke a warning: leave IZON in the background, open a memory-hungry app (Safari with many tabs, a 3D game), come back; or load a large texture pack; or attach Xcode to a debug build and use Debug → Simulate Memory Warning | Two log lines: `the system warned that memory is low (render distance N, X MiB left)` and `render distance lowered to N to stay within the memory limit`. At most one lowering per 10 s, never below 4 chunks. The view distance visibly drops |
| 2.4 | Read the slider's maximum in Settings | It matches what the phone allows (`hz_max_render_distance`); on a 4 GB phone it should be lower than on an 8 GB one — record both if you have two |
| 2.5 | With the thermal guard on, play 15 minutes in a warm room | At `.serious` the distance becomes 6, at `.critical` 4, and it returns once the phone cools. No log line: watch the view distance |
| 2.6 | If the app disappears on its own | iOS ended it for memory (jetsam): there is no crash report and the log stops mid-line. Note the last line and the last headroom figure — that is the evidence this budget needs |

Record: the three baselines, the lowest figure in 2.2, whether 2.3 fired, and whether 2.6 happened.

### 3. Graphics, in the game

Graphics are the game's own now: the launcher writes nothing into `horizon-graphics.txt`, so what the
player sets in Horizon Graphics stays.

| # | Do | Expect |
|---|---|---|
| 3.1 | Settings page | No performance-mode or frame-generation switch: its subtitle points at Esc → Options → Horizon Graphics |
| 3.2 | In game: Options → Horizon Graphics → Performance preset, then Advanced → resolution scale 75 | The world draws at 75%; the game's own pages show the value. Frame Generation is off on iOS and its row says why |
| 3.3 | Restart the app and open Horizon Graphics again | Every value from 3.2 is still there |
| 3.4 | Compare `Documents/game/horizon-graphics.txt` before and after a launch from the launcher | The launcher changed no line of it |

Record: the file before and after, and any setting the game failed to keep.

### 3b. 10.0.0 graphics: MetalFX, shader tiers and preloading

| # | Do | Expect |
|---|---|---|
| 3.5 | Open Quality on a device that offers MetalFX | The MetalFX Spatial and MetalFX Temporal switches and the MetalFX group (Render Resolution, Native Resolution) appear once — no duplicated rows. Turn MetalFX Spatial on at Quality | The world renders smaller and the output fills the screen; Render Resolution reads the internal and output sizes. Record them |
| 3.6 | Turn MetalFX Temporal on (MetalFX Spatial turns off), then pan and walk | The world renders smaller and the temporal scaler rebuilds it; edges stay steady and the picture does not smear behind the camera or at silhouettes; Render Resolution reads the internal and output sizes. Record them and any ghosting |
| 3.7 | Set Resolution Scale 75, then Upscaling Sharpness 0 and 100, with each MetalFX scaler | The output follows 75%; sharpness changes visibly; no black frame and no stall |
| 3.8 | Turn MetalFX off, then on again | The game returns to TAA/native and back without a black frame; the choice (spatial or temporal) survives a restart |
| 3.9 | On a device that does not offer MetalFX | No MetalFX switch or group; no crash; TAA/native runs |
| 3.10 | Read the MetalFX Temporal row on a device or OS without the temporal scaler | It says Unavailable with the reason and cannot be selected |
| 3.11 | With a g-buffer pack (Mellow, Complementary, BSL): Shader Render Distance 1, world render distance 8 | The whole world draws with the pack's program and its sky, sun and fog are unchanged: no sky, disc or lit mess where the far terrain is. With a pack that keeps no g-buffer, the same settings leave chunks past 1 on Horizon's plain path, all still visible |
| 3.12 | In a hosted world, set Preload Chunks 1,000 and turn preloading on | The status row counts up; pause, resume and cancel work; no cheats are required; the world stays playable |
| 3.13 | Set Preload Chunks above 10,000 | A warning shows the estimated disk and time; the game does not keep every pregenerated column in RAM |
| 3.14 | Join someone else's LAN world and open Preloading | The switch is blocked with “Only in a world you host…” |
| 3.15 | Walk away from spawn, return, then enter a Nether portal and come back | The return is quicker than a cold load; the Nether never shows Overworld chunks; memory does not keep growing across repeated portal trips (the dimension left behind drops its cache) |
| 3.16 | On an iPad Pro or another EDR screen, Horizon Graphics → HDR → On, then look at a bright light or the sun, and read `logs/latest.log` | No crash; the log says `Horizon renderer: HDR output scRGB`; highlights above a white block read brighter than white; the HDR page's rows work. Then set HDR → Auto on an SDR-only screen: it stays SDR, and the log says `HDR output not offered by this display`. If the app does crash on turning HDR on, the next start holds HDR back and the row says why — record the log and the device |

Record: the internal/output sizes for both scalers, whether 3.5 duplicated a row, any ghosting
with MetalFX Temporal, the frame-time samples at the two shader tiers, and the preload counts
reached before pause/cancel.

### 4. Game startup and shutdown

| # | Do | Expect |
|---|---|---|
| 4.1 | Play a world | The launcher hides and the game's window takes over; the touch controls appear only in the world, with no screen open. Record seconds to title and to world |
| 4.2 | Make a start fail: delete a file inside `Documents/resources/26.3` (keep `horizon-resources.json`, or the launcher refuses before Play) and play | The launcher comes back saying “The game did not start: …” with the reason from `hz_last_error`; `logs/last-error.txt` holds it and `logs/startup-trace.json` names the last step that ran. Record all three |
| 4.3 | Pause → Save and Quit to Title, then reopen the world | Position, inventory and the world's changes survived |
| 4.4 | Title screen → Quit Game | **Open question.** Today the code asks the event loop to end, and winit's iOS backend ignores that (README, "Quitting the game"). Write down exactly what you see: the app stays on the title screen, a frozen frame, a black screen, or the app disappears. Do not force-quit until you have written it down |
| 4.5 | Home button mid-game for a minute, then back | The game resumes; no black screen, no lost world |
| 4.6 | Leave it in the background for 10+ minutes | iOS may end it (record whether it did, and whether the world was saved) |

Record: 4.1's timings, what 4.4 actually does, and whether 4.3's save is complete.

### 5. Download integrity and interrupted downloads

| # | Do | Expect |
|---|---|---|
| 5.1 | Game files → Download | Progress by files and bytes; the app stays responsive; several hundred MB (assets dominate). Record total MB and time |
| 5.2 | Download again, untouched | It asks for nothing: every file's size and SHA-1 matched. Record the bytes |
| 5.3 | Change one byte in a file under `Documents/minecraft`, download again | Only that file is fetched again |
| 5.4 | Force-quit mid-download, reopen, download again | It continues from the `.part` files, not from zero. Record the bytes of the second run |
| 5.5 | Airplane mode mid-download, then off, then retry | An error naming the file, then the retry continues |
| 5.6 | On a nearly full device | It refuses before writing, saying how much is missing and how much is free |

Record: 5.1's totals, 5.4's bytes, and any file that fails twice.

### 6. Microsoft sign-in, ownership, refresh

| # | Do | Expect |
|---|---|---|
| 6.1 | Build without `HZ_MSA_CLIENT_ID` | The button says “Not available in this build: no client ID.” — the expected state, not a bug |
| 6.2 | With a client ID: tap Microsoft sign-in | A sheet with a code, Copy, and the Microsoft page; entering the code on another device moves the sheet to “Signed in: <name>” by itself. Record the wait |
| 6.3 | Sign in with an account that owns Java Edition | Play works; the name shown is the Minecraft name |
| 6.4 | If you have a second account without Java Edition, sign in with it | “This account does not own Minecraft: Java Edition.” (the `mcstore` entitlement check). If you have only one account, say so and skip |
| 6.5 | Cancel on the Microsoft page | “Sign-in cancelled.” |
| 6.6 | Let a code expire (about 15 minutes) | “The code expired. Try again.” |
| 6.7 | Airplane mode during the poll | “Cannot reach Microsoft: …” |
| 6.8 | A child account, a region-blocked account, an account that needs age verification, if you have them | “A child account: …”, “Xbox Live is not available in this account's country.”, “This account must confirm its age at xbox.com.” |
| 6.9 | Force-quit and reopen | Still signed in. Tokens are in the keychain (`dev.horizon.ios.account`, keys `microsoft` and `session`, ThisDeviceOnly, so a backup to another phone does not carry them) |
| 6.10 | Leave it signed in overnight (the Minecraft token lasts about 24 h), Play the next day | It refreshes silently — MSA refresh token, XSTS, `login_with_xbox`, entitlements, profile — and enters the world without a new code. Record whether the name changed |
| 6.11 | Search `logs/latest.log` for `eyJ` and for the access token | Nothing: no token reaches the log. `tmp/horizon-session.json` exists only during a Play and is gone once the game has read it; its permissions are `0600` |

Record: which messages appeared, the exact text of any that differs, and 6.10's result.

### 7. The rest of the app (nothing here should have changed)

| # | Do | Expect |
|---|---|---|
| 7.1 | On a computer: `horizon-prepare --minecraft-dir <the downloaded folder>`, then import the `26.3` folder in the launcher | The eyebrow changes from “Files needed” to “Done” |
| 7.2 | Play | Terrain, sky and mobs render; the stick walks; drag looks; Attack/Use break and place; the virtual mouse clicks menu buttons; inventory stacks move with LMB held; sound plays; Pause (Esc) opens the game menu |
| 7.3 | Mods | Modrinth lists projects and installs a resource pack; Mods > Horizon lists 79 installable projects (of 303 in the live index) with no error, and FPS Counter, Keystrokes, Zoom and Coordinates HUD install. Minimap is not offered as installable; Recipes is absent ([MODS.md](MODS.md)) |
| 7.4 | Local account: create, rename, delete, then Play | Works without Microsoft; the game shows that name |

### 8. Chunk preloading

Open a world you host, then **Options → Horizon Graphics → Performance**. The target is a square
around the player; 1,000 chunks is 33 × 33.

| # | Do | Expect |
|---|---|---|
| 8.1 | Turn **Chunk Preloading** on with the 1,000-chunk target | The status becomes “Preloading: N of M chunks”; N rises without pressing Pause/Resume |
| 8.2 | Watch for two minutes | The counter keeps moving; the world stays playable; no long freeze |
| 8.3 | Pause, wait 5 s, Resume | The counter holds while paused and continues from the same N after Resume |
| 8.4 | If it stalls for 15 s | `logs/latest.log` gets “pregeneration waits on row … queued again”, and progress resumes without pause/resume. If it does not, save that line and the row it names |
| 8.5 | Cancel | The task stops, the band unloads, and the chunks already generated stay saved |
| 8.6 | Close and reopen the world | The world loads with no corruption; the pregenerated area is there |

Record: target, N after two minutes, whether 8.4 fired, and any chunk that failed twice.

### 9. Shader shadow distance

Use a pack that casts shadows (Mellow or another), with render distance 16.

| # | Do | Expect |
|---|---|---|
| 9.1 | Set **Shader Shadow Distance** to 8 chunks | Shadows end around 8 chunks; regular terrain past 8 chunks still uses the pack's lighting, not vanilla's flat shading; no black tiles |
| 9.2 | Set it to 16, then Auto | The shadow map and shadows grow; Auto follows the pack's own `shadowDistance` |
| 9.3 | Change it while in a world | The pack reloads once; no crash; the value survives a restart |
| 9.4 | Record frame time at 8 and 16 in the same place | A repeatable difference. Do not report an fps number without the device, pack and scene |
| 9.5 | Turn far terrain (LOD) on and look at the far tiles | Optional far LOD tiles still use the plain pipelines; regular chunks use the pack. This is the known exception |
| 9.6 | Set **Shader Render Distance** to 8 chunks with render distance 16, first with a g-buffer pack then with one that keeps none | The g-buffer pack draws every chunk with its own program: the world is whole and its sky, sun and fog are unchanged. The plain pack's chunks 8–16 stay visible on Horizon's plain path, and neither the world edge nor the fog moves |
| 9.7 | Set Shader Render Distance to Auto, then 16, then 1 | Auto and 16 leave the picture as it was; 1 changes nothing on a g-buffer pack (the split is off for it) and no setting shrinks the shadow map or the pack's `shadowDistance` |
| 9.8 | Load Mellow v3.5 and look at the horizon at day and night | The black polygon/horizon is gone; the sky and fog look as the pack intends. If it is still black, record `HORIZON_PACK_DIAG=1`'s report and a screenshot |

Record: pack name and version, render distance, both shader distances, the two frame-time samples and
whether 9.5's far tiles differ.

### 10. Icon and version

| # | Do | Expect |
|---|---|---|
| 10.1 | Home screen | The blue Z/arrow icon fills the icon mask; no white border and no clipped arrow |
| 10.2 | Launcher's title/About | Version 10.0.0 (20) |
| 10.3 | Settings → General → iPad/iPhone Storage → IZON | The icon and version match the installed IPA |

### 11. Controllers and Discord (10.0.0)

| # | Do | Expect |
|---|---|---|
| 11.1 | Pair a Bluetooth controller before launching, then Play | Movement, look, jump, attack, use and the menu button reach the game through `pad.rs`; the glyphs match the pad family (Xbox, PlayStation, Nintendo); the touch overlay does not fight the controller |
| 11.2 | Disconnect and reconnect the controller mid-game, then quit with a stick held | Input stops cleanly and returns; no key stays held; the next world starts with every control released |
| 11.2b | On a ProMotion iPad, look around at 60 and 120 FPS | The same stick deflection turns at the same speed; the camera does not turn twice as fast at 120 Hz |
| 11.3 | Settings → Discord → Link | Discord's own page opens; after authorising, the launcher shows the username and avatar; the app never asks for the password |
| 11.4 | Toggle each privacy switch, then play; change the mode with `/gamemode creative`, then `survival` | The prepared activity contains only the allowed fields and follows the mode change; the launcher does not claim the status was published (no Social SDK in this build) |
| 11.5 | Unlink Discord | The profile disappears and the tokens are revoked; no Discord token remains in the Keychain |

Record: the controller model and connection type, which bindings differed from `pad.rs`, and
whether 11.4's privacy switches changed the prepared activity as expected.

## Reporting

Report anything that differs, with the device model, iOS version, the commit and the workflow run,
and for a crash the newest `Horizon-*` entry from Analytics Data. A round that finds nothing is worth
as much: say which items you ran and which you could not (no second account, no client ID, no nearly
full device).
