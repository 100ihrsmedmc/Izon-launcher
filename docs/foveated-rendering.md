# Foveated rendering (FoveaFX): feasibility and a safe prototype path

Nothing in Horizon renders foveated today, and no FoveaFX code exists in this repository. This
note records what the technique needs, what the current stack can and cannot do, and the
smallest prototype that would answer whether it is worth having. It introduces no dependency
and changes no renderer behaviour.

## What it needs

Variable-rate shading on Metal is `MTLRasterizationRateMap`, attached to the render pass
descriptor. A rate map divides the drawable into tiles with a horizontal and vertical sample
density below 1.0; the fragments in those tiles are shaded fewer times and the rasteriser
interpolates. Two things follow:

- The map is per pass and its screen size must match the attachment being drawn to, so it has
  to be rebuilt when the drawable is resized, the window is rotated or the render scale
  changes. Drawing a pass whose map has a stale size is a Metal validation error, not a slow
  frame.
- It is a *fill-rate* technique. It shortens the fragment stage of the world pass; it does not
  help vertex work, chunk meshing, uploads or the CPU. On an iPad Pro M4 the world pass is the
  candidate, and the UI must not be foveated: text and item art are exactly what a coarse
  centre or edge destroys.

"Foveated" can mean two different things and only the second needs a camera:

1. **Fixed foveation.** The dense region is a fixed rectangle in the middle of the screen and
   density falls off toward the edges. No tracking, no permission, no new dependency.
2. **Gaze-driven foveation.** The dense region follows the eyes. On iPad that means ARKit face
   tracking (`ARFaceTrackingConfiguration`), which needs the front camera, a
   `NSCameraUsageDescription` and a privacy prompt, and is unavailable on devices without a
   TrueDepth camera. This is the part that would be a new, unverified dependency.

## What the stack has

- **wgpu 30.0.1 has no rasterization-rate-map API.** `wgpu-types` 30.0.1 has no
  `RasterizationRate` item at all, and the vendored `third_party/wgpu-hal` Metal backend never
  mentions one. There is no way to express a rate map through `wgpu::RenderPassDescriptor`, so
  a renderer cannot attach one by using wgpu as it stands.
- **Metal itself is reachable.** `objc2-metal` 0.3.2, already a dependency, binds
  `MTLRasterizationRateMap` (`src/rasterization_rate.rs`), the descriptor, and
  `MTLDevice::newRasterizationRateMap`.
- **This repository already patches wgpu-hal for Metal.** `third_party/wgpu-hal` carries the
  `MTLBinaryArchive` pipeline cache for exactly this reason, so extending it is an established
  pattern here, not a new kind of risk.

## The precise blocker

The rate map cannot be attached through wgpu's public API. Any implementation needs a change in
`third_party/wgpu-hal`'s Metal `RenderPass` to set `rasterizationRateMap` (and the physical
viewport that goes with it) on the pass descriptor, plus a way for Horizon to hand the map down
that does not exist in `wgpu`'s types. That is a real, if contained, backend change.

## A safe prototype path

1. Add the map to `third_party/wgpu-hal` behind a `wgpu-hal` feature, defaulting off, so an
   unpatched build behaves exactly as today.
2. Build a **fixed** rate map in `metalfx.rs`'s neighbourhood (it already holds the Metal device
   handle) sized to the drawable, rebuilt on resize and rotation, and attach it to the world
   pass only. UI, text and post passes keep full rate.
3. Gate it behind an environment variable first, as `HORIZON_GPU_CULL` is, so it can be
   compared A/B before it becomes a setting.
4. Measure with what the renderer already has: the performance overlay's frame and GPU times,
   and the capture harness (`gfx/capture.rs`) to compare the centre and the edge of a frame
   against an unfoveated capture of the same scene. A prototype that shortens the GPU time and
   changes the edge pixels is the expected result; one that changes the centre is a bug.
5. Only then decide whether a setting exists, and only then consider gaze. Fixed foveation is
   the whole of the safe path: it needs no camera, no permission and no dependency.

## What this note does not do

It does not add a rate map, a setting, or a gaze-tracking dependency, and it makes no claim
about how much time foveation would save on an M4. That number needs the prototype in step 2
on hardware, and there is no Apple GPU in this environment to produce it.
