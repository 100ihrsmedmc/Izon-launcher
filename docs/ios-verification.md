# What the iOS build proves, and what it does not

The iOS workflow builds the app on macOS and runs the Swift harnesses; it cannot sign in to
Microsoft, download every game file or play a world. This page separates what was checked on a
device from what rests on CI, a unit test or source analysis. The 6.0.0 IPA is built by the iOS
workflow; its asset and run are linked from the GitHub release. The 5.0.0 result below is the
first real-device check.

## Verified on a device

| Change | How it was checked |
| --- | --- |
| Mods > Horizon loads | 5.0.0 on an iPad Pro 11-inch M4, iPadOS 27.0: the red “Horizon's registry is unavailable” error was gone and the categories loaded. 6.0.0 does not change the endpoint or the compatibility filter. |
| The app installs and launches | The 5.0.0 IPA was sideloaded and opened on the same iPad. The signing route, the exact build and the remaining launcher/game flows are for the 6.0.0 device round. |

## Verified on macOS CI

| Change | How it was checked |
| --- | --- |
| The app compiles | `xcodebuild -configuration Release -sdk iphoneos` → `BUILD SUCCEEDED`; the unsigned app is packaged as `IZON-unsigned.ipa` and uploaded. |
| Rust for iOS | `cargo build --profile ios -p horizon-ios --target aarch64-apple-ios` succeeds. |
| Swift harnesses | Local account, launcher text is English, Microsoft sign-in, Prepare service address, game files and registry tests run with Apple's `swiftc` before the build. |
| Registry behaviour | `RegistryTests.swift` covers valid JSON, schema 2, HTML with 200, 403/404, empty, malformed, oversized, revoked ids and files, code mods, other game versions, foreign file hosts, the CDN rewrite and the cache/built-in/retry paths. |
| The icon and version | The asset catalog carries one 1024 × 1024 RGB image; `Info.plist` reports `CFBundleShortVersionString` 6.0.0 and `CFBundleVersion` 9. The release asset is checked after upload. |

## Supported only by source analysis or benchmarks

| Change | What stands in for a 6.0.0 device measurement |
| --- | --- |
| The render-distance table fits a phone's memory | `memory_budget`'s unit tests pin the shape (never above the player's choice, never below 4, rising with headroom); the table's numbers come from the game's own peak figures, not a new device run. |
| A memory warning lowers the distance | Source-level: `window_handler.rs` handles it and calls the same ceiling. The 5.0.0 device round did not provoke it. |
| The preloader recovers from a dropped chunk | `Streaming::ensure_generated` re-queues only columns that are neither loaded nor already generating, finishing, decorating or checked out for light/save; `unstick_light` now always leaves an unlit loaded column in `dirty_light`. A unit test covers the re-queue selection. The 15-second stall path still needs the device test in [TESTING.md](../ios/TESTING.md). |
| Shader Shadow Distance is independent | `shader_shadow_blocks` turns the setting into blocks; the shadow pass caps its reach; the pack's `shadowDistance` is capped when it loads; the pack's environment expressions now receive the world's render distance, not the shadow tier. The regular chunks past the tier keep the pack's terrain program. Optional far LOD tiles still use the plain pipelines (the known exception). No 6.0.0 frame-time measurement exists. |
| Performance presets cap shadows | Full Performance sets 4 chunks, Performance 8 and Balanced 12; Quality and Ultra keep the pack's own `shadowDistance`. The table is unit-tested. This is a setting change, not a measured fps claim. |
| Microsoft sign-in | `MicrosoftAuthTests` only; no live account in the tested states was tried on a device. The build still uses the borrowed public client ID unless `HZ_MSA_CLIENT_ID` is set. |
| Game-file download | `MinecraftFilesTests` with a fake Mojang: plan, resume, wrong size/SHA-1, unsafe paths, cancellation, free-space and a stalled body. No full download was run on a device. |
| Preparing resources | `horizon-prepare` needs Java; iOS has none. The GitHub Prepare workflow is the no-local-computer route. |
| No frame-time or battery measurement on 6.0.0 | The 4.0.0 notes recorded an M4 iPad scene going from 60 to 116 fps with the Quality upscaler; that is not a 6.0.0 measurement and is not a promise for other devices. |

## Reproducing the binary check

```sh
# Replace with the run that built the release.
gh run download <run-id> -n IZON-ios-unsigned-<run-number> -D /tmp/ipa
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
