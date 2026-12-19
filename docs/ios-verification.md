# What the iOS build proves, and what it does not

> 🤖 Published by 100ihrsmedmc's AI agent (OpenHands), not by 100ihrsmedmc personally.

The iOS workflow builds the app on macOS and runs the Swift harnesses; it cannot sign in to
Microsoft, download every game file or play a world. This page separates what was checked on a
device from what rests on CI, a unit test or source analysis. The last IPA recorded here is the
6.0.0 one, built by iOS run
[47897759386](https://github.com/100ihrsmedmc/Izon-launcher/actions/runs/47897759386) (number
102) from commit `a501fab`; the artifact is `IZON-ios-unsigned-102`. The 5.0.0 result below is
the first real-device check. **10.0.0 has not been built as an IPA or run on a device in this
environment.**

A host without macOS can still record what the device presented: [the device harness](ios-device-harness.md)
installs the IPA, runs it and records the presented frame rate, GPU samples and the log.

## 10.0.0: what this environment could check

| Area | Evidence here | Still needs a device |
| --- | --- | --- |
| MetalFX Spatial | The non-Apple path compiles and falls back; `ResolutionPlan` tests pin 720p→1080p, native and Resolution Scale sizes; `spatial_supported` and `SpatialScaler::new` are behind `target_vendor = "apple"` and the OS availability check. | Scaler creation, output, frame pacing, thermal behaviour and the fallback on a device without MetalFX (TESTING 3.5–3.9). |
| Shader Render Distance | `shader_view_blocks`, the `vanilla_visible` split and `plain_tier_matches` (the g-buffer rule) are tested; the shadow reach follows the shadow distance alone; the world distance and fog are untouched. | Visual check that chunks 8–16 stay visible on the plain path while 0–8 use the pack and shadows, with a pack that keeps no g-buffer (TESTING 3.10), and that a g-buffer pack draws every chunk with its own program. |
| Living World Cache | LRU eviction, byte budget, `take_near`, `invalidate` and `clear` are unit-tested; the cache is swapped with the level, the dimension left behind is dropped, and the world close clears it. | Memory headroom over a long walk, and that the cache does not push the app into jetsam. |
| Chunk preloading | The 1K–100K range, 10K warning, pause/resume/cancel state machine and hosted-only rule are unit-tested. | A real hosted world: no cheats, progress, disk use and playability (TESTING 3.11–3.13). |
| Liquid Glass | The Swift sources compile in CI; the iOS 17 material fallback is source-level. | Look and contrast on iOS 26 and iOS 17 devices. |
| Controllers | The Swift GameController bridge and `pad.rs` path are source-level; it names the pad family, asks the display link for up to 120 Hz, and scales look by the measured delta. CI compiles them. | Bluetooth pairing, bindings, glyph family and reconnect (TESTING 11.1–11.2). |
| Discord | OAuth2/PKCE, SHA-256 and activity filtering (version, the game's mode, session time, privacy switches) have Swift tests; tokens are Keychain-backed. Rich Presence has a publisher seam only. | A live link, avatar, game mode, privacy switches and unlink (TESTING 11.3–11.5). |
| Mellow v3.5 black polygon | The pack probe shows `gbuffers_skybasic` hides the disc and writes transparent black; Horizon now gives a pack that program vanilla's disc without its own enclosing cube. Not reproducible without a Metal device. | `HORIZON_PACK_DIAG=1` with Mellow v3.5 on a device. |

## 11.0.0: what this environment could check

| Area | Evidence here | Still needs a device |
| --- | --- | --- |
| Chunk Detail Distance removed | The setting, its row, its key and its language string are gone; a saved `detailDistance` parses as an unknown line and changes nothing (`a_saved_chunk_detail_distance_is_ignored`). The full-detail radius is the render distance (`full_detail_chunks`), and far terrain no longer turns itself on to cover a ring that no longer exists. | A world opened with a 10.0.x `horizon-graphics.txt`: the picture matches the same settings chosen by hand. |
| Preload band order | `Ranges::priority` ranks the band's chunks after the players' view and then row by row (`a_bands_rows_are_generated_in_sweep_order`); a band holds at most eight rows (`a_band_holds_a_few_rows_of_a_small_area`), and the sweep still visits every chunk once (`sweeps_every_chunk_of_the_area_once`). | A hosted world on a phone: `/pregen start` progress moves within the first band, and memory does not grow with the target's area. |
| Plain tier rule | `plain_tier_matches` refuses a pack whose post programs sample any buffer, the world colour included, which is what docs/graphics.md already described; the pack's shadow reach stops at the shader view distance. | A pack with a tonemapping composite: no far section is tinted twice, and shadows end where the split does. |
| MetalFX Temporal | The world pass jitters for the scaler under a shader pack too (`metalfx_temporal_wants_jitter`); the settings row reads the scaler's own state and says `On (fallback: TAA)` when the device refused it. | iOS 26 on a MetalFX-capable device: the switch reads `On`, a still camera keeps its detail, and a pack on the same scene does not smear. |
| HDR | iOS offers scRGB only (`hdr::pick` on iOS drops HDR10, the 10-bit path that stopped the app on device in 0.1.0), and `horizon_hdr::apple::display_hdr_info` reads `UIScreen`'s EDR headroom on the main thread, so Auto uses potential headroom above 1 like macOS. Tests: `ios_offers_scrgb_only`, `the_edr_multipliers_become_headroom_and_hdr`. | An iPad Pro (or another EDR screen): HDR On presents without a crash, a white patch above paper white reads brighter than an SDR white patch, Auto turns HDR on with the screen's headroom and off on an SDR-only screen, and the log names scRGB. Also check the HDR page's calibration on a device: it has no absolute nits from `UIScreen`, so Auto stays at 203/1000 nits until the player calibrates. |

## Verified on a device

| Change | How it was checked |
| --- | --- |
| Mods > Horizon loads | 5.0.0 on an iPad Pro 11-inch M4, iPadOS 27.0: the red “Horizon's registry is unavailable” error was gone and the categories loaded. 6.0.0 does not change the endpoint or the compatibility filter. |
| The app installs and launches | The 5.0.0 IPA was sideloaded and opened on the same iPad. The signing route, the exact build and the remaining launcher/game flows are for the 10.0.0 device round. |

## Verified locally (Swift 6.0.3 on Linux)

| Check | Result |
| --- | --- |
| Syntax | `swiftc -parse` parses every `ios/Horizon` and `ios/Tests` Swift source without errors. |
| Foundation-only harnesses | All 12 compile and pass: local account, frame rate, launcher preferences, optimisation plan, performance analysis, Nearby policy, Prepare service, registry, Microsoft sign-in, game files, Discord OAuth and Discord activity. On Linux, game files uses a SHA-1 stand-in for CryptoKit and Prepare service imports `FoundationNetworking`. |
| Project and resources | `project.yml` parses (10.0.0, build 20, `dev.neosay.horizon`); both iOS JSON files parse. |

This does not type-check or link the UIKit, GameController or Metal app target. The macOS CI
build is still the first full build, and the device table above is still the only runtime evidence.

## Verified on macOS CI

| Change | How it was checked |
| --- | --- |
| The app compiles | `xcodebuild -configuration Release -sdk iphoneos` → `BUILD SUCCEEDED` in [run 47897759386](https://github.com/100ihrsmedmc/Izon-launcher/actions/runs/47897759386); the unsigned app is packaged as `IZON-unsigned.ipa` and uploaded as `IZON-ios-unsigned-102` (39,885,457 bytes, SHA-256 `cba6f195…565580`). |
| Rust for iOS | `cargo build --profile ios -p horizon-ios --target aarch64-apple-ios` succeeds. |
| Swift harnesses | Local account, launcher text is English, Microsoft sign-in, Prepare service address, game files and registry tests run with Apple's `swiftc` before the build. |
| Registry behaviour | `RegistryTests.swift` covers valid JSON, schema 2, HTML with 200, 403/404, empty, malformed, oversized, revoked ids and files, code mods, other game versions, foreign file hosts, the CDN rewrite and the cache/built-in/retry paths. |
| The icon and version | In the 6.0.0 IPA, the asset catalog carried one 1024 × 1024 RGB image. It embedded `AppIcon60x60@2x.png` (120 × 120) and `AppIcon76x76@2x~ipad.png` (152 × 152); both decode to the blue Z/arrow artwork. `Info.plist` reported `CFBundleShortVersionString` 6.0.0, `CFBundleVersion` 9 and `MinimumOSVersion` 17.0. The binary was Mach-O arm64 and there was no `_CodeSignature`. 10.0.0 changes the version to 10.0.0 (20); its IPA has not been built here. |

## Supported only by source analysis or benchmarks

| Change | What stands in for a device measurement |
| --- | --- |
| The render-distance table fits a phone's memory | `memory_budget`'s unit tests pin the shape (never above the player's choice, never below 4, rising with headroom); the table's numbers come from the game's own peak figures, not a new device run. |
| A memory warning lowers the distance | Source-level: `window_handler.rs` handles it and calls the same ceiling. The 5.0.0 device round did not provoke it. |
| The preloader recovers from a dropped chunk | `Streaming::ensure_generated` re-queues only columns that are neither loaded nor already generating, finishing, decorating or checked out for light/save; `unstick_light` now always leaves an unlit loaded column in `dirty_light`. A unit test covers the re-queue selection. The 15-second stall path still needs the device test in [TESTING.md](../ios/TESTING.md). |
| Shader Shadow Distance is independent | `shader_shadow_blocks` turns the setting into blocks; the shadow pass caps its reach; the pack's `shadowDistance` is capped when it loads; the pack's environment expressions now receive the world's render distance, not the shadow tier. The regular chunks past the tier keep the pack's terrain program. Optional far LOD tiles still use the plain pipelines (the known exception). No 10.0.0 frame-time measurement exists. |
| Shader Render Distance is dual rendering | `shaderViewDistance` is a second, independent setting (`shader_view_blocks`); sections past it move to `vanilla_visible` and draw through the plain terrain pipelines while the world's `distance` and every chunk stay unchanged. The split runs only for a pack whose programs read and write no buffer but the world's colour (`PackPost::plain_tier_matches`); a g-buffer pack keeps every chunk on its own terrain program, because the plain tier cannot fill the g-buffer its `deferred` and `composite` read. The shadow map follows `shader_shadow_blocks` alone, and the baked `shadowDistance` with it. Host tests cover the split predicate, the g-buffer rule and the settings round trip; no device frame-time measurement exists. |
| Performance presets cap shadows | Full Performance sets 4 chunks, Performance 8 and Balanced 12; Quality and Ultra keep the pack's own `shadowDistance`. The table is unit-tested. This is a setting change, not a measured fps claim. |
| Microsoft sign-in | `MicrosoftAuthTests` only; no live account in the tested states was tried on a device. The build still uses the borrowed public client ID unless `HZ_MSA_CLIENT_ID` is set. |
| Game-file download | `MinecraftFilesTests` with a fake Mojang: plan, resume, wrong size/SHA-1, unsafe paths, cancellation, free-space and a stalled body. No full download was run on a device. |
| Preparing resources | `horizon-prepare` needs Java; iOS has none. The GitHub Prepare workflow is the no-local-computer route. |
| No frame-time or battery measurement on 10.0.0 | The 4.0.0 notes recorded an M4 iPad scene going from 60 to 116 fps with the Quality upscaler; that is not a 10.0.0 measurement, not a MetalFX measurement and not a promise for other devices. |

## Reproducing the binary check

```sh
gh run download 47897759386 -n IZON-ios-unsigned-102 -D /tmp/ipa
cd /tmp/ipa && unzip -q IZON-unsigned.ipa -d Payload
plutil -p Payload/Payload/Horizon.app/Info.plist | grep -E 'CFBundleShortVersionString|CFBundleVersion'
python3 - <<'PY'
import zipfile
z = zipfile.ZipFile('IZON-unsigned.ipa')
print(z.testzip())
print([n for n in z.namelist() if 'AppIcon' in n][:4])
PY
```

The IPA is unsigned: `Payload/Horizon.app/_CodeSignature` is absent. Sideload it with
SideStore/AltStore, or sign it with your own certificate.
