IZON 5.0.0: the Mods page reads Horizon's registry again, from its public CDN.

### Fixed: Mods > Horizon
- The registry address the app used, `https://horizon-rust.github.io/horizon-mods/index.json`,
  answers 404 with a GitHub Pages "Site not found" page since the registry repository became
  private. The page parsed that HTML as JSON and showed "The data couldn't be read because it
  isn't in the correct format".
- The app now reads `https://dl.playhorizon.dev/mods/pages/index.json` (schema 1), checks the
  HTTP status, content type, size and schema before parsing, and names a 404, a web page, empty
  or malformed JSON, a newer schema and an empty registry for what they are.
- Files and icons are read from the registry's public CDN; a file URL from any other host is
  refused. A content mod must be a `.hmod` with no capability besides `registries`, made for
  26.3, and not revoked.
- The last good index is kept, then a copy a licensed build carries, so an offline start still
  lists what it had. Retry re-fetches.
- 79 projects load: 59 content mods, 6 resource packs and 14 shader packs.

### Mods that were reported missing
- FPS Counter 3.0.2, Keystrokes 3.0.1, Zoom 3.0.3 and Coordinates HUD 3.0.0 are content
  `.hmod`s in the live registry and are installable again from Mods > Horizon.
- Minimap (0.7.9) is a native Rust mod. It is offered by the registry but cannot be compiled or
  loaded on an iPhone at runtime; a build includes it only when it has the private registry
  clone at build time.
- Recipes is not in the live registry; the only recipe-related project is Nether Star Crafting
  (`netherstarrecipe` 1.0.0). Nothing was invented to fill the gap.

### Mods > Modrinth
- A resource pack must list 26.3, and a shader must have an Iris or OptiFine version. Mellow
  still appears and installs as before.

### Not verified on a device
- This IPA is built by CI; **no iPad run has confirmed it**. Sideload it and open Mods >
  Horizon.
- `IZON-5.0.0.ipa` is unsigned: GitHub does not sign it. Sideload it with SideStore/AltStore,
  or sign it with your own certificate.
- Microsoft sign-in still uses the borrowed public client ID when `HZ_MSA_CLIENT_ID` is not set;
  it is revocable and not an app registration of our own.
- The native-mod build path needs a licensed clone of `horizon-rust/horizon-mods`; a build
  without access warns and leaves the built-in native mods out.
