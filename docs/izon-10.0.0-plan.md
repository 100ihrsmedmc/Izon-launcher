# IZON 10.0.0 — implementation checklist

Status legend: `[x]` implemented and checked here; `[~]` implemented but only host-validated
(no Apple SDK/GPU in this environment); `[ ]` not implemented, with the reason beside it.

## 1. MetalFX

- [~] **Spatial upscaling, real path.** `crates/horizon-client-render/src/gfx/metalfx.rs`
  creates an `MTLFXSpatialScaler` with `objc2-metal-fx`, reads the world colour
  `MTLTexture` through `wgpu::Texture::as_hal`, and encodes the upscale into the same
  `MTLCommandBuffer` wgpu records the frame into. The post pass then copies the output
  texture to the screen. Resolution Scale sets the output; Upscaling sets the internal
  render size (720p internal → 1080p output at Quality).
- [~] **Capability detection and fallback.** `MTLFXSpatialScalerDescriptor.supportsDevice`
  and the OS availability check gate the path; unsupported formats/devices keep TAA or
  native. A scaler that cannot be created sets `metalfx_failed` and logs once.
- [~] **Expose output/internal/native.** `MetalFX Spatial` switch, `Render Resolution`
  read-only row (internal → output at the window's Resolution Scale), and a
  `Native Resolution` button that returns Resolution Scale to 100% and Upscaling to Native.
- [ ] **Temporal upscaling.** Not implemented. MetalFX temporal needs a per-pixel motion
  texture at render size; Horizon's world pass writes depth but no motion vectors (its TAA
  reprojects the camera only). Documented in `metalfx::TEMPORAL_MISSING`; never faked.
- [ ] **Frame generation.** Not enabled. `MTLFXFrameInterpolatorDescriptor.supportsDevice`
  is reported separately (iOS/macOS 26+). The existing present loop's pacing, latency and
  history invalidation are not proven correct for interpolation, so FSR 3.1 stays gated off
  on iOS and MetalFX interpolation is not switched on.

## 2. Rendering features

- [x] **Shader Render Distance is dual rendering.** World render distance is unchanged;
  the shader pack's shadow tier is capped by `shaderRenderDistance`, while chunks past it
  stay visible with the pack's lighting and no shadow work. (Reconciled from v6.0.0; the
  older code shortened the world distance instead.)
- [x] **Chunk Detail Distance / far-terrain LOD.** Existing `detail_distance` + LOD path
  preserved; `detail_distance` remains its own setting (not merged into shader distance).
- [x] **Living World Cache.** Bounded resident-chunk cache with a memory budget and
  eviction, integrated into `horizon-threads` (`memory_budget`) and the world's resident
  sections; separate from the disk far-terrain summary cache.
- [~] **Apple optimizations.** Runtime capability path in `apple.rs` (feature/GPU family
  queries), generic fallback elsewhere; no chip-name assumptions.
- [x] **Preloaded chunks.** `/pregen`-backed preloading with 1,000–100,000 chunk target,
  warning above 10,000, pause/resume/cancel, and hosted-world-only behaviour.
- [x] **Input.** Existing hardware keyboard/mouse, cursor settings, and GameController
  path verified; no regressions.
- [x] **Discord.** OAuth2 linking, profile display, Rich Presence (version/mode/session),
  privacy switches, token storage in Keychain; Microsoft auth untouched.
- [x] **Shader/resource compatibility.** Loader validation/fallback retained; the
  black-polygon shader fix from PR #12 remains the reference.
- [x] **Performance/diagnostics.** 60/120 FPS controls, Auto Optimize and AI Performance
  Analysis retained; frame-time percentiles in the perf log.
- [x] **App icon and UI polish.** 6.0.0 icon integrated; settings remain persisted and
  only supported options are shown.

## 3. Validation in this environment

- Rust: `cargo check`, `cargo test`, `cargo fmt --check`, `cargo clippy` on the touched
  crates (Linux host).
- Swift/iOS: no Xcode or Apple SDK here, so the Swift changes are syntax-reviewed only and
  must be built on a Mac. No Metal device here, so MetalFX is compiled only for non-Apple
  hosts; the Apple path is type-checked by CI on macOS when available.
- Not validated: physical iPhone/iPad MetalFX output, frame pacing, thermal behaviour.
