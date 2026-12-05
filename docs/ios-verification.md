# What the iOS build proves, and what it does not

The iOS workflow builds the app on a Mac and nothing here ran on a phone, so this page says, for
each change, what was checked on iOS itself, what rests on a Linux measurement or a unit test, and
what is still unverified. The run quoted is `iOS` #6 (`46258172262`, commit `32e03e0`), the first
green one; it built `libhorizon_ios.a`, `xcodebuild`'s unsigned app and `IZON-unsigned.ipa`.

## Verified on iOS

| Change | How it was checked |
| --- | --- |
| mimalloc is Rust's allocator in the app | In the linked `Horizon` executable (arm64, iOS 17.0, 103 MiB), the four allocator shims tail-branch into mimalloc: `___rust_alloc` → `_mi_malloc_aligned`, `___rust_dealloc` → `_mi_free`, `___rust_realloc` → `_mi_realloc_aligned`, `___rust_alloc_zeroed` → `_mi_zalloc_aligned`. All four mimalloc symbols are defined in `__TEXT` of that binary, not imported. |
| The app compiles with the new SwiftUI code | `xcodebuild -configuration Release -sdk iphoneos` → `BUILD SUCCEEDED`; the launcher's new strings (the memory ceiling under the render-distance slider) are in the shipped binary. |
| The memory ceiling is wired in | `os_proc_available_memory` and the `hz_max_render_distance` export are in the binary; the loading window calls the ceiling on every start. |
| The preset request reaches the game | `presetRequest` is in the binary, written by the launcher and parsed by `graphics.rs`. |
| The four Swift harnesses pass with Apple's toolchain | The workflow runs `local-account`, `microsoft-auth`, `minecraft-files` and `graphics-prefs` tests with `swiftc` on macOS before the build. |

## Supported only by Linux benchmarks or source analysis

| Change | What stands in for an iOS measurement |
| --- | --- |
| mimalloc is faster on this allocation pattern | `alloc_bench` on 4-core Linux x86-64: local −15 %/−17 %, cross-thread free −60 %/−77 %. The pattern (small blocks per thread, meshes freed where another thread uploaded them) carries over; the constants do not, and glibc's allocator is not a phone's. No frame-time or battery measurement exists on a device. |
| The render-distance table fits a phone's memory | `memory_budget`'s four unit tests pin the shape (never above the player's choice, never below 4, rising with headroom); the table's numbers come from the game's own peak figures, not from a device. |
| A memory warning lowers the distance | Source-level: `window_handler.rs` handles it and calls the same ceiling. Nothing exercised it on a device. |
| The preset request applies a table | `settings.rs` tests on Linux for the game side, `GraphicsPrefsTests` for the launcher side. End to end (launcher → file → game start) not run. |
| A stalled download resumes | The timeout is compile-verified by this build; the resume path is unit-tested with a fake transport. No interrupted download was run on a device. |
| The two new XSTS refusals | `MicrosoftAuthTests` only; no live account in those states was tried. |
| Sign-in and the first game download, end to end | Not run at all: needs a device and an Azure client ID in `HZ_MSA_CLIENT_ID` (the build above has an empty one). |

## Reproducing the binary check

```sh
gh run download 46258172262 -n IZON-ios-unsigned-6 -D /tmp/ipa
cd /tmp/ipa && python3 -c "import zipfile; zipfile.ZipFile('IZON-unsigned.ipa').extractall('.')"
python3 - <<'EOF'
import lief
b = lief.MachO.parse("Payload/Horizon.app/Horizon").at(0)
print([s.name for s in b.symbols if "rust_alloc" in s.name])
print(len([s for s in b.symbols if s.name.startswith("_mi_")]), "mimalloc symbols")
EOF
```

`lief` reads the Mach-O from any OS; the shims' targets come from disassembling them with
`capstone` at the symbol addresses.
