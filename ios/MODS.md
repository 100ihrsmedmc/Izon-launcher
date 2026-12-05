# Built-in mods: what the registry holds, and what IZON can ship

## The registry

`ios/registry_mods.py` builds Horizon's registry into the app: it reads
`github.com/horizon-rust/horizon-mods`, compiles the native (Rust) mods that apply to the iPhone
into the game's source at build time (an iPhone cannot compile mods), and copies the content mods,
resource packs and shader packs into `Horizon.app/Registry`.

That repository is **not reachable**: `https://github.com/horizon-rust/horizon-mods` answers 404
without credentials (the `horizon-rust` organisation itself answers 200), and so does the registry
index the launcher's Mods page reads,
`https://horizon-rust.github.io/horizon-mods/index.json`. Neither is public, and its licence cannot
be read, so nothing from it can be redistributed by this fork. The workflow therefore builds with
`HZ_MODS_FEATURE=0` and empty `registry-out` folders (`.github/workflows/ios.yml`).

## The mods it holds, per `docs/mods.md`

| Mod | Registry folder | Status in IZON |
|---|---|---|
| FPS Counter | `native/fps-overlay` | missing (registry unreachable) |
| Keystrokes | `native/keystrokes` | missing |
| Zoom | `native/zoom` | missing |
| Minimap | `native/minimap` | missing |
| Recipes | `native/recipes` | missing |
| Coordinates HUD | `native/coords-hud` | missing |

All six are **native** (Rust) mods; the game keeps their hook points
(`crates/horizon-client/src/game/native_hooks.rs`), and the minimap's rendering lives in
`crates/horizon-client-render/src/minimap.rs`. With no mod built in, those hooks draw nothing —
the game plays as vanilla 26.3, which is also the upstream default: `docs/mods.md` states mods are
off by default and a fresh install has no `horizon-mods` folder.

Incompatible: none of them, in the sense that they cannot be built here — there is nothing to build
from. Nothing was replaced with a re-implementation, because a rewritten mod is not the registry's
mod and would be passed off as one.

## What still works in IZON

- **Modrinth** (`api.modrinth.com`, reachable, HTTP 200) in the launcher's Mods page: content mods
  (`.hmod`), resource packs and shader packs install and turn on. They are data, not code, so iOS
  can run them.
- The Mods page reports the Horizon tab's failure honestly: "Horizon's registry is unavailable: …".
- Any mod the player already has as a file can be imported: the game folder's `horizon-mods`,
  `resourcepacks` and `shaderpacks` are ordinary folders in Documents.

## Restoring them

If you have access to `horizon-rust/horizon-mods` (or a licensed mirror):

1. Give the workflow a token that can read it, or check the registry out next to the app build.
2. Run `python3 ios/registry_mods.py --registry <clone> --out ios/registry-out` (the CI step does
   this) and let it print `native: …; content: N`.
3. The app then ships the compiled native mods' content in `native-content/` and the content mods in
   `Registry/`, and `HZ_MODS_FEATURE=1` compiles the mods into the game.

Do not put a token in the repository; a fork's build must not ship credentials either.
