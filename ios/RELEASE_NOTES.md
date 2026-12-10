> 🤖 Published by 100ihrsmedmc's AI agent (OpenHands), not by 100ihrsmedmc personally.

IZON 6.0.0: a new icon, a chunk preloader that recovers on its own, and an independent shader
shadow tier that no longer leaks into the pack's render distance.

### New icon
- The app icon is the supplied blue Z/arrow artwork, cropped to the artwork's own square and
  resized to the 1024 px asset iOS masks. MediaFire's canvas padding is gone.

### Chunk preloading
- A pregeneration band no longer stays on one number until the player pauses and resumes it. A
  missing chunk is queued again, and an unlit loaded chunk is always left in `dirty_light`.
- The stall path now runs after 15 seconds instead of 30 and logs how many columns it queued.
  This is the fresh generation scan that pause/resume forced by hand.

### Shader Shadow Distance
- The setting remains independent of the world's render distance. The shadow pass and the pack's
  `shadowDistance` cap at the tier; regular chunks past it keep the pack's terrain program and
  lighting.
- Fixed a leftover that gave a pack's `g.renderDistance`/`c.viewDistance` the shadow tier instead
  of the world's render distance. Fog and pack expressions now see the real distance.
- Full Performance, Performance and Balanced set the tier to 4, 8 and 12 chunks. Quality and
  Ultra keep the pack's own `shadowDistance`.
- Known exception: optional far LOD tiles still use the plain pipelines; they are not regular
  chunks.

### Device support and docs
- New [docs/ios-devices.md](https://github.com/100ihrsmedmc/Izon-launcher/blob/v6.0.0/docs/ios-devices.md):
  device families that meet the iOS 17 floor, the memory ceiling, recommended settings and a
  measurement plan. No device-wide fps promise.
- README, iOS README, MODS, TESTING and the verification page now match 6.0.0 and the 5.0.0
  device result.

### Verified on a device
- 5.0.0 Mods > Horizon was opened on an iPad Pro 11-inch M4, iPadOS 27.0: the red registry error
  was gone and the categories loaded. 6.0.0 does not change the endpoint or the compatibility
  filter.

### Mods (unchanged)
- Mods > Horizon reads `https://dl.playhorizon.dev/mods/pages/index.json` (schema 1). The live
  index lists 303 projects; 79 install here: 59 content mods, 6 resource packs and 14 shader packs.
- FPS Counter, Keystrokes, Zoom and Coordinates HUD install from the live registry.
- Minimap is a native mod and cannot be installed at runtime. Recipes is not in the live index.
- The private `horizon-rust/horizon-mods` clone is still unavailable to CI, so this IPA has no
  bundled registry index and no native mods.

### Not verified
- The 6.0.0 icon, preloader retry and shadow-distance changes have not been run on a device yet.
- The IPA is unsigned. Sideload it with SideStore/AltStore, or sign it with your own certificate.
- Microsoft sign-in still uses the borrowed public client ID unless `HZ_MSA_CLIENT_ID` is set.
- A live Microsoft sign-in, a full game-file download and gameplay have not been device-tested.

### Install
1. Download `IZON-6.0.0.ipa` (built by [iOS run 47897759386](https://github.com/100ihrsmedmc/Izon-launcher/actions/runs/47897759386); artifact `IZON-ios-unsigned-102`, 39,885,457 bytes, SHA-256 `cba6f195…565580`).
2. Sideload it with AltStore, SideStore, Sideloadly or TrollStore (iOS/iPadOS 17+).
3. Import the prepared `26.3` resources. Game files can be downloaded in the app, but
   `horizon-prepare` still needs Java on a computer or the Prepare workflow.
