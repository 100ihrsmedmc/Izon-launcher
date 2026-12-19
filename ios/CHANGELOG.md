# Horizon iOS: changelog

> 🤖 Published by 100ihrsmedmc's AI agent (OpenHands), not by 100ihrsmedmc personally.

Source for AltStore / SideStore: `https://github.com/neosay-dev/horizon-ios/releases/latest/download/altstore.json`

## 11.0.0 (unreleased)

### Added
- **HDR output on iOS.** The game presents EDR through an scRGB layer
  (`Rgba16Float`, extended linear sRGB) instead of the HDR10 one that stopped the app
  in 0.1.0, and reads the screen's EDR headroom from `UIScreen` on the main thread, so
  Auto follows potential headroom above 1 as macOS does. The HDR page, its calibration
  and the HDR screenshot work as on the desktop. `UIScreen` reports no absolute nits, so
  Auto keeps 203/1000 nits until the player calibrates.

## 10.0.4 (2026-12-12)

### Added
- **MetalFX Temporal upscaling.** The temporal scaler now has the three things it needs
  besides the colour: the world's depth, a per-pixel motion texture and the frame's jitter.
  `gfx/world_motion.wgsl` rebuilds each pixel's world position from the depth through the
  camera's previous view-projection and writes normalized current-to-previous motion; a
  vector longer than half the frame (a cut, a bad depth) writes zero. The scaler is created
  per size, encoded in a raw-Metal encoder as the spatial one is, and its output goes
  through the same copy/sharpen pass, so Upscaling Sharpness and Render Resolution apply.
  Camera motion is exact; things that move on their own carry no motion of their own, the
  same limit TAA's history has.
- **`MetalFX Temporal` switch** beside `MetalFX Spatial` in the MetalFX group, with
  `metalFxTemporal` persisted in the settings file. Each switch turns the other and TAA off;
  the row reads Unavailable on a device or OS without the scaler (iOS 16 / macOS 13), with
  the reason logged at renderer start.
- The world depth is kept for the motion pass (`Post::reads_depth`), and a new scaler, a
  camera cut, a baked-light change or the first frame resets the scaler's history.

### Changed
- Auto-Tune no longer turns TAA on over a MetalFX scaler: it sets the ratio and leaves the
  player's chosen upscaler alone.
- `world_motion.wgsl` validates and translates to MSL in a host test, since the motion pass
  only runs on Metal.

### Fixed
- **A small Shader Render Distance broke the picture.** Past the line, sections drew through
  Horizon's plain terrain pipelines, which write the world's colour and depth only. A pack
  with a g-buffer reads the rest of its picture from colortex1 and up, so those sections were
  shaded from the clear values there: sky, a huge sun or a lit mess where the terrain should
  be. The split now runs only where the pack's programs read and write nothing but the
  world's colour (`PackPost::plain_tier_matches`); a g-buffer pack keeps every chunk on its
  own terrain program. The far sections also draw with the plain per-section pipelines
  instead of the flat page ones, whose pages hold the near tier.
- **Shader Render Distance no longer rewrites the pack's `shadowDistance`.** It was folded
  into the shadow reach, so a 1-chunk value baked `shadowDistance = 16` into every shader a
  pack has, shrinking the sky, clouds and fog that packs derive from that constant as well as
  the map. The shadow map follows Shader Shadow Distance alone again.

## 10.0.3 (2026-12-11)

### Fixed
- **MetalFX Spatial hit wgpu's staging belt.** 10.0.2 submitted the world and MetalFX in
  `Post::finish`, before the rest of the frame had been recorded, so wgpu rejected the submit
  because an internal staging buffer was still mapped. The world and MetalFX command buffers
  are now kept and submitted together with the show/HUD encoder in the frame's one submission.
  MetalFX frames use the in-place submit path; other frames keep the submit thread.

## 10.0.2 (2026-12-11)

### Fixed
- **MetalFX Spatial still crashed after 10.0.1, in wgpu's encoder guard.** wgpu 30 refuses
  to mix its own encoding API with the raw HAL API on one command encoder, and Horizon had
  already recorded the world with the wgpu API before MetalFX encoded into that encoder. The
  world's commands are now submitted first, MetalFX encodes in an encoder that has never seen
  a wgpu pass, and the show pass plus the HUD continue in a fresh encoder. This removes the
  `Mixing the wgpu encoding API with the raw encoding API is not permitted` panic from
  `encodeToCommandBuffer`.

## 10.0.1 (2026-12-11)

### Fixed
- **MetalFX Spatial crashed when it was turned on.** The output texture was created as
  `Rgba8Unorm` while the world colour was `Bgra8Unorm`, so the scaler descriptor and the
  texture disagreed; MetalFX aborted inside `encodeToCommandBuffer` instead of returning nil.
  The output now uses the world's own pixel format and render-target usage, matching Apple's
  spatial-scaler contract. `Rgba16Unorm` (the wide SDR frame) is no longer offered to MetalFX
  because it has no documented spatial path; that frame stays on TAA/native. sRGB 8-bit
  formats are recognised too.
- A mismatched or too-small MetalFX descriptor is refused before `newSpatialScalerWithDevice`,
  so a bad format falls back instead of reaching the encoder.

## 10.0.0 (2026-12-11)

### Added
- **MetalFX Spatial upscaling**, a real path on Apple Metal: an `MTLFXSpatialScaler` reads the
  world colour texture through wgpu's Metal HAL and encodes into the same command buffer. It is
  offered only where `MTLFXSpatialScalerDescriptor.supportsDevice` and the OS availability check
  agree; unsupported devices, formats and sizes keep TAA or native rendering. Render Resolution,
  Native Resolution and Upscaling Sharpness apply to it. MetalFX Temporal is shown as
  unavailable with the reason (no per-pixel motion texture); it is not faked.
- **Shader View Distance** (0 = Auto), separate from Shader Shadow Distance and Chunk Detail
  Distance. Sections inside the tier take the pack's terrain program and its shadow pass; sections
  past it stay visible through Horizon's plain terrain pipelines. The world render distance and
  fog are unchanged.
- **Living World Cache**: clean unloaded columns stay resident in a byte-budgeted LRU cache
  (`HORIZON_LIVING_CACHE_MIB` overrides the budget), with eviction, hit/miss/eviction counters,
  a cache swapped with the level, the dimension left behind dropped, and a clear when the world
  closes.
- **Chunk preloading** from Video Settings: 1,000–100,000 chunks, a warning above 10,000,
  pause/resume/cancel, and a hosted-world-only rule. It runs without cheats and never keeps every
  pregenerated column in RAM.
- **Hardware input**: Bluetooth game controllers through GameController.framework feed the game's
  existing `pad.rs` bindings; hardware keyboards and pointing devices keep working.
- **Discord account linking**: OAuth2 with PKCE, profile (username/avatar), privacy switches and
  Keychain tokens. The game reports its mode through `hz_swift_game_mode`; the local activity
  carries the version, that mode and the session start behind a publisher seam; iOS has no
  unauthenticated Discord RPC, so nothing is published without the Discord Social SDK.
- **Apple capability detection** and safe fallbacks in `apple.rs`, plus the Liquid Glass launcher
  with its iOS 17 material fallback.

### Fixed
- The Quality page no longer shows Render Resolution and MetalFX Temporal twice when the device
  offers MetalFX: the read-only rows live only in the MetalFX group.
- MetalFX no longer allocates TAA's two output-size history pictures while it is active, and a
  scaler that fails at creation falls back on the next frame.
- A shader pack with `gbuffers_skybasic` gets vanilla's sky disc without Horizon's enclosing cube,
  matching Iris. Mellow v3.5 hides that disc and painted its transparent black over the cube; the
  change targets that black horizon, but is not yet confirmed on a device.
- Game controller look uses the measured display-link delta, so a 120 Hz ProMotion screen turns at
  the same speed as a 60 Hz one; the pad's family is sent for the right glyphs, and leaving play
  releases held controls.

### Not verified
- MetalFX output, frame pacing, thermal behaviour, the 60/120 FPS targets and Liquid Glass have not
  been run on a physical iPad in this environment; CI builds and unit-tests the host paths.
- Mellow v3.5's black polygon has a targeted sky-geometry fix (see Fixed); it is **not confirmed
  gone** without a device run with `HORIZON_PACK_DIAG=1`.
- Temporal upscaling and frame generation remain off: the renderer writes no motion vectors, and
  FSR 3.1 frame generation stays gated off on iOS.

## 6.0.0 (2026-12-05)

### Added
- The app icon is the supplied blue Z/arrow artwork, cropped to the artwork's own square and
  resized to the 1024 px asset iOS masks; the MediaFire canvas padding is gone.
- [docs/ios-devices.md](../docs/ios-devices.md): device families that meet the iOS 17 floor, the
  headroom-to-render-distance ceiling, recommended settings and a measurement plan. There is no
  device-wide fps promise.
- Full Performance, Performance and Balanced now set Shader Shadow Distance to 4, 8 and 12
  chunks. Quality and Ultra keep the pack's own `shadowDistance`. The world render distance is
  unchanged.

### Fixed
- Chunk preloading no longer stays on one number until the player pauses and resumes it. A
  missing chunk is queued again, and an unlit loaded chunk is always left in `dirty_light`; the
  stall path runs after 15 s instead of 30 s and logs how many columns it queued. This is the
  same fresh generation scan that pause/resume forced by hand.
- Shader Shadow Distance is independent of the pack's environment expressions: a pack's
  `g.renderDistance`/`c.viewDistance` now receives the world's render distance, not the shadow
  tier. The shadow pass and the pack's `shadowDistance` still cap at the tier; regular chunks
  past it keep the pack's terrain program and lighting. Optional far LOD tiles remain on the
  plain pipelines (the known exception).
- `ios/TESTING.md` now matches the CI workflow and the 6.0.0 device checklist; the stale
  graphics-switch test row and the old 0.2.1 version are gone.
- `docs/ios-verification.md` now records the 5.0.0 device check and separates CI evidence from
  source analysis instead of claiming nothing ran on a phone.

### Verified
- 5.0.0 Mods > Horizon was opened on an iPad Pro 11-inch M4, iPadOS 27.0: the registry error was
  gone and the categories loaded. 6.0.0 does not change the endpoint or the filter.

### Not verified
- The 6.0.0 icon, preloader retry and shadow-distance changes have not been run on a device yet.
- The IPA is unsigned; GitHub does not sign it.
- Microsoft sign-in still uses the borrowed public client ID unless `HZ_MSA_CLIENT_ID` is set.
- The private `horizon-rust/horizon-mods` clone is unavailable to CI, so the build has no
  bundled registry index and no native mods. Four content mods install live; Minimap and Recipes
  remain unavailable as described in [MODS.md](MODS.md).

## 5.0.0 (2026-12-05)

### Fixed
- Mods > Horizon: the registry's GitHub Pages address has answered 404 (a "Site not found" web
  page) since the registry repository became private, and the page parsed that page as JSON, so
  it said "The data couldn't be read because it isn't in the correct format". It now reads the
  registry's public CDN index (`dl.playhorizon.dev/mods/pages/index.json`), checks the HTTP
  status, content type and schema before parsing, and names a 404, a web page, empty or
  malformed JSON, a newer schema and an empty registry for what they are. It keeps the last
  good index and falls back to it, then to a copy a licensed build carries. 79 projects load:
  59 content mods, 6 resource packs and 14 shader packs.
- Mods > Horizon: files and icons are read from the registry's public CDN; a file URL from
  anywhere else is refused. A content mod must be a `.hmod` with no capability besides
  `registries`, made for 26.3, and not revoked.
- Mods > Modrinth: a resource pack must list 26.3 and a shader must have an Iris or OptiFine
  version (as the desktop launcher asks), and a non-2xx answer or a web page is an error instead
  of an empty list.
- Mods > Horizon: FPS Counter, Keystrokes, Zoom and Coordinates HUD are content mods in the
  live registry and install again. Minimap is a native Rust mod (not installable on an iPhone
  at runtime). Recipes is not in the live registry; nothing was invented for it.


## 4.0.0 (2026-12-03)

### Added
- Video Settings > Shaders > **Shader Shadow Distance** (the old "Shader Render Distance"): full
  pack effects and shadows within this many chunks; farther chunks keep the pack's lighting
  without the shadow work. The pack's `shadowDistance` const is capped to the same distance as
  it loads (`Pack::with_shadow_distance`), and the shadow pass reaches only that near tier, so a
  far chunk never samples a map that does not cover it. Chunks past it are no longer drawn by
  the plain pipelines: the render distance is never shortened.
- A shadow map larger than the memory iOS leaves the app is capped (2048 px under 4 GiB of
  headroom, 1024 under 2), with a line in the log.
- `crates/horizon-client-render/src/apple.rs`: the capabilities the renderer reads from the
  adapter (Metal, unified memory, indirect multi-draw, timestamps, texture limit, cores) and
  from `os_proc_available_memory`, logged once at startup (`apple: ...`), with a fallback for
  every optional path. Nothing is chosen from a model name.

### Fixed
- (see below) the far tile's black square/wedge, the sky cube inside the far plane, and a flat
  terrain face's own normal, from the 2.0.0 work carried into this release.


### Fixed
- A shader pack's terrain no longer paints a black one-block square (or, from another angle, a
  black wedge) at a far tile's origin. A far tile's solid draws name their records from `FAR_BASE`,
  and the pack's flat terrain pull read those indices as chunk-section records (`PACKED_BASE`),
  a quarter of the index space past the page: a device read zeros back and drew a black quad where
  the tile begins. The pull now decodes a far record as `terrain.wgsl`'s `far_corner` does. Seen
  with Sildur's Enhanced Default v1.20 Fancy on an iPad; gone with the pack off, which is why it is
  the pack's path and not Horizon's own terrain pipeline.

### Changed
- `HORIZON_PACK_DIAG=1`'s line now names the program drawing each part (`gbuffers_basic` there is
  a fallback painting Horizon's own geometry), whether the game's own sky, sun and moon and clouds
  are suppressed, whether the pack's sky draws at all that frame and which gate held it, and the
  sky and fog colours, so a device log says what a black polygon is. It also names the path a
  pack's terrain draws (`flat`, whose faces carry their own normals, or `sections`, whose faces all
  carry up) and how many sprites its atlas holds.

## 2.0.0 (2026-12-02)

### Fixed
- A shader pack's sky keeps its horizon coverage at a low cloud distance: the enclosing cube
  Horizon draws for `gbuffers_skybasic` is scaled to fit the projection's far plane instead of
  being clipped away.

### Added
- `HORIZON_PACK_DIAG=1` prints the pack's size, far plane, sky-cube scale and colortex0 clear
  once a second, for a device run.
- `tools/izon_shader_probe.py` reports the shader-pack constructs that can paint a black polygon
  (hidden vertex geometry, black fragment writes, unguarded DH/Voxy uniforms).

### Not verified
- The black cube/triangle seen with Mellow v3.5 and Sildur's Enhanced Default is **not confirmed
  fixed**. The far-plane fix is a candidate; an iPad run with `HORIZON_PACK_DIAG=1` is still
  needed.
- The Rust iOS library and the app were built by the iOS workflow; clippy, the Rust tests and
  GPU/device validation were not run.

## 1.0.0 (2026-12-02)

### New
- Microsoft sign-in works in a build with no Azure registration of its own: the device-code flow
  falls back to the public client ID Pomme's launcher publishes for the same flow. It is borrowed,
  so register your own before shipping ([AZURE_APP.md](AZURE_APP.md)).

### Changed
- The launcher, the touch controls and the system permission prompts are in English.

## 0.2.1 (2026-11-15)

### New
- 120 Hz on ProMotion iPhones (iOS held the game at 60 Hz)
- The game is built with LTO (the `ios` profile): faster on the CPU
- Settings → "Performance mode": the world draws at 75% resolution and rises to 100% while the frames allow it (on by default, can be turned off)
- Settings → "Frame generation" (FSR 3.1), off by default
- Settings → "Thermal guard": on a hot phone the render distance drops to 6 or 4 chunks for a while
- Mods: the "In game" tab opens first; "Enable all" and "Disable all" for Rust mods
- Bigger launcher tabs that respond when switched

### Fixed
- The app's version in iOS and AltStore is the real one (it said 1.0)

## 0.2.0 (2026-11-15)

### New
- Horizon's registry built in: native (Rust) mods that apply to and build for the iPhone are compiled into the game (81 of 95 locally): AppleSkin, JEI, REI, Jade, Minimap, Waypoints, Zoom, Freecam, Fullbright, Dynamic Lights, Keystrokes, Simple Voice Chat and others
- Mods without code, resource packs and shaders from the registry ship in the app and are copied into the game folder on first launch
- A launcher in the original Horizon's style (Geist typefaces, pill pages): Play, Mods, What's new (this port's releases), Settings; accounts open in their own sheet
- Mods: the Horizon and Modrinth catalogues (resource packs and shaders), one-tap install, delete, a switch per mod (written to `horizon-mods.txt`, as Options → Mods does)
- Horizon Settings and a Mods page with the mods' settings inside the game
- Keyboard: typing into any text field in the game, including the name and address of a server, a world's name, signs and books; Backspace and Enter
- Menu buttons (LMB, RMB, Back, the wheel) became a second layout, with an "In menus" tab in the editor; new buttons: Keyboard, wheel up and down
- Render distance up to 128 chunks in Settings
- An app icon
- An AltStore / SideStore source (`altstore.json` on every release)

### Fixed
- The controls editor crashed when a button was deleted
- "Back" and the keys did nothing in the main menu (new `text` and `text-key` commands)
- The app's build failed when the built-in mods had no content (the `native-content` folder)

## 0.1.0 (2026-11-14)

### New
- The game as a Rust static library (`crates/horizon-ios`) inside one winit event loop; Metal through wgpu
- A native SwiftUI launcher: sign-in, importing the game files, choosing a world, settings
- Touch controls in PojavLauncher's style: a cross to walk, Sneak and Sprint as toggles, Jump, LMB/RMB, the hotbar; any key and key combinations; a layout editor
- A virtual mouse in the menus and the inventory: a Windows-like cursor, a tap to click, two fingers to scroll; in the world a finger only turns the camera
- Pause and save the world when the app is backgrounded; a memory warning lowers the render distance by itself
- LAN worlds and servers on the local network
- Diagnostics in Files → Horizon → logs: `latest.log`, `panic.txt`, `signal.txt`, `startup-trace.json`, the memory log
- CI: an unsigned IPA on every push, a release by an `ios-v<version>` tag or the `release` field of Run workflow

### Fixed
- A crash on entering a world right after loading: the event loop now runs on a 16 MB stack
- The cursor clicked to the right of where it stood on iPhones with a notch
- The game filled only a corner of the screen; a crash from HDR10 output (iOS now gets SDR)
- A start that failed returns to the launcher with the reason instead of ending the app
