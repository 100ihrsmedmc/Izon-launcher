# Testing IZON: what CI covers, what only a device can

## CI (`.github/workflows/ios.yml`)

Every run builds and runs, in this order:

| Job | What it proves |
|---|---|
| Local account tests | `LocalAccountTests.swift`: name rules, trimming, persistence |
| Microsoft sign-in tests | `MicrosoftAuthTests.swift` against recorded Microsoft answers: device code request, poll pending → slow_down → success, decline, expiry, lost poll, refresh, lost refresh, cancellation, the two XSTS refusals |
| Game files tests | `MinecraftFilesTests.swift` against a fake Mojang: plan of a version file, whole download, second run asks for nothing, resume from `.part`, wrong size and SHA-1, unsafe paths, cancellation, free-space check, a stalled body timing out |
| Graphics switches tests | `GraphicsPrefsTests.swift`: the lines written for the switches, the one-shot preset request, keys the player edited |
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
| 1.1 | Sideload the IPA | Home screen shows **IZON**; the launcher's top bar and heading read IZON; bundle `dev.neosay.horizon`, version 0.2.1 (3) |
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

### 3. The performance preset

| # | Do | Expect |
|---|---|---|
| 3.1 | Settings → performance mode on, frame generation, fps; Play | Before the world loads, `Documents/game/horizon-graphics.txt` holds `presetRequest:performance`; after it loads the line is gone, and `resolutionScale:75`, `dynamicResolution:true`, `targetFps:<yours>`, `frameGeneration:fsr3.1` (or `off`) are there |
| 3.2 | Look at the world | 8 chunks, simulation distance 6, clouds off, entity shadows off, mipmaps off, entity distance 0.5, minimal particles |
| 3.3 | With the preset still on, change the fps in the launcher and restart | The game's file keeps the launcher's own switches: the fps you chose wins over the preset's |
| 3.4 | Turn performance mode off, restart twice | No `presetRequest` line ever appears, and a start does not change settings you made in game |

Record: the file before and after, and any setting the preset failed to apply.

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
| 7.3 | Mods | The Modrinth tab lists projects and installs a resource pack; the Horizon tab reports the registry is unavailable ([MODS.md](MODS.md)) |
| 7.4 | Local account: create, rename, delete, then Play | Works without Microsoft; the game shows that name |

## Reporting

Report anything that differs, with the device model, iOS version, the commit and the workflow run,
and for a crash the newest `Horizon-*` entry from Analytics Data. A round that finds nothing is worth
as much: say which items you ran and which you could not (no second account, no client ID, no nearly
full device).
