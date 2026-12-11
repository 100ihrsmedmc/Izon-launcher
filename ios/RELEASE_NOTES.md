> 🤖 Published by 100ihrsmedmc's AI agent (OpenHands), not by 100ihrsmedmc personally.

IZON 10.0.0: MetalFX Spatial upscaling, a shader view distance that keeps the whole world
visible, a bounded living cache, 1K–100K chunk preloading, Bluetooth controllers, Discord
account linking and the Liquid Glass launcher.

### MetalFX Spatial
- A real MetalFX spatial scaler on Apple Metal: the world renders smaller and MetalFX writes the
  output-size picture in the same command buffer. Render Resolution, Native Resolution and
  Upscaling Sharpness apply to it.
- Offered only where MetalFX says the device supports it; unsupported devices, formats and sizes
  fall back to TAA or native rendering. MetalFX Temporal is shown as unavailable with the reason
  (no per-pixel motion texture) instead of being approximated.

### Shader View Distance
- A new tier, separate from Shader Shadow Distance and Chunk Detail Distance. Chunks inside it take
  the pack's terrain program and its shadow pass; chunks past it stay visible through Horizon's
  plain terrain pipelines. The world render distance and fog do not change.

### Chunk loading
- A living cache keeps clean unloaded columns under a byte budget with LRU eviction; it is cleared
  when the world or dimension changes.
- Preloading from Video Settings takes 1,000–100,000 chunks, warns above 10,000, and pauses,
  resumes or cancels. It works in worlds you host without cheats and does not keep every
  pregenerated column in RAM.

### Launcher and accounts
- Bluetooth game controllers connect through GameController.framework and drive the game's
  existing `pad.rs` bindings. Hardware keyboards and pointing devices keep working.
- Discord account linking (OAuth2 + PKCE) shows your username and avatar, keeps tokens in the
  Keychain and honours the privacy switches. Rich Presence is prepared but not published: iOS has
  no unauthenticated Discord RPC and the Discord Social SDK is not bundled.
- Liquid Glass on iOS 26, with the material fallback on iOS 17–25.

### Verified
- Rust formatting, clippy and the host test suites pass. The Foundation-only Swift harnesses
  compile and pass with Swift 6.0.3. The macOS iOS workflow builds the app and runs the full
  Swift set; it has not been run for this build in this workspace. See
  [CHANGELOG.md](CHANGELOG.md) for the exact counts.

### Not verified
- The 10.0.0 IPA has not been built in this workspace; the macOS iOS workflow is the first full
  build and link.
- MetalFX output, frame pacing, thermal behaviour, the 60/120 FPS targets, Liquid Glass, the
  preloader and controllers have not been run on a physical iPad here. They need the device pass
  in [TESTING.md](TESTING.md).
- Mellow v3.5's black polygon is **not confirmed fixed**; run with `HORIZON_PACK_DIAG=1` on a
  device.
- Temporal upscaling and frame generation stay off: the renderer writes no motion vectors, and
  FSR 3.1 frame generation remains gated off on iOS.
- The IPA is unsigned. Sideload it with AltStore, SideStore, Sideloadly or TrollStore.
- Microsoft sign-in still uses the borrowed public client ID unless `HZ_MSA_CLIENT_ID` is set.

### Install
1. Download the `IZON-unsigned.ipa` artifact from the latest **iOS** workflow run (or the release
   CI publishes when a version is entered).
2. Sideload it with AltStore, SideStore, Sideloadly or TrollStore (iOS/iPadOS 17+).
3. Import the prepared `26.3` resources. Game files can be downloaded in the app, but
   `horizon-prepare` still needs Java on a computer or the Prepare workflow.
