# Mods: what the registry holds, and what IZON can ship

## Where the registry is

The index is `https://dl.playhorizon.dev/mods/pages/index.json` (schema 1). The address the Rust readers still name,
`https://horizon-rust.github.io/horizon-mods/index.json`, answers **404 with a GitHub Pages
"Site not found" HTML page**, and `github.com/horizon-rust/horizon-mods` answers 404 too, even
with a token: the repository is not public. That is why the Mods page used to say "The data
couldn't be read because it isn't in the correct format" — it parsed the 404 page as JSON.

The CDN also serves the files and icons:

| What | Where |
|---|---|
| index | `https://dl.playhorizon.dev/mods/pages/index.json` |
| files | `https://dl.playhorizon.dev/mods/releases/<id>-<version>/<file>` |
| icons | `https://dl.playhorizon.dev/mods/pages/icons/<file>` |

**Device check:** on 2026-12-05 the 5.0.0 page was opened on an iPad Pro 11-inch M4, iPadOS 27.0:
the red error was gone and the categories loaded. 6.0.0 does not change the endpoint or the
compatibility filter.

The live index checked for 6.0.0 lists 303 projects; 79 install here: 59 content mods, 6 resource
packs and 14 shader packs. The other 224 are 221 native mods and 3 data packs, which iOS cannot
install at runtime.

The index still writes the files as `github.com/horizon-rust/horizon-mods/releases/download/…`
and the icons as `horizon-rust.github.io/horizon-mods/icons/…`; the app rewrites those two
shapes to the CDN and refuses a file from anywhere else. Sizes and SHA-256 in the index match
the CDN's files (checked 2026-12-05 against Zoom 3.0.3 and Alvorada 1.6.3).

## What the app does now

`ios/Horizon/Launcher/RegistryIndex.swift`:

- refuses a non-2xx status, an HTML/XML body, an empty or oversized body, a schema other than 1,
  and an index with no projects, each with its own message;
- keeps the last good index at `Library/Horizon/horizon-index.json` and shows it when the live
  index is down, then a copy a licensed build carries (`Registry/index.json`, written by
  `ios/registry_mods.py --index`);
- offers content mods without code for 26.3, resource packs and shader packs, and counts the
  native mods, modpacks and data packs it leaves out (the page says so).

`ios/Tests/RegistryTests.swift` covers valid JSON, schema 2, HTML with 200, 403/404, empty,
malformed, oversized, revoked ids and files, code mods, other game versions, foreign file hosts,
the URL rewrite, and the cache/built-in/retry paths.

## The six official mods, from the live index (2026-12-01)

| Mod | Registry entry | Kind | Status in IZON |
|---|---|---|---|
| FPS Counter | `fps_overlay` 3.0.2 | `mod` (`.hmod`, `registries`) | installable from Mods > Horizon |
| Keystrokes | `keystrokes` 3.0.1 | `mod` (`.hmod`, `registries`) | installable |
| Zoom | `zoom` 3.0.3 | `mod` (`.hmod`, `registries`) | installable |
| Coordinates HUD | `coords_hud` 3.0.0 | `mod` (`.hmod`, `registries`) | installable |
| Minimap | `minimap_worldmap_waypoints_reworked` 0.7.9 | `native-mod` (GPL-3.0-only) | **not installable at runtime**: a native mod is compiled into the game at build time |
| Recipes | — | — | **not in the live index**: no project named Recipes; `netherstarrecipe` is "Nether Star Crafting", unrelated |

So four of the six are content mods now and install from the registry. The earlier note that
all six were native and missing is out of date. The live index offers 221 native mods; none of
them can be installed on an iPhone at runtime (there is no compiler in the app), and
`registry_mods.py` can only build the ones that apply when it is given a licensed clone.

## What still needs a build with the registry

`ios/registry_mods.py` reads a clone of `horizon-rust/horizon-mods` (private), compiles the
native mods that apply into the game, and copies the content files and an optional `index.json`
into `Horizon.app/Registry`. The CI build runs with `HZ_MODS_FEATURE=0` and empty registry
folders because the clone is not available, so "Rust mods in the game" is empty there. A
licensed build can pass `--index` to carry the index for offline browsing.

## Limits, stated

- **Signature:** the app checks a file's size and SHA-256 against the index. It does not verify
  the registry's minisign signature, which the Rust launcher does. The SHA-256 pin is the
  integrity check on iOS today.
- **Dependencies:** content mods in the live index have none (`requires` is a modpack field);
  modpacks and data packs are not installed by IZON.
- **Native mods:** not installable at runtime; build-time only.
- **Licences:** files are downloaded from the registry's public CDN at the player's request; the
  app does not bundle third-party mods. Do not put a registry clone, its files, or a token in
  this repository.
