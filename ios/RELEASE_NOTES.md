IZON 0.2.1, built on Horizon iOS 0.2.1: performance, a heat guard and handier mods.

### New
- The game is built with LTO (the `ios` profile): faster on the CPU
- 120 Hz on ProMotion iPhones (iOS held the game at 60 Hz)
- Settings → "Performance mode": the world renders at 75 % and rises to 100 % while the frame rate holds (on by default)
- Settings → "Frame generation" (FSR 3.1), off by default
- Settings → "Heat guard": on a hot phone the render distance drops to 6 or 4 chunks for a while, then comes back
- Mods: the "In game" tab opens first; "Enable all" and "Disable all" for Rust mods
- Bigger launcher tabs that respond when switched

### Sign-in and text
- Microsoft sign-in works in a build with no Azure registration of its own: the device-code flow
  falls back to the public client ID Pomme's launcher publishes for the same flow. It is borrowed:
  its owner carries these sign-ins and Microsoft can revoke it, so register your own for a fork you
  ship (ios/AZURE_APP.md).
- The launcher, the touch controls and the system permission prompts are in English

### Fixed
- The app's version in iOS and AltStore is the real one (it said 1.0)

Full list: ios/CHANGELOG.md

### Install
Unsigned IPA: install with AltStore, SideStore or Sideloadly. Requires iOS 17+. AltStore / SideStore source: `https://github.com/100ihrsmedmc/Izon-launcher/releases/latest/download/altstore.json`. Game files come from your own copy of Minecraft Java.
