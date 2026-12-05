IZON 2.0.0: a shader sky that stays inside the far plane, and diagnostics for the black polygon.

### Fixed
- A shader pack's sky keeps its horizon coverage at a low cloud distance: the enclosing cube
  Horizon draws for `gbuffers_skybasic` is scaled to fit the projection's far plane.

### Added
- `HORIZON_PACK_DIAG=1`: once a second the pack path prints its size, far plane, sky-cube scale
  and colortex0 clear, so a device run can say what the black polygon is.
- `tools/izon_shader_probe.py`: reports the pack constructs that can paint a black polygon.

### Not verified on a device
- The black cube/triangle with Mellow v3.5 and Sildur's Enhanced Default is **not confirmed
  fixed**. The far-plane fix is a candidate; an iPad run with `HORIZON_PACK_DIAG=1` is still
  needed.
- The Rust iOS library and the app were built by the iOS workflow; no GPU/device validation was
  possible here.

Full list: ios/CHANGELOG.md
