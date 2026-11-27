# Testing IZON: what CI covers, what only a device can

## CI (`.github/workflows/ios.yml`)

Every run builds and runs, in this order:

| Job | What it proves |
|---|---|
| Local account tests | `LocalAccountTests.swift`: name rules, trimming, persistence |
| Microsoft sign-in tests | `MicrosoftAuthTests.swift` against recorded Microsoft answers: device code request, poll pending → slow_down → success, decline, expiry, lost poll, refresh, lost refresh, cancellation |
| Game files tests | `MinecraftFilesTests.swift` against a fake Mojang: plan of a version file, whole download, second run asks for nothing, resume from `.part`, wrong size and SHA-1, unsafe paths, cancellation, free-space check |
| Rust for iOS | `crates/horizon-ios` and the game compile for `aarch64-apple-ios` |
| Xcode project, App, IPA | the app builds unsigned; `IZON-unsigned.ipa` is uploaded |

CI cannot sign in to Microsoft (no client ID, no account), cannot reach a device, and cannot play.

## Device checklist

Prerequisites: an iPad or iPhone on iOS 17+, a signing route (AltStore, SideStore, Sideloadly or
TrollStore), and — for sign-in — an Azure app of this fork's own (`AZURE_APP.md`) approved by Mojang.

1. **Install.** Sideload `IZON-unsigned.ipa`. The home screen shows **IZON**; the launcher's top bar
   and heading read IZON.
2. **First launch.** Play page: "Нужны файлы". Settings and Play both offer **Файлы игры**.
3. **Download.** Файлы игры → **Скачать…**: progress shows files and bytes; the app stays responsive.
   Expect several hundred MB (assets dominate). On a nearly full device it must refuse *before*
   writing, saying how much is missing and how much is free.
4. **Interrupt it.** Force-quit mid-download and reopen, then download again: it continues from the
   `.part` files instead of starting over. Turn on airplane mode mid-download: an error naming the
   file appears, and retrying after the network returns continues.
5. **Sign-in.** Without `HZ_MSA_CLIENT_ID` the button reports that sign-in is not configured — the
   expected state. With a client ID: the sheet shows a code, copies it, and opens the Microsoft page
   (Remote Connect). Enter the code in Safari; the sheet moves to "Вход выполнен" by itself. Force-quit
   and reopen: still signed in. (Token refresh after expiry is covered by the Swift tests; a live
   check needs to wait out the token's hour.)
6. **Cancel and expire.** Close the sheet while waiting: polling stops, nothing is stored. Let a code
   expire (about 15 minutes): the sheet says so and offers to try again.
7. **Prepare.** On a computer: `horizon-prepare --minecraft-dir <the downloaded folder>`. Then import
   the `26.3` folder in the launcher (Files). The eyebrow changes from "Нужны файлы" to "Готово".
8. **Play.** Choose a world → **Играть**: terrain, sky and mobs render; the stick walks; drag looks;
   Attack/Use break and place; the virtual mouse clicks menu buttons; inventory stacks move with LMB
   held; sound plays; Pause (Esc) opens the game menu. Expect quitting the game to end the app.
9. **Mods.** The Mods page's Modrinth tab lists projects and installs a resource pack; the Horizon tab
   reports the registry is unavailable ([MODS.md](MODS.md)).

Report anything that differs, with the device model, iOS version and the build's commit.
