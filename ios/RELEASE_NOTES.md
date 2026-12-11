> 🤖 Published by 100ihrsmedmc's AI agent (OpenHands), not by 100ihrsmedmc personally.

IZON 10.0.3 fixes the MetalFX submission crash that followed 10.0.2: submitting the world
mid-frame hit wgpu's staging belt. It keeps the 10.0.0 features: a shader view distance that
keeps the whole world visible, a bounded living cache, 1K–100K chunk preloading, Bluetooth
controllers, Discord account linking and the Liquid Glass launcher.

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

### MetalFX Spatial
- A real MetalFX spatial scaler on Apple Metal: the world renders smaller and MetalFX writes the
  output-size picture in the same command buffer. Render Resolution, Native Resolution and
  Upscaling Sharpness apply to it.
- Offered only where MetalFX says the device supports it; unsupported devices, formats and sizes
  fall back to TAA or native rendering. MetalFX Temporal is shown as unavailable with the reason
  (no per-pixel motion texture) instead of being approximated.
- While MetalFX is active, TAA's two output-size history pictures are not allocated. If a scaler
  cannot be created, that frame uses Horizon's copy path and the next frame returns to TAA or
  native resolution.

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
- The macOS iOS workflow built, linked and packaged this release from commit `22552ed`
  ([run 48875354930](https://github.com/100ihrsmedmc/Izon-launcher/actions/runs/48875354930)).
  Every workflow step passed, including the Swift harnesses, the Rust game library, the Xcode
  project, the unsigned app and the IPA.
- The downloaded IPA passed a zip integrity check and its app bundle reports version `10.0.2`
  (build `22`), minimum iOS 17.0, bundle id `dev.neosay.horizon`. SHA-256:
  `9ec88c7ae4b94a589fa2aa0e9e449fffb644109d4acf6659feacb1b8278a1684`.
- Rust formatting, clippy and the host test suites pass. The Foundation-only Swift harnesses
  compile and pass with Swift 6.0.3. See [CHANGELOG.md](CHANGELOG.md) for the exact counts.
- This build has no built-in Horizon registry mods: the private registry clone available to CI
  carried only compiled Python scripts, so the workflow used its no-registry fallback. Content
  mods, resource packs and shaders can still be installed from the Mods page.

### Not verified
- The MetalFX crash fix compiles and links, but MetalFX output itself has not been run on a
  physical iPad here: confirm that turning MetalFX Spatial on no longer exits the app, then
  record the internal/output sizes. Frame pacing, thermal behaviour, the 60/120 FPS targets,
  Liquid Glass, the preloader and controllers also need the device pass in
  [TESTING.md](TESTING.md).
- Mellow v3.5 has a targeted fix: its `gbuffers_skybasic` hides the vanilla disc and writes
  transparent black, so Horizon no longer adds its own enclosing cube for a pack that has that
  program. The black horizon is **not confirmed gone** without a device; run with
  `HORIZON_PACK_DIAG=1`.
- Temporal upscaling and frame generation stay off: the renderer writes no motion vectors, and
  FSR 3.1 frame generation remains gated off on iOS.
- The IPA is unsigned. Sideload it with AltStore, SideStore, Sideloadly or TrollStore.
- Microsoft sign-in still uses the borrowed public client ID unless `HZ_MSA_CLIENT_ID` is set.

### Install
1. Download `IZON-10.0.2.ipa` from this release (or use the `altstore.json` source beside it).
2. Sideload it with AltStore, SideStore, Sideloadly or TrollStore (iOS/iPadOS 17+). The IPA is
   unsigned.
3. Import the prepared `26.3` resources. Game files can be downloaded in the app, but
   `horizon-prepare` still needs Java on a computer or the Prepare workflow.
