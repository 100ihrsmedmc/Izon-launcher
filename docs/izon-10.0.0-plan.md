# IZON 10.0.0 — implementation checklist

> 🤖 Published by 100ihrsmedmc's AI agent (OpenHands), not by 100ihrsmedmc personally.

Status legend: `[x]` implemented and checked here; `[~]` implemented but only host-validated
(no Apple SDK/GPU in this environment); `[ ]` not implemented, with the reason beside it.

## 1. MetalFX

- [~] **Spatial upscaling, real path.** `crates/horizon-client-render/src/gfx/metalfx.rs`
  creates an `MTLFXSpatialScaler` with `objc2-metal-fx`, reads the world colour
  `MTLTexture` through `wgpu::Texture::as_hal`, sets its input content size and colour
  processing mode, and encodes the upscale in a separate encoder that has never used wgpu's
  own encoding API (wgpu 30 forbids mixing the two on one encoder). The world and MetalFX
  command buffers wait for the frame's single submission; the post pass then copies the
  output texture to the screen through the
  sharpening pass, so Upscaling Sharpness works with MetalFX too. Resolution Scale sets
  the output; Upscaling sets the internal render size (720p internal → 1080p output at
  Quality), and the row stays usable while MetalFX is on. Formats: BGRA8/RGBA8 and their
  sRGB variants (perceptual), and RGBA16Float (HDR mode). The input and output textures use
  the same pixel format; the wide SDR RGBA16Unorm frame is not offered because MetalFX has no
  documented spatial path for it and asking for one crashed on device. That frame keeps
  TAA/native instead.
  While MetalFX is active the renderer does not allocate TAA's two output-size history
  pictures (they would never be read); a scaler that fails at creation leaves MetalFX off
  for that frame and the next frame returns to TAA or native resolution.
- [~] **Capability detection and fallback.** `MTLFXSpatialScalerDescriptor.supportsDevice`
  and the OS availability check gate the path; unsupported formats/devices keep TAA or
  native. A scaler that cannot be created sets `metalfx_failed`, logs once and falls back
  for that frame; turning the switch off and on calls `retry_metalfx` so a transient
  failure does not disable the feature for the rest of the run.
- [~] **Expose output/internal/native.** `MetalFX Spatial` switch, `Render Resolution`
  read-only row (internal → output at the window's Resolution Scale), and a
  `Native Resolution` button that returns Resolution Scale to 100% and Upscaling to Native.
- [~] **Temporal upscaling, real path.** `gfx/metalfx.rs::TemporalScaler` creates an
  `MTLFXTemporalScaler` with `objc2-metal-fx` and feeds it four textures at the render size:
  the world colour, the world depth (`Depth32Float`, reversed), a per-pixel motion texture
  (`Rgba16Float`) and the output-size picture it writes. It is encoded like the spatial
  scaler (raw Metal in an encoder that never used wgpu, the frame's one submission), and the
  same copy/sharpen pass shows the result, so Upscaling Sharpness and Render Resolution
  apply. Motion comes from `gfx/world_motion.wgsl`: each pixel's world position is rebuilt
  through the camera's previous view-projection (`world_post::reprojection`), this frame's
  jitter is removed first, and a vector longer than half the frame (a cut, a bad depth)
  writes zero. Camera motion is exact; things that move on their own carry no motion of
  their own, the same limit TAA's history has. `Post::jitter` now gives the Halton jitter to
  TAA or the temporal scaler (never both), `Post::jitter_pixels` and `Post::reads_depth`
  feed MetalFX and the depth store, `reset` is set on the first frame, a camera cut, a
  baked-light change and a new scaler, and the scaler's `jitterOffset`, `motionVectorScale`
  and `depthReversed` follow MetalFX's conventions (normalized current→previous motion,
  scaled by the input size). Formats: the spatial scaler's colour list. A device or OS
  without the scaler (iOS 16 / macOS 13) keeps TAA/native and the row reads Unavailable;
  `metalFxTemporal` persists in the settings file, and the `MetalFX Temporal` switch turns
  TAA and `MetalFX Spatial` off, as each of those turns it off.
- [ ] **Frame generation / MetalFX frame interpolation.** Not enabled.
  `MTLFXFrameInterpolatorDescriptor.supportsDevice` is reported separately (iOS/macOS 26+)
  but the feature needs depth, motion, UI and a present loop that can insert a made frame.
  The motion texture temporal scaling now writes could feed it, but the FSR 3.1 present
  thread showed that a second presenter stalls iOS's CAMetalLayer; FSR 3.1 stays gated off
  on iOS and MetalFX interpolation is not switched on. The exact reason is
  `metalfx::FRAME_INTERPOLATOR_MISSING` and is logged at renderer start. Real rendered FPS
  and the generated share remain separate in the F3 line (`frame_generation_share`).

## 2. Rendering features

- [x] **Shader Render Distance is dual rendering.** A new `shaderViewDistance` setting
  (0 = Auto, shown as **Shader Render Distance**) splits pipelines, not the world: sections
  inside it take the pack's full terrain program and its shadow pass; sections past it stay
  visible and draw through Horizon's plain terrain pipelines. The world's render distance and
  fog are unchanged. `shaderRenderDistance` remains the separate **Shader Shadow Distance**
  (its UI label): it caps only the shadow pass, and both are independent of Chunk Detail
  Distance. The shadow map follows the shadow distance alone. The plain tier writes the
  world's colour and depth only, so the split runs only where that is the pack's whole
  picture (`PackPost::plain_tier_matches`): a pack whose programs read or write a g-buffer
  keeps every chunk on its own terrain program.
- [x] **Chunk Detail Distance / far-terrain LOD.** Existing `detail_distance` + LOD path
  preserved; `detail_distance` remains its own setting (not merged into shader distance).
- [x] **Living World Cache.** Bounded resident-chunk cache with a memory budget, LRU
  eviction, hit/miss/eviction counters, `take_near`, `invalidate` and `clear`; the budget
  comes from `horizon-threads` (`memory_budget`) or `HORIZON_LIVING_CACHE_MIB`. It holds
  only clean, unloaded columns: dirty edits, entities and block entities are excluded. The
  cache is swapped with the level and the dimension left behind is dropped, so a Nether
  portal never receives Overworld columns and parked dimensions do not multiply the byte
  budget; it is also cleared when the world closes. It is separate from the disk far-terrain
  summary cache.
- [~] **Apple optimizations.** Runtime capability path in `apple.rs` (feature/GPU family
  queries), generic fallback elsewhere; no chip-name assumptions.
- [x] **Preloaded chunks.** `/pregen`-backed preloading with 1,000–100,000 chunk target,
  warning above 10,000, pause/resume/cancel, and hosted-world-only behaviour.
- [~] **Input.** Hardware keyboards, pointing devices and cursor settings keep the game's own
  paths. `HardwareInput.swift` reads GameController.framework (Bluetooth controllers included)
  and sends the same control lines the touch layout uses, so `pad.rs` bindings apply. It names
  the pad's family (`pad family xbox|playstation|nintendo|auto`) for the right glyphs, asks
  the display link for up to 120 Hz, and scales stick look by the measured frame delta rather
  than an assumed 60 Hz; a quit releases held controls. The host cannot pair a controller; a
  physical-controller pass is still needed.
- [~] **Discord.** OAuth2 linking (PKCE, no client secret, `identify` scope), profile display,
  privacy switches and Keychain token storage are implemented and covered by Swift tests. The
  game reports the local player's mode through `hz_swift_game_mode`; the activity carries
  version, the mode (Survival, Creative, …), the world/server name when allowed, and the
  session start. Rich Presence is still only an activity model behind a publisher seam: iOS
  has no unauthenticated Discord RPC, and the Discord Social SDK is not bundled, so nothing is
  published. The UI says so instead of claiming a status. Microsoft auth is untouched.
- [~] **Shader/resource compatibility.** Loader validation and fallback are retained. The
  black-polygon shader fix from PR #12 remains the reference. **Mellow v3.5 candidate fix**:
  its `gbuffers_skybasic` hides the vanilla disc (`gl_Position = vec4(-1)`) and writes
  transparent black; Horizon no longer adds its own enclosing sky cube for a pack that has
  that program, matching Iris's disc-only geometry. The probe's report is reproduced in
  `ios/TESTING.md`; whether the black horizon is gone still needs a Metal device with
  `HORIZON_PACK_DIAG=1`.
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
- **Temporal upscaling** is implemented and host-validated, but no Apple GPU has run it:
  motion-vector accuracy, the jitter sign MetalFX expects and the scaler's output quality
  are unverified until a device run. **MetalFX frame interpolation** stays off: iOS's
  present loop cannot safely show an interpolated frame
  (`metalfx::FRAME_INTERPOLATOR_MISSING`).
- **Discord Rich Presence** is not published without the Discord Social SDK (see above).
- **Mellow v3.5** has a targeted sky-geometry fix, but it is not confirmed on a device.
- **No FPS promise**: 60/120 are caps and targets, not measured results for a given iPad,
  render distance and pack.

## 3. Validation in this environment

- Rust: `cargo fmt --all --check`; `cargo test -p horizon-client-render --lib` — 2,327
  passed, 0 failed, 69 ignored (including `world_motion.wgsl`'s naga validation and MSL
  translation, since the motion pass only runs on Metal); `cargo test -p horizon-client
  --lib` — 1,423 passed, 0 failed, 636 ignored (after installing `libudev-dev` and
  `libasound2-dev`). Linux host, Rust 1.100.1, debug profile.
- `cargo test -p horizon-client-lib --lib` — 2,806 passed, 1 failed, 96 ignored. The failure is
  `no_resources::tests::without_a_hook_it_names_no_site_and_opens_no_page`, which needs the
  prepared `.local/horizon-client/26.3` resources that are absent in this workspace; it is a
  baseline environment failure, not a change in this branch.
- Python: `python3 -m unittest discover -s tests` — 1,026 tests, 0 failures, 11 skipped.
  The two upstream README checks skip on this fork because its README is the IZON launcher
  page, not Horizon's project-status/harness table.
- `cargo clippy --workspace --all-targets --exclude horizon-ios -- -D warnings` passes
  (on Linux `horizon-ios` only builds for the iOS target, so it is excluded as before).
- Apple target: a probe crate that includes the real `gfx/metalfx.rs` and `apple.rs` and
  depends on `objc2-metal-fx` 0.3.2 and `wgpu` 30 passes `cargo check --target
  aarch64-apple-ios` and `cargo clippy --target aarch64-apple-ios -- -D warnings`; this
  caught and fixed a wrapper type error and two warnings in the Apple-only code. The full
  game crate cannot be checked here because `libmimalloc-sys` needs `xcrun` and the
  iPhoneOS SDK; a direct `cargo check -p horizon-client-render --target aarch64-apple-ios`
  also stops in `cc-rs` for the missing `xcrun`/`clang`, so the probe is the substitute.
  Linking and runtime remain unvalidated.
- Swift/iOS: Swift 6.0.3 (Debian) parses every `ios/Horizon` and `ios/Tests` source and
  compiled and ran all 12 Foundation-only harnesses: local account, frame rate, launcher
  preferences, optimisation plan, performance analysis, Nearby policy, Prepare service,
  registry, Microsoft sign-in, game files, Discord OAuth and Discord activity — all passed.
  On Linux the game-files harness uses a SHA-1 stand-in for CryptoKit and small
  `autoreleasepool`/`String(localized:)` shims; `PrepareService.swift` imports
  `FoundationNetworking` there. There is no Xcode, Apple SDK, UIKit or Metal here, so the
  app target's type-check and link and the MetalFX runtime still need a Mac or device; the
  non-Apple fallback is compiled and tested.
- `ios/project.yml` (version 10.0.0, build 20, bundle `dev.neosay.horizon`) and the two
  iOS JSON files parse here. The iOS workflow builds on a macOS 26 runner for `ios-port`,
  `ios-v*` tags and pull requests into `ios-port`, `izon/**` or `openhands/**`; this branch
  (`feature/v3.0.0-enhancements`) is not in that list, so it needs a manual workflow run or
  a pull request from a matching branch before its Swift and MetalFX link are built in CI.
- Not validated: physical iPhone/iPad MetalFX spatial and temporal output, temporal
  availability and its motion-vector/jitter conventions on hardware, frame-interpolation
  availability, frame pacing, latency, thermal behaviour, and the Mellow v3.5 black polygon
  (no pack assets here). These need a device run with `HORIZON_PACK_DIAG=1`.
