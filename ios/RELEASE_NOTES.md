> 🤖 Published by 100ihrsmedmc's AI agent (OpenHands), not by 100ihrsmedmc personally.

IZON 10.0.4 adds MetalFX Temporal upscaling: the world renders smaller and Apple's temporal
scaler rebuilds it with the previous frame, using a per-pixel motion texture the renderer now
writes from its depth. It keeps every 10.0.0 feature (shader view distance, the living cache,
1K–100K chunk preloading, Bluetooth controllers, Discord account linking, the Liquid Glass
launcher) and the MetalFX submission fixes from 10.0.1–10.0.3.

### New in 10.0.4
- **MetalFX Temporal upscaling.** The temporal scaler needs three inputs besides the colour:
  depth, a per-pixel motion texture and the frame's jitter. `gfx/world_motion.wgsl` rebuilds
  each pixel's world position from the depth through the camera's previous
  view-projection, removes this frame's jitter and writes normalized current-to-previous
  motion; a vector longer than half the frame (a cut, a bad depth) writes zero. The scaler
  is made per size, encoded in a raw-Metal encoder exactly as the spatial one is, and its
  output goes through the same copy/sharpen pass, so **Upscaling Sharpness** and
  **Render Resolution** apply. Camera motion is exact; things that move on their own carry
  no motion of their own, the same limit TAA's history has.
- **`MetalFX Temporal` switch** beside `MetalFX Spatial` in the MetalFX group, saved as
  `metalFxTemporal`. Each switch turns the other and TAA off, and turning one off hands the
  chosen ratio back to TAA. The row reads **Unavailable** on a device or OS without the
  scaler (iOS 16 / macOS 13 and newer), with the reason in the log at renderer start.
- The world depth is now kept when a temporal scaler reads it, and a new scaler, a camera
  cut, a baked-light change or the first frame resets the scaler's history.
- Auto-Tune sets the upscaling ratio but no longer turns TAA on over a MetalFX scaler.

### Fixed in 10.0.4
- **A small Shader Render Distance no longer breaks the picture.** Past the line, sections
  drew through Horizon's plain terrain pipelines, which write the world's colour and depth
  only. A pack with a g-buffer reads the rest of its picture from colortex1 and up, so those
  sections were shaded from the clear values there: sky, a huge sun or a lit mess where the
  terrain should be. The split now runs only where the pack's programs read and write
  nothing but the world's colour; a g-buffer pack keeps every chunk on its own terrain
  program. The far sections also draw with the plain per-section pipelines instead of the
  flat page ones, whose pages hold the near tier.
- **Shader Render Distance no longer rewrites the pack's `shadowDistance`.** It was folded
  into the shadow reach, so a 1-chunk value baked `shadowDistance = 16` into every shader a
  pack has, shrinking the sky, clouds and fog that packs derive from that constant as well as
  the map. The shadow map follows Shader Shadow Distance alone again.

### Fixed in 10.0.3
- **MetalFX Spatial no longer panics with `StagingBelt staging buffer is still mapped`.**
  The world and MetalFX command buffers are kept until the rest of the frame is recorded and
  submitted together with the show/HUD encoder in one `Queue::submit`. MetalFX frames use the
  in-place submit path, so no mid-frame submit reaches the staging belt.

### Fixed in 10.0.2
- **MetalFX Spatial no longer panics with `Mixing the wgpu encoding API with the raw encoding
  API is not permitted`.** The world's commands are submitted first, MetalFX encodes into a
  fresh encoder that has never used the wgpu API, and the show pass plus the HUD continue in
  another fresh encoder. The scaler's required texture usage is logged and checked before it
  encodes.

### Fixed in 10.0.1
- **MetalFX Spatial no longer crashes when it is turned on.** The output texture was created
  as `Rgba8Unorm` while the world colour was `Bgra8Unorm`, so the scaler descriptor and the
  texture disagreed and MetalFX aborted inside `encodeToCommandBuffer`. The output now uses
  the world's own pixel format and render-target usage, and the scaler's required texture
  usage is checked before encoding.
- `Rgba16Unorm` (the wide SDR frame) is no longer offered to MetalFX: it has no documented
  spatial path. That frame keeps TAA/native. sRGB 8-bit formats are recognised.
- A mismatched or too-small descriptor is refused before `newSpatialScalerWithDevice`, so a
  bad format falls back instead of reaching the encoder.

### MetalFX
- Real spatial and temporal scalers on Apple Metal: the world renders smaller and MetalFX
  writes the output-size picture in a command buffer submitted with the frame. Render
  Resolution, Native Resolution and Upscaling Sharpness apply to both.
- Offered only where MetalFX says the device supports it; unsupported devices, formats and
  sizes fall back to TAA or native rendering. While a MetalFX scaler is active, TAA's two
  output-size history pictures are not allocated. If a scaler cannot be created, that frame
  uses Horizon's copy path and the next frame returns to TAA or native resolution.

### Shader View Distance
- A new tier, separate from Shader Shadow Distance and Chunk Detail Distance. Chunks inside it take
  the pack's terrain program and its shadow pass; chunks past it stay visible through Horizon's
  plain terrain pipelines. The world render distance and fog do not change.

### Chunk loading
- A living cache keeps clean unloaded columns under a byte budget with LRU eviction. The cache
  is swapped with the level and the dimension left behind is dropped, so a Nether portal never
  receives Overworld columns and parked dimensions do not multiply the budget; the world close
  clears it too.
- Preloading from Video Settings takes 1,000–100,000 chunks, warns above 10,000, and pauses,
  resumes or cancels. It works in worlds you host without cheats and does not keep every
  pregenerated column in RAM.

### Launcher and accounts
- Bluetooth game controllers connect through GameController.framework and drive the game's
  existing `pad.rs` bindings, with the right glyph family; the display link runs up to 120 Hz and
  stick look follows the measured frame delta. A quit releases held controls. Hardware keyboards
  and pointing devices keep working.
- Discord account linking (OAuth2 + PKCE) shows your username and avatar, keeps tokens in the
  Keychain and honours the privacy switches. The game reports its mode, and the activity carries
  it with the version and session time. Rich Presence is prepared but not published: iOS has no
  unauthenticated Discord RPC and the Discord Social SDK is not bundled.
- Liquid Glass on iOS 26, with the material fallback on iOS 17–25.

### Verified
- Rust formatting and clippy pass on the workspace (`horizon-ios` is excluded on Linux because
  it only builds for the iOS target), and the host suites pass: 2,331 render-crate tests and
  1,423 client tests, 0 failures. The shader view distance split is covered by tests for the
  plain-tier rule (a pack whose picture is the world's colour takes it; one that reads or
  writes a g-buffer keeps every section on its own program) and for the shadow reach, and the
  new motion shader is validated with naga and translated to MSL in a host test, because the
  motion pass only runs on Metal.
- The Apple-only code, including the temporal scaler, type-checks for `aarch64-apple-ios` in a
  probe crate that includes the real `gfx/metalfx.rs`; the full game crate cannot be checked
  here because `libmimalloc-sys` needs `xcrun` and the iPhoneOS SDK. The macOS iOS workflow
  builds and packages the IPA; its run for this commit is the build check.

### Not verified
- MetalFX output has not been run on a physical iPad here. For temporal upscaling that means
  the motion-vector accuracy, the jitter offset's sign and the scaler's picture quality are
  unconfirmed: turn **MetalFX Temporal** on, look for ghosting behind the camera and at
  silhouettes, and record the internal/output sizes from the log. Frame pacing, thermal
  behaviour, the 60/120 FPS targets, Liquid Glass, the preloader and controllers also need the
  device pass in [TESTING.md](TESTING.md).
- Mellow v3.5 has a targeted fix: its `gbuffers_skybasic` hides the vanilla disc and writes
  transparent black, so Horizon no longer adds its own enclosing cube for a pack that has that
  program. The black horizon is **not confirmed gone** without a device; run with
  `HORIZON_PACK_DIAG=1`.
- The Shader Render Distance fix is host-tested only. On a device, set Shader Render Distance
  to 1 with a g-buffer pack (Mellow, Complementary, BSL): the world should draw whole, with
  the pack's sky, sun and fog unchanged (TESTING 3.11). With a pack that keeps no g-buffer,
  chunks past 1 should stay visible on Horizon's plain path (TESTING 9.6, 9.7).
- MetalFX frame interpolation stays off: iOS's present loop cannot safely show an interpolated
  frame, and FSR 3.1 frame generation remains gated off on iOS.
- The IPA is unsigned. Sideload it with AltStore, SideStore, Sideloadly or TrollStore.
- Microsoft sign-in still uses the borrowed public client ID unless `HZ_MSA_CLIENT_ID` is set.

### Install
1. Download `IZON-10.0.4.ipa` from this release (or use the `altstore.json` source beside it).
2. Sideload it with AltStore, SideStore, Sideloadly or TrollStore (iOS/iPadOS 17+). The IPA is
   unsigned.
3. Import the prepared `26.3` resources. Game files can be downloaded in the app, but
   `horizon-prepare` still needs Java on a computer or the Prepare workflow.
