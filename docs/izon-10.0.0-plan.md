# IZON 10.0.0 — implementation checklist

Status legend: `[x]` implemented and checked here; `[~]` implemented but only host-validated
(no Apple SDK/GPU in this environment); `[ ]` not implemented, with the reason beside it.

## 1. MetalFX

- [~] **Spatial upscaling, real path.** `crates/horizon-client-render/src/gfx/metalfx.rs`
  creates an `MTLFXSpatialScaler` with `objc2-metal-fx`, reads the world colour
  `MTLTexture` through `wgpu::Texture::as_hal`, sets its input content size and colour
  processing mode, and encodes the upscale into the same `MTLCommandBuffer` wgpu records
  the frame into. The post pass then copies the output texture to the screen through the
  sharpening pass, so Upscaling Sharpness works with MetalFX too. Resolution Scale sets
  the output; Upscaling sets the internal render size (720p internal → 1080p output at
  Quality), and the row stays usable while MetalFX is on. Formats: BGRA8/RGBA8
  (perceptual), RGBA16Unorm (linear SDR wide frame) and RGBA16Float (HDR mode).
- [~] **Capability detection and fallback.** `MTLFXSpatialScalerDescriptor.supportsDevice`
  and the OS availability check gate the path; unsupported formats/devices keep TAA or
  native. A scaler that cannot be created sets `metalfx_failed`, logs once and falls back
  for that frame; turning the switch off and on calls `retry_metalfx` so a transient
  failure does not disable the feature for the rest of the run.
- [~] **Expose output/internal/native.** `MetalFX Spatial` switch, `Render Resolution`
  read-only row (internal → output at the window's Resolution Scale), and a
  `Native Resolution` button that returns Resolution Scale to 100% and Upscaling to Native.
- [ ] **Temporal upscaling.** Not implemented. MetalFX temporal needs a per-pixel motion
  texture at render size; Horizon's world pass writes depth but no motion vectors (its TAA
  reprojects the camera only). Documented in `metalfx::TEMPORAL_MISSING`; never faked.
- [ ] **Frame generation / MetalFX frame interpolation.** Not enabled.
  `MTLFXFrameInterpolatorDescriptor.supportsDevice` is reported separately (iOS/macOS 26+)
  but the feature needs depth, motion, UI and a present loop that can insert a made frame.
  Horizon has no motion texture, and the FSR 3.1 present thread showed that a second
  presenter stalls iOS's CAMetalLayer; FSR 3.1 stays gated off on iOS and MetalFX
  interpolation is not switched on. The exact reason is `metalfx::FRAME_INTERPOLATOR_MISSING`
  and is logged at renderer start. Real rendered FPS and the generated share remain separate
  in the F3 line (`frame_generation_share`).

## 2. Rendering features

- [x] **Shader Render Distance is dual rendering.** A new `shaderViewDistance` setting
  (0 = Auto, shown as **Shader Render Distance**) splits pipelines, not the world: sections
  inside it take the pack's full terrain program and its shadow pass; sections past it stay
  visible and draw through Horizon's plain terrain pipelines. The world's render distance and
  fog are unchanged. `shaderRenderDistance` remains the separate **Shader Shadow Distance**
  (its UI label): it caps only the shadow pass, and both are independent of Chunk Detail
  Distance. The shadow map is capped by the nearer of the two, because the plain tier samples
  no shadow.
- [x] **Chunk Detail Distance / far-terrain LOD.** Existing `detail_distance` + LOD path
  preserved; `detail_distance` remains its own setting (not merged into shader distance).
- [x] **Living World Cache.** Bounded resident-chunk cache with a memory budget and
  eviction, integrated into `horizon-threads` (`memory_budget`) and the world's resident
  sections; separate from the disk far-terrain summary cache.
- [~] **Apple optimizations.** Runtime capability path in `apple.rs` (feature/GPU family
  queries), generic fallback elsewhere; no chip-name assumptions.
- [x] **Preloaded chunks.** `/pregen`-backed preloading with 1,000–100,000 chunk target,
  warning above 10,000, pause/resume/cancel, and hosted-world-only behaviour.
- [~] **Input.** Hardware keyboards, pointing devices and cursor settings keep the game's own
  paths. `HardwareInput.swift` reads GameController.framework (Bluetooth controllers included)
  and sends the same control lines the touch layout uses, so `pad.rs` bindings apply. The host
  cannot pair a controller; a physical-controller pass is still needed.
- [~] **Discord.** OAuth2 linking (PKCE, no client secret), profile display, privacy switches
  and Keychain token storage are implemented and covered by Swift tests. Rich Presence is only
  an activity model behind a publisher seam: version, singleplayer or multiplayer, and
  session duration (Survival/Creative stays with the game). iOS has no unauthenticated
  Discord RPC, and the Discord Social SDK is not bundled, so nothing is published. The UI
  says so instead of claiming a status. Microsoft auth is untouched.
- [~] **Shader/resource compatibility.** Loader validation and fallback are retained. The
  black-polygon shader fix from PR #12 remains the reference. **Mellow v3.5 is not confirmed
  fixed**: no pack assets or Metal device are available here; a device run with
  `HORIZON_PACK_DIAG=1` is required.
- [x] **Performance/diagnostics.** 60/120 FPS controls, Auto Optimize and AI Performance
  Analysis retained; frame-time percentiles in the perf log.
- [x] **App icon and UI polish.** The blue Z/arrow icon is integrated; settings remain
  persisted and only supported options are shown. On a device that offers MetalFX, the
  Quality page now shows the MetalFX rows once, not in two groups.

## 2b. Known gaps at 10.0.0

- **MetalFX runtime** is unverified on Apple hardware: the host has no Metal device, and the
  full game crate cannot be checked for `aarch64-apple-ios` here (`libmimalloc-sys` needs
  `xcrun` and the iPhoneOS SDK). The iOS CI job is the build check; a physical iPad is the
  runtime check.
- **Temporal upscaling** and **MetalFX frame interpolation** stay off: the renderer writes no
  per-pixel motion vectors, and iOS's present loop cannot safely show an interpolated frame.
  The reasons are in `metalfx::TEMPORAL_MISSING` and `metalfx::FRAME_INTERPOLATOR_MISSING`.
- **Discord Rich Presence** is not published without the Discord Social SDK (see above).
- **Mellow v3.5** is not confirmed fixed.
- **No FPS promise**: 60/120 are caps and targets, not measured results for a given iPad,
  render distance and pack.

## 3. Validation in this environment

- Rust: `cargo fmt --all --check`; `cargo test -p horizon-client-render --lib` — 2,325
  passed, 0 failed, 69 ignored; `cargo test -p horizon-client --lib` — 1,423 passed,
  0 failed, 636 ignored (after installing `libudev-dev` and `libasound2-dev`). Linux host,
  Rust 1.95, debug profile.
- `cargo clippy -p horizon-client-render --all-targets --no-deps -- -D warnings` passes.
  Whole-workspace `-D warnings` still trips pre-existing lints in `horizon-world` and
  `horizon-client` that this change does not touch (the newer toolchain flags patterns
  the pinned MSRV cannot rewrite).
- Apple target: a probe crate that includes the real `gfx/metalfx.rs` and `apple.rs` and
  depends on `objc2-metal-fx` 0.3.2 and `wgpu` 30 passes `cargo check --target
  aarch64-apple-ios` and `cargo clippy --target aarch64-apple-ios -- -D warnings`; this
  caught and fixed a wrapper type error and two warnings in the Apple-only code. The full
  game crate cannot be checked here because `libmimalloc-sys` needs `xcrun` and the
  iPhoneOS SDK. Linking and runtime remain unvalidated.
- Swift/iOS: Swift 6.0.3 (Debian) parses every `ios/Horizon` and `ios/Tests` source and
  compiled and ran the Foundation-only harnesses: local account, frame rate, optimisation
  plan, performance analysis, Nearby policy, Discord OAuth and Discord activity — all
  passed. There is no Xcode, Apple SDK, UIKit or Metal here, so the app target's
  type-check and link and the MetalFX runtime still need a Mac or device; the non-Apple
  fallback is compiled and tested.
- `ios/project.yml` (version 10.0.0, build 20, bundle `dev.neosay.horizon`) and the two
  iOS JSON files parse here. The iOS workflow builds on a macOS 26 runner for `ios-port`,
  `ios-v*` tags and pull requests into `ios-port`, `izon/**` or `openhands/**`; this branch
  (`feature/v3.0.0-enhancements`) is not in that list, so it needs a manual workflow run or
  a pull request from a matching branch before its Swift and MetalFX link are built in CI.
- Not validated: physical iPhone/iPad MetalFX output, temporal or frame-interpolation
  availability, frame pacing, latency, thermal behaviour, and the Mellow v3.5 black
  polygon (no pack assets here). These need a device run with `HORIZON_PACK_DIAG=1`.
