<h1 align="center">IZON Launcher</h1>

<p align="center">
  <b>English</b> ·
  <a href="README.ru.md">Русский</a> ·
  <a href="README.ar.md">العربية</a>
</p>

<p align="center">
  <b>Minecraft: Java Edition 26.3, rewritten in Rust, now on iPad and iPhone.</b><br>
  IZON is a build of the <a href="https://github.com/neosay-dev/horizon-ios">Horizon iOS</a> port (MIT):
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
- **Fast.** 60 fps on an iPhone with an A13 at a 128-chunk render distance.
- **Careful with your world.** The game pauses and saves when the app goes to the background. On low memory it lowers the render distance itself, so iOS does not close the game.
- **Multiplayer.** Servers and LAN worlds on the local network.

<p align="center">
  <img src="docs/media/ios/settings.jpg" alt="Horizon graphics settings on iPhone, with the virtual mouse" width="100%">
</p>

## Installation

1. Download `IZON-<version>.ipa` from the [latest release](https://github.com/100ihrsmedmc/Izon-launcher/releases/latest).
2. Install it with AltStore, SideStore, Sideloadly or TrollStore. iOS 17 or newer is required.
3. The game needs the files from **your own** copy of Minecraft: Java Edition 26.3, which `horizon-prepare` builds on a PC. Import that folder in the launcher (the Files section), or copy it to `Documents/resources/26.3` with Finder.

Sign-in, controls and building are described in detail in [ios/README.md](ios/README.md).

## Build from source

GitHub Actions: **Actions → iOS → Run workflow**. The run produces `IZON-unsigned.ipa` as an artifact. If you type a version into the **release** field, CI publishes the release itself, with the notes from [`ios/RELEASE_NOTES.md`](ios/RELEASE_NOTES.md).

On a Mac:

```sh
ios/build-rust.sh
cd ios && xcodegen generate && open Horizon.xcodeproj
```

## Not ready yet

- Gamepads on iOS.
- Discord, friends and Horizon's other online extras.
- Quitting the game leaves the app on the game's view: iOS can't end an app programmatically, so the game's request to stop the loop is ignored ([ios/README.md](ios/README.md#quitting-the-game)).
- Microsoft sign-in needs an Azure app registration of this fork's own, approved by Mojang ([ios/AZURE_APP.md](ios/AZURE_APP.md)). Until then only local profiles work.
- The game files are prepared on a computer: iOS has no Java, and the exporters that build the resources are Java ([ios/PREPARATION.md](ios/PREPARATION.md)).
- The built-in native mods (FPS counter, Keystrokes, Zoom, Minimap, Recipes, Coordinates HUD) are missing, because their registry is private ([ios/MODS.md](ios/MODS.md)).

## Credits and licence

The game is Horizon by its authors, under the MIT licence ([LICENSE](LICENSE)). The iOS port was made by [neosay-dev](https://github.com/neosay-dev). IZON is a fork of that port; its changes and limitations are described in [ios/README.md](ios/README.md).

This project is not affiliated with Mojang or Microsoft. Minecraft is their trademark; play it with your own copy of Java Edition ([EULA](https://www.minecraft.net/en-us/eula)).
