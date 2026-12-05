IZON 4.0.0: a shader shadow tier, the black polygon's cause fixed, and the phone's own frame and memory work.

### Fixed
- A shader pack's terrain no longer paints a black one-block square (or a black wedge from
  another angle) at a far tile's origin. A far tile's solid draws name their records from
  `FAR_BASE`, and the pack's flat terrain pull read those indices as chunk-section records
  (`PACKED_BASE`): a device read zeros back and drew a black quad where the tile begins. Seen
  with Sildur's Enhanced Default v1.20 Fancy on an iPad, and gone with the pack off, which is
  why it was the pack's path and not Horizon's own terrain pipeline.
- A shader pack's sky keeps its horizon coverage at a low cloud distance: the enclosing cube
  Horizon draws for `gbuffers_skybasic` is scaled to fit the projection's far plane.
- A pack's terrain faces keep their own normal on flat draws.
- The launcher's text and permission prompts are English, with no Cyrillic left in the sources.

### Changed: shaders
- Video Settings > Shaders > **Shader Shadow Distance** (was "Shader Render Distance"): full
  pack effects and shadows within this many chunks; farther chunks keep the pack's lighting
  without the shadow work. The pack's `shadowDistance` is capped to the same distance as it
  loads, and the shadow pass reaches only that near tier, so a far chunk never samples a shadow
  map that does not cover it. The render distance is never shortened and no chunk drops to the
  plain pipelines for being far.
- A pack that asks for a shadow map larger than the memory iOS leaves the app gets a smaller
  one, and the startup log says the side it took.

### Added: the Apple GPU profile
- The renderer reads what the device reports, never its model name: Metal, unified memory,
  indirect multi-draw, timestamp queries, the largest texture side, the CPUs this process runs
  on, and the headroom `os_proc_available_memory` gives. It logs the profile once at startup
  (`apple: metal true, unified memory true, headroom ...`), and every optional path has a
  fallback for a device that does not report it.

### Added: frames, memory and preloading
- The display link asks for 120 Hz instead of taking what it is given; the thermal guard is gone.
- A dropped-frame counter and a slow-tail reading, so a stutter is counted, not averaged away.
- The desktop's allocator on iOS, and the render distance fitted to the memory the app may take.
- Far terrain is capped where the memory is not there, and the cap is reported once per distance.
- Auto-Tune reads a window of frames, not one frame, and the first five seconds choose the upscaler.
- Presets upscale now, and chunk preloading is in Video Settings, running on the `/pregen` task.
- A background app is not a frozen one: a lost focus no longer pauses the game on a phone.

### Launcher
- Microsoft sign-in without an Azure registration of our own, and the game files download.
- A prepare service address, or none at all, for the resources the game needs.

### Not verified on a device
- The black square/wedge fix, the shadow tier and the Apple profile are built by CI; **no iPad
  run has confirmed them**. Sideload and try a pack (Sildur's Enhanced Default v1.20 Fancy, or
  Mellow v3.5) at a render distance where far tiles appear; `HORIZON_PACK_DIAG=1` prints what
  draws each part if something still looks wrong.
- `IZON-unsigned.ipa` is unsigned: GitHub does not sign it. Sideload it with SideStore/AltStore,
  or sign it with your own certificate.
- 3.0.0 stays as it was published; this is a new release on top of it.

Full list: ios/CHANGELOG.md
