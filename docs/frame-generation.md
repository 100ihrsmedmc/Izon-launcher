# Frame generation

Frame generation draws a frame the game never simulated and shows it between two it did, so a
renderer that manages 60 frames a second can fill a 120 Hz screen. Horizon has two ways to do
it and ships neither on iOS yet:

- **FSR 3.1**, its own WGSL optical flow and interpolation (`gfx/frame_gen.rs`), complete and
  running on desktop behind a present thread.
- **MetalFX `MTLFXFrameInterpolator`**, Apple's, which this page is about.

## What the MetalFX API needs

Checked against the bindings Horizon already depends on (`objc2-metal-fx` 0.3.2,
`src/generated/MTLFXFrameInterpolator.rs`), not against Apple's summary:

| Input | Property | Horizon has it |
| --- | --- | --- |
| this frame's colour | `colorTexture`, `colorTextureFormat` | yes, the world target |
| last frame's colour | `prevColorTexture` | **no**, the target is reused each frame |
| depth | `depthTexture`, `depthTextureFormat`, `isDepthReversed` | yes, reversed `Depth32Float` |
| motion | `motionTexture`, `motionVectorScaleX/Y` | yes, `frame_gen/motion.wgsl` |
| sub-pixel jitter | `jitterOffsetX/Y` | yes, `Post::jitter_pixels` |
| camera | `nearPlane`, `farPlane`, `fieldOfView`, `aspectRatio` | yes, `frame_gen::Camera` |
| history reset | `shouldResetHistory` | n/a, new |
| output | `outputTexture` (private storage), `outputWidth/Height` | n/a, new |
| shared upscale | `scaler` (`MTLFXFrameInterpolatableScaler`) | yes, `MetalFxTemporalTarget` |

`encodeToCommandBuffer:` produces one frame between `prevColorTexture` and `colorTexture`. The
depth and motion it reads are the current frame's; only the colour has a previous version.
`newFrameInterpolatorWithDevice:` builds one, `+supportsDevice:` and the descriptor's format
properties say whether a device takes it.

Availability is iOS 26.0 and macOS 26.0 (`MTLFXFrameInterpolator`); the Metal 4 variant
`MTL4FXFrameInterpolator` needs an `MTL4Compiler` and is iOS 26 as well. Horizon's baseline is
iOS 17, so all of this sits behind the `available!(ios = 26.0, macos = 26.0)` gate that
`metalfx::frame_interpolator_supported` already uses, and an iPad on 17 or 18 keeps rendering
as it does now.

## What already works

`metalfx::frame_interpolator_supported` reports whether the device takes an interpolator, and
the renderer's start-up log says so beside the spatial and temporal scalers. Nothing else about
frame generation is on for iOS: `gfx::frame_generation_offered` is false there, and
`FRAME_GENERATION_IOS_MISSING` and `METALFX_FRAME_INTERPOLATOR_MISSING` say why.

The inputs are not the problem, and that is worth stating plainly because it was not true
earlier in the branch: `gfx/frame_gen/motion.rs` writes per-vertex object motion (limbs and
spin included) over the camera's, into an `Rgba16Float` texture at the render size, and
`motion.wgsl` converts to UV space with y down (`(then - now) * vec2(0.5, -0.5)`), which is what
`motionVectorScaleX/Y = 1.0` tells the interpolator to expect. `world_post` already keeps the
depth alive for the frame's post passes, and already computes the jitter in pixels and the
camera's near, far and field of view for temporal scaling.

## The blocker

Presentation, and only presentation.

The one implementation Horizon has shows its two frames from a thread of its own:
`frame_gen::Presenter::start` spawns "Frame generation present", and inside it `show` calls
`surface.get_current_texture()`, `window.pre_present_notify()` and `queue.present(target)`
(`gfx/frame_gen.rs`, the `Presenter` block). On iOS that layer is owned by the game's
`UIApplicationMain` frame loop; presenting to it from another thread stalled the surface and
produced black frames, which is why `frame_generation_offered` returns false for
`target_os = "ios"` and why the FSR path stops itself at the first sign of trouble
(`FrameGen::paused`).

Checked against winit 0.30.13 rather than assumed, because the details decide the design:

- `pre_present_notify` is an empty function on iOS (`platform_impl/ios/window.rs`), so it is
  not what stalls; the background thread's `get_current_texture` and `present` are.
- `WindowEvent::RedrawRequested` is delivered from the UIView's `drawRect:`
  (`platform_impl/ios/view.rs`), on the main thread, and `request_redraw` is `setNeedsDisplay`
  on that view (`platform_impl/ios/window.rs`). So a redraw callback can present exactly one
  drawable, and the callbacks arrive at the display's rate as long as something asks for them.
- 120 Hz is already allowed: `ios/project.yml` sets `CADisableMinimumFrameDuration`, and
  `DeviceProfile` carries `maxRefreshRate` from `UIScreen.main.maximumFramesPerSecond`.

The same block is what MetalFX would inherit if it were dropped into `FrameGen::generate` in
place of the WGSL interpolation: the thread, the channel, the sleep pacing, the second
`get_current_texture`. So an integration that reuses that structure is exactly the integration
that is known to break on iOS.

There is a second, smaller gap behind it: the interpolator wants last frame's colour, and
Horizon's world target is one texture reused every frame. Keeping it means a second full-size
colour texture.

And a third, which is why this was not simply written and tried: there is no way in this
environment to tell a working integration from a black screen. No Apple GPU, no simulator, no
Metal driver, no device. A present-path change that cannot be run once is a change that ships a
stalled `CAMetalLayer` to players if it is wrong, which the repository has already had happen
once.

## The design that fits

Present on the render thread, in the callback that already presents, and hold each real frame
for one refresh. No second thread, no second drawable, no change to who owns the layer.

For a renderer at 60 frames a second on a 120 Hz screen, with `n` the frame just finished:

1. refresh `k`: the real frame `n-1` is ready; blit it to the acquired drawable and present.
   Keep its colour as `prevColorTexture` and keep it for the next refresh.
2. while `n` renders, nothing is presented; the layer holds `n-1`.
3. refresh `k+1`: `n` is ready. Set `colorTexture = n`, `prevColorTexture = n-1`, the current
   depth, motion, jitter and camera; `encodeToCommandBuffer` into the generated texture; blit
   that to the drawable and present it.
4. refresh `k+2`: blit `n` itself to the drawable and present. `n` becomes the new
   `prevColorTexture`.

Each refresh gets a new picture, and both presents happen inside a `drawRect:` callback on the
main thread, which is where presenting already works on iOS; the second callback comes from the
display refresh itself, not from a timer. The layer's drawable count does not change either: the
held and generated frames are offscreen wgpu textures, not drawables. The generated frame is temporally
between the two real ones, so it is ahead of repeating `n-1` and behind `n`; the cost is that
`n` is shown one refresh later than it could be, 8.33 ms at 120 Hz, and one render interval on
the interpolated path.

The pieces, in the order they would land:

- `gfx/metalfx.rs`: `FrameInterpolator`, beside `SpatialScaler` and `TemporalScaler` — descriptor
  with `colorTextureFormat`, `depthTextureFormat`, `motionTextureFormat`, `outputTextureFormat`,
  `inputWidth/Height`, `outputWidth/Height`, `setScaler(temporal)` so the upscale and the
  interpolation are one pass, then `newFrameInterpolatorWithDevice:`. `supportsDevice` and the
  format properties decide before that, and a `None` from either keeps the switch off.
- `gfx/frame_gen.rs`: `Gpu` grows `prev: wgpu::Texture` and `generated: wgpu::Texture` beside
  `world`, plus a `pending: Option<wgpu::Texture>` for the frame held between refreshes.
  `Camera` already carries what the property sets need.
- `gfx.rs`: the `fg` gate at `let fg = self.frame_gen.on` learns that frame generation may now
  run without a present thread, and the acquire/present path grows the branch in step 1 and 4:
  present a held texture when there is one, otherwise acquire and present as today.
- `shouldResetHistory` on a dimension change, a resolution-scale change, a shader-pack change, a
  teleport, a respawn, a world change, and the first frame; on anything else the history is the
  previous frame.
- Off by default. `frame_generation_offered` stays false on iOS until a device has run it.

Memory, at the 13-inch iPad Pro M4's 2752 x 2064 (5.68 M pixels): the held and generated frames
are 22.7 MB each at 8 bits, or 45.4 MB each on the HDR path, so 45 to 91 MB on top of the
motion texture the interpolator needs (45.4 MB, already paid when temporal scaling is on). The
renderer's `docs/memory.md` ceiling has room for that, but the switch has to be counted against
it rather than assumed free.

## What would make it safe to ship

In order, and each one needs a device:

1. `frame_interpolator_supported` and the descriptor's format properties on the iPad, in the
   start-up log, for the formats the renderer actually uses (8-bit and 16-bit, reversed depth,
   `Rgba16Float` motion).
2. The interpolator built on the device and `encodeToCommandBuffer` accepted without a
   validation error, on one frame.
3. The two-present pacing on a real `CAMetalLayer`: no stall, no black frame, and
   `horizon-ctl`'s frame times showing the generated frames landing on the refresh they were
   meant for.
4. Latency measured against the switch off, since the whole design trades one refresh for the
   generated frames.
5. The fallback: turning the switch off mid-session, a resolution change, and backgrounding the
   app each leave the renderer presenting normally.

Until 1 and 2 have been seen on hardware, this stays a design. A wrapper that compiles is not
frame generation, and reporting it as such would be the one thing this feature cannot afford.
