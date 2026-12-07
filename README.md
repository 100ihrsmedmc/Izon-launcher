<h1 align="center">IZON Launcher</h1>

<p align="center">
  <b>English</b> ·
  <a href="README.ru.md">Русский</a> ·
  <a href="README.ar.md">العربية</a>
</p>

<p align="center">
  <b>Minecraft: Java Edition 26.3, rewritten in Rust, now on iPad and iPhone.</b><br>
  IZON 6.0.0 is a build of the <a href="https://github.com/neosay-dev/horizon-ios">Horizon iOS</a> port (MIT):
  the same engine, launcher and touch controls. Horizon's source code and licences are preserved.
</p>

<p align="center">
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/releases/latest"><b>Download</b></a> ·
  <a href="#installation"><b>Install</b></a> ·
  <a href="ios/README.md"><b>How it works</b></a> ·
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/issues"><b>Report a bug</b></a>
</p>

<p align="center">
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/releases/latest"><img src="https://img.shields.io/github/v/release/100ihrsmedmc/Izon-launcher?label=release&color=7C5CFF" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/iOS-17%2B-black" alt="iOS 17+">
  <a href="https://github.com/100ihrsmedmc/Izon-launcher/actions/workflows/ios.yml"><img src="https://github.com/100ihrsmedmc/Izon-launcher/actions/workflows/ios.yml/badge.svg" alt="iOS build"></a>
</p>

<p align="center">
  <img src="docs/media/ios/gameplay.jpg" alt="A world on iPhone: savanna and desert, with the on-screen touch controls" width="100%">
</p>

## What it does

- **The real Java Edition 26.3.** Survival, creative mode, world generation, mobs, redstone and commands behave as they do in Java, without a Java VM. Worlds made on a PC open as they are.
- **A native SwiftUI launcher.** Liquid Glass on iOS 26, sign-in with a nickname (local) or with Microsoft, game-file import, settings.
- **Touch controls.** A D-pad or a stick, plus jump, attack, use, sprint and sneak buttons. The layout is editable: move, resize and fade the buttons, and add your own for any key.
- **A virtual mouse** for menus, the inventory and chests: a trackpad-like cursor with the left and right buttons and the wheel.
- **Tuned for Apple GPUs, without hidden overrides.** Upscaling, TAA and Dynamic Resolution are yours to choose; a shader pack does not change them. There is no fixed fps guarantee: frame rate depends on the iPhone or iPad model, render distance, shader pack and world.
- **Careful with your world.** The game pauses and saves when the app goes to the background. On low memory it logs how much room is left and which render distance would fit, but keeps your setting.
- **Multiplayer.** Servers and LAN worlds on the local network.

<p align="center">
  <img src="docs/media/ios/settings.jpg" alt="Horizon graphics settings on iPhone, with the virtual mouse" width="100%">
</p>

## Device support

IZON runs on arm64 iPhone and iPad models that can install iOS/iPadOS 17 or later. The game reads the memory iOS leaves the process and logs the distance that fits; the launcher's slider stops at that ceiling, but a saved choice is never rewritten. The device table, recommended settings and the benchmark plan are in [docs/ios-devices.md](docs/ios-devices.md). There is no fixed frame-rate promise.

## Installation

1. Download `IZON-<version>.ipa` from the [latest release](https://github.com/100ihrsmedmc/Izon-launcher/releases/latest).
2. Install it with AltStore, SideStore, Sideloadly or TrollStore. iOS 17 or newer is required.
3. The game needs the resources from **your own** copy of Minecraft: Java Edition 26.3. The launcher can download Mojang's game files on the device (**Game files → Download…**), but `horizon-prepare` still needs Java: prepare the `26.3` folder on a computer, or run the **Prepare** GitHub workflow, then import it in the launcher (Files), or copy it to `Documents/resources/26.3` with Finder. On-device preparation is not available yet.

Sign-in, controls and building are described in detail in [ios/README.md](ios/README.md).

## Build from source

GitHub Actions: **Actions → iOS → Run workflow**. The run produces `IZON-unsigned.ipa` as an artifact. If you type a version into the **release** field, CI publishes the release itself, with the notes from [`ios/RELEASE_NOTES.md`](ios/RELEASE_NOTES.md).

On a Mac:

```sh
ios/build-rust.sh
cd ios && xcodegen generate && open Horizon.xcodeproj
```

## What works, and what is still limited

- **Verified on a device:** Mods → Horizon loads on an iPad Pro 11-inch M4, iPadOS 27.0. The 5.0.0 registry error is gone.
- **Gamepads** on iOS: not yet.
- **Discord, friends and Horizon's other online extras:** off.
- **Quitting:** the game saves and stays on its view; iOS cannot end the app programmatically, so returning to the launcher needs a restart ([ios/README.md](ios/README.md#quitting-the-game)).
- **Microsoft sign-in:** works through the public client ID Pomme publishes, which is borrowed and revocable; a fork should register its own Azure app and get Mojang's approval ([ios/AZURE_APP.md](ios/AZURE_APP.md)). A live sign-in has not been validated on a device.
- **Resources:** game files can be downloaded on the device, but preparation still needs Java on a computer or the Prepare workflow ([ios/PREPARATION.md](ios/PREPARATION.md)).
- **Built-in mods:** FPS Counter, Keystrokes, Zoom and Coordinates HUD are content mods in the live registry and install from Mods → Horizon. Minimap is a native mod and is not installable at runtime. Recipes is not in the live registry. The private `horizon-rust/horizon-mods` clone still prevents bundling native mods ([ios/MODS.md](ios/MODS.md)).
- **6.0.0 device pass:** the icon, preloader retry and shadow-distance changes have not been run on a device yet; CI builds and tests them.

## Credits and licence

The game is Horizon by its authors, under the MIT licence ([LICENSE](LICENSE)). The iOS port was made by [neosay-dev](https://github.com/neosay-dev). IZON is a fork of that port; its changes and limitations are described in [ios/README.md](ios/README.md). The 6.0.0 app icon is artwork supplied by the IZON project owner.

This project is not affiliated with Mojang or Microsoft. Minecraft is their trademark; play it with your own copy of Java Edition ([EULA](https://www.minecraft.net/en-us/eula)).
