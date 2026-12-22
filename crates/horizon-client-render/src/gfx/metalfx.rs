//! MetalFX: Apple's own upscalers, run on the world's rendered picture before the hand and
//! HUD draw over it. A scaler reads the reduced-size world colour texture and writes the
//! output-size one in the same Metal command buffer wgpu encodes the frame into; the post
//! pass then copies that output to the screen.
//!
//! Two scalers are used. Spatial needs the colour texture alone. Temporal additionally
//! reads a depth texture and a per-pixel motion texture at the render size; Horizon's
//! `gfx/world_motion.wgsl` writes the motion by reprojecting each pixel's world position
//! through the camera's previous view-projection, so the vectors are the camera's motion
//! (objects that move on their own still carry none). Frame interpolation is reported
//! separately by [`frame_interpolator_supported`].
//!
//! Nothing here guesses from a chip name: `MTLFXSpatialScalerDescriptor.supportsDevice`
//! answers whether the GPU has the scaler, and a scaler that cannot be created leaves the
//! renderer on its TAA/native path.

// The MetalFX and wgpu-HAL calls are the one place this crate needs `unsafe`; the rest of
// the crate keeps `#![deny(unsafe_code)]` from lib.rs.
#![allow(unsafe_code)]

/// The sizes a spatial upscale uses: the world renders at `internal`, the output is
/// `output`, and `ratio` is output pixels per rendered pixel along each axis.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ResolutionPlan {
    pub output: [u32; 2],
    pub internal: [u32; 2],
}

impl ResolutionPlan {
    /// The plan for a window, its Resolution Scale (percent) and an upscale ratio. The
    /// output is the window at that scale; the internal size is the output divided by the
    /// ratio, never zero.
    pub fn new(window: [u32; 2], resolution_scale: u32, ratio: f32) -> Self {
        let output = window.map(|side| {
            ((side as f32 * resolution_scale as f32 / 100.0).round() as u32).clamp(1, 8192)
        });
        let ratio = ratio.max(1.0);
        let internal = output.map(|side| ((side as f32 / ratio).round() as u32).max(1));
        Self { output, internal }
    }

    /// The ratio actually in use after rounding to whole pixels.
    pub fn ratio(&self) -> f32 {
        self.output[0] as f32 / self.internal[0].max(1) as f32
    }

    /// "1280x720 -> 1920x1080", for the settings screen and the startup log.
    pub fn describe(&self) -> String {
        format!(
            "{}x{} -> {}x{}",
            self.internal[0], self.internal[1], self.output[0], self.output[1]
        )
    }
}

/// Whether the renderer made this run found MetalFX Spatial usable. The settings screen
/// reads it so a device without the scaler shows no switch that cannot work.
static OFFERED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Records what the renderer's device offered, once it has asked.
pub fn record_offer(offered: bool) {
    OFFERED.store(offered, std::sync::atomic::Ordering::Relaxed);
}

/// Whether MetalFX Spatial was offered by the renderer's device.
pub fn offered() -> bool {
    OFFERED.load(std::sync::atomic::Ordering::Relaxed)
}

/// Whether the renderer made this run found MetalFX Temporal usable.
static TEMPORAL_OFFERED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Records what the renderer's device offered for temporal scaling, once it has asked.
pub fn record_temporal_offer(offered: bool) {
    TEMPORAL_OFFERED.store(offered, std::sync::atomic::Ordering::Relaxed);
}

/// Whether MetalFX Temporal was offered by the renderer's device.
pub fn temporal_offered() -> bool {
    TEMPORAL_OFFERED.load(std::sync::atomic::Ordering::Relaxed)
}

/// What the temporal scaler did on the last frame that drew the world, for the settings row:
/// the switch can be on while the scaler is not running.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TemporalState {
    /// The world has not been drawn with the switch on yet.
    Unknown,
    /// The scaler ran: the picture is the device's temporal upscale.
    Running,
    /// The switch is on and the scaler could not be made: Horizon's own path draws instead.
    Failed,
}

static TEMPORAL_STATE: std::sync::atomic::AtomicU8 = std::sync::atomic::AtomicU8::new(0);

/// Records what the temporal scaler did this frame (`TemporalState` as a number).
pub fn record_temporal_state(state: TemporalState) {
    let value = match state {
        TemporalState::Unknown => 0,
        TemporalState::Running => 1,
        TemporalState::Failed => 2,
    };
    TEMPORAL_STATE.store(value, std::sync::atomic::Ordering::Relaxed);
}

/// What the temporal scaler did on the last drawn frame.
pub fn temporal_state() -> TemporalState {
    match TEMPORAL_STATE.load(std::sync::atomic::Ordering::Relaxed) {
        1 => TemporalState::Running,
        2 => TemporalState::Failed,
        _ => TemporalState::Unknown,
    }
}

/// Whether the device can run MetalFX temporal scaling for `format`. The answer comes from
/// MetalFX itself; a device without the scaler keeps Horizon's own TAA/native path.
pub fn temporal_supported(_device: &wgpu::Device, _format: wgpu::TextureFormat) -> bool {
    #[cfg(target_vendor = "apple")]
    {
        imp::temporal_supported(_device, _format)
    }
    #[cfg(not(target_vendor = "apple"))]
    {
        false
    }
}

/// Whether the device can run MetalFX spatial scaling for `format` and these sizes. The
/// answer comes from MetalFX itself; a device without the scaler, or a frame format it does
/// not accept, keeps Horizon's own path.
pub fn spatial_supported(_device: &wgpu::Device, _format: wgpu::TextureFormat) -> bool {
    #[cfg(target_vendor = "apple")]
    {
        imp::spatial_supported(_device, _format)
    }
    #[cfg(not(target_vendor = "apple"))]
    {
        false
    }
}

/// Whether MetalFX frame interpolation is available on this device and OS. This is a
/// report, not a switch: Horizon's present loop still owns pacing and latency, so the
/// interpolator is not enabled here (see `frame_gen`'s iOS gate).
pub fn frame_interpolator_supported(_device: &wgpu::Device) -> bool {
    #[cfg(target_vendor = "apple")]
    {
        imp::frame_interpolator_supported(_device)
    }
    #[cfg(not(target_vendor = "apple"))]
    {
        false
    }
}

/// Why the temporal scaler is not offered, for the settings screen and the log.
pub const TEMPORAL_MISSING: &str = "MetalFX temporal upscaling needs a per-pixel motion \
    texture and depth at the render size, which Horizon's world pass writes and this device \
    or system does not offer MetalFX temporal scaling for.";

/// Why MetalFX frame interpolation is not enabled even where the OS and GPU offer it.
///
/// The inputs are not the problem: the colour, depth and motion textures temporal scaling
/// already hands its scaler are the ones `MTLFXFrameInterpolator` reads. What is missing is a
/// present loop that can put a second drawable on screen inside one display refresh. On iOS
/// winit's `UIApplicationMain` callback owns the `CAMetalLayer` and presents once per callback,
/// and the FSR 3.1 present thread already showed that presenting from another thread stalls the
/// surface and produces black frames.
pub const FRAME_INTERPOLATOR_MISSING: &str = "MetalFX frame interpolation shows a made frame \
    between two real ones, which needs a present loop that can put a second drawable on screen \
    within one display refresh. On iOS the game's UIApplicationMain frame loop owns the \
    CAMetalLayer and presents once per callback; the FSR 3.1 present thread already showed that \
    presenting from another thread stalls the surface and produces black frames. The colour, \
    depth and motion inputs the interpolator reads are the ones MetalFX temporal scaling already \
    writes, so only the present loop blocks it. It stays off instead of risking the frame loop.";

/// The spatial scaler for one output size. Dropping it releases the MetalFX object.
pub struct SpatialScaler {
    #[cfg(target_vendor = "apple")]
    raw:
        objc2::rc::Retained<objc2::runtime::ProtocolObject<dyn objc2_metal_fx::MTLFXSpatialScaler>>,
}

impl SpatialScaler {
    /// A scaler from `color` (the rendered world) to `output` (the screen-size picture), or
    /// `None` when MetalFX does not support this device, format or size.
    pub fn new(
        _device: &wgpu::Device,
        _color: &wgpu::Texture,
        _output: &wgpu::Texture,
        _color_format: wgpu::TextureFormat,
        _output_format: wgpu::TextureFormat,
        _input: [u32; 2],
        _output_size: [u32; 2],
    ) -> Option<Self> {
        #[cfg(target_vendor = "apple")]
        {
            imp::SpatialScaler::new(
                _device,
                _color,
                _output,
                _color_format,
                _output_format,
                _input,
                _output_size,
            )
            .map(|scaler| Self { raw: scaler.raw })
        }
        #[cfg(not(target_vendor = "apple"))]
        {
            None
        }
    }

    /// Encode the upscale into the command buffer wgpu is recording. Answers whether it was
    /// encoded; a false leaves the caller to copy the reduced picture instead.
    pub fn encode(
        &self,
        _encoder: &mut wgpu::CommandEncoder,
        _color: &wgpu::Texture,
        _output: &wgpu::Texture,
    ) -> bool {
        #[cfg(target_vendor = "apple")]
        {
            imp::encode(&self.raw, _encoder, _color, _output)
        }
        #[cfg(not(target_vendor = "apple"))]
        {
            false
        }
    }
}

/// The temporal scaler for one pair of sizes. Dropping it releases the MetalFX object.
///
/// Unlike the spatial scaler it keeps history between frames, so the caller has to pass
/// `reset` on the first frame, after a resize, and whenever the camera or the world was cut.
pub struct TemporalScaler {
    #[cfg(target_vendor = "apple")]
    raw: objc2::rc::Retained<
        objc2::runtime::ProtocolObject<dyn objc2_metal_fx::MTLFXTemporalScaler>,
    >,
}

impl TemporalScaler {
    /// A scaler from `color`, `depth` and `motion` at `input` to `output` at `output_size`,
    /// or `None` when MetalFX does not support this device, format or size.
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        _device: &wgpu::Device,
        _color: &wgpu::Texture,
        _depth: &wgpu::Texture,
        _motion: &wgpu::Texture,
        _output: &wgpu::Texture,
        _color_format: wgpu::TextureFormat,
        _depth_format: wgpu::TextureFormat,
        _motion_format: wgpu::TextureFormat,
        _output_format: wgpu::TextureFormat,
        _input: [u32; 2],
        _output_size: [u32; 2],
    ) -> Option<Self> {
        #[cfg(target_vendor = "apple")]
        {
            imp::TemporalScaler::new(
                _device,
                _color,
                _depth,
                _motion,
                _output,
                _color_format,
                _depth_format,
                _motion_format,
                _output_format,
                _input,
                _output_size,
            )
            .map(|scaler| Self { raw: scaler.raw })
        }
        #[cfg(not(target_vendor = "apple"))]
        {
            None
        }
    }

    /// Encode this frame's upscale into the command buffer wgpu is recording. `jitter` is
    /// the frame's jitter in rendered pixels, y down; `reset` drops the history (a cut, a
    /// resize, or the first frame). Answers whether it was encoded.
    #[allow(clippy::too_many_arguments)]
    pub fn encode(
        &self,
        _encoder: &mut wgpu::CommandEncoder,
        _color: &wgpu::Texture,
        _depth: &wgpu::Texture,
        _motion: &wgpu::Texture,
        _output: &wgpu::Texture,
        _jitter: [f32; 2],
        _reset: bool,
    ) -> bool {
        #[cfg(target_vendor = "apple")]
        {
            imp::temporal_encode(
                &self.raw, _encoder, _color, _depth, _motion, _output, _jitter, _reset,
            )
        }
        #[cfg(not(target_vendor = "apple"))]
        {
            false
        }
    }
}

#[cfg(target_vendor = "apple")]
mod imp {
    use objc2::available;
    use objc2::rc::Retained;
    use objc2::runtime::ProtocolObject;
    use objc2_metal::{MTLDevice, MTLTexture};
    use objc2_metal_fx::{
        MTLFXFrameInterpolatorDescriptor, MTLFXSpatialScaler, MTLFXSpatialScalerBase,
        MTLFXSpatialScalerColorProcessingMode, MTLFXSpatialScalerDescriptor, MTLFXTemporalScaler,
        MTLFXTemporalScalerBase, MTLFXTemporalScalerDescriptor,
    };

    pub(super) fn metal_format(format: wgpu::TextureFormat) -> Option<objc2_metal::MTLPixelFormat> {
        use objc2_metal::MTLPixelFormat;
        Some(match format {
            wgpu::TextureFormat::Bgra8Unorm => MTLPixelFormat::BGRA8Unorm,
            wgpu::TextureFormat::Bgra8UnormSrgb => MTLPixelFormat::BGRA8Unorm_sRGB,
            wgpu::TextureFormat::Rgba8Unorm => MTLPixelFormat::RGBA8Unorm,
            wgpu::TextureFormat::Rgba8UnormSrgb => MTLPixelFormat::RGBA8Unorm_sRGB,
            wgpu::TextureFormat::Rgba16Float => MTLPixelFormat::RGBA16Float,
            // The wide SDR frame (Rgba16Unorm) is deliberately absent: MetalFX spatial has
            // no documented 16-bit unorm path, and asking it to encode one is a crash on
            // some drivers rather than a nil scaler. That frame keeps TAA/native instead.
            _ => return None,
        })
    }

    fn raw_device(device: &wgpu::Device) -> Option<Retained<ProtocolObject<dyn MTLDevice>>> {
        let hal = unsafe { device.as_hal::<wgpu::hal::api::Metal>() }?;
        Some(hal.raw_device().clone())
    }

    pub(super) fn spatial_supported(device: &wgpu::Device, format: wgpu::TextureFormat) -> bool {
        if !available!(ios = 16.0, macos = 13.0) {
            return false;
        }
        if metal_format(format).is_none() {
            return false;
        }
        let Some(raw) = raw_device(device) else {
            return false;
        };
        unsafe { MTLFXSpatialScalerDescriptor::supportsDevice(&raw) }
    }

    pub(super) fn frame_interpolator_supported(device: &wgpu::Device) -> bool {
        // Frame interpolation arrived with iOS 26 / macOS 26; earlier systems have no
        // class to ask, so the availability check comes first.
        if !available!(ios = 26.0, macos = 26.0) {
            return false;
        }
        let Some(raw) = raw_device(device) else {
            return false;
        };
        unsafe { MTLFXFrameInterpolatorDescriptor::supportsDevice(&raw) }
    }

    /// The temporal scaler's input formats. The colour frame must be one MetalFX can read
    /// (the same list the spatial scaler accepts), the depth is Horizon's reversed
    /// `Depth32Float`, and the motion texture is the `Rgba16Float` the motion pass writes.
    fn temporal_formats(
        color_format: wgpu::TextureFormat,
        depth_format: wgpu::TextureFormat,
        motion_format: wgpu::TextureFormat,
    ) -> Option<(
        objc2_metal::MTLPixelFormat,
        objc2_metal::MTLPixelFormat,
        objc2_metal::MTLPixelFormat,
    )> {
        use objc2_metal::MTLPixelFormat;
        let color = metal_format(color_format)?;
        if depth_format != wgpu::TextureFormat::Depth32Float {
            return None;
        }
        if motion_format != wgpu::TextureFormat::Rgba16Float {
            return None;
        }
        Some((
            color,
            MTLPixelFormat::Depth32Float,
            MTLPixelFormat::RGBA16Float,
        ))
    }

    pub(super) fn temporal_supported(device: &wgpu::Device, format: wgpu::TextureFormat) -> bool {
        if !available!(ios = 16.0, macos = 13.0) {
            return false;
        }
        if temporal_formats(
            format,
            wgpu::TextureFormat::Depth32Float,
            wgpu::TextureFormat::Rgba16Float,
        )
        .is_none()
        {
            return false;
        }
        let Some(raw) = raw_device(device) else {
            return false;
        };
        unsafe { MTLFXTemporalScalerDescriptor::supportsDevice(&raw) }
    }

    pub(super) struct TemporalScaler {
        pub(super) raw: Retained<ProtocolObject<dyn MTLFXTemporalScaler>>,
    }

    impl TemporalScaler {
        #[allow(clippy::too_many_arguments)]
        pub(super) fn new(
            device: &wgpu::Device,
            color: &wgpu::Texture,
            depth: &wgpu::Texture,
            motion: &wgpu::Texture,
            output: &wgpu::Texture,
            color_format: wgpu::TextureFormat,
            depth_format: wgpu::TextureFormat,
            motion_format: wgpu::TextureFormat,
            output_format: wgpu::TextureFormat,
            input: [u32; 2],
            output_size: [u32; 2],
        ) -> Option<Self> {
            if !available!(ios = 16.0, macos = 13.0) {
                return None;
            }
            let (color_pixel, depth_pixel, motion_pixel) =
                temporal_formats(color_format, depth_format, motion_format)?;
            let output_pixel = metal_format(output_format)?;
            // As with the spatial scaler, the colour and output textures must share a pixel
            // format; a mismatched descriptor can abort inside MetalFX instead of returning
            // nil.
            if color_pixel != output_pixel {
                return None;
            }
            if input[0] == 0
                || input[1] == 0
                || output_size[0] < input[0]
                || output_size[1] < input[1]
            {
                return None;
            }
            let raw_device = raw_device(device)?;
            if !unsafe { MTLFXTemporalScalerDescriptor::supportsDevice(&raw_device) } {
                return None;
            }
            let descriptor = unsafe { MTLFXTemporalScalerDescriptor::new() };
            unsafe {
                descriptor.setColorTextureFormat(color_pixel);
                descriptor.setDepthTextureFormat(depth_pixel);
                descriptor.setMotionTextureFormat(motion_pixel);
                descriptor.setOutputTextureFormat(output_pixel);
                descriptor.setInputWidth(input[0] as usize);
                descriptor.setInputHeight(input[1] as usize);
                descriptor.setOutputWidth(output_size[0] as usize);
                descriptor.setOutputHeight(output_size[1] as usize);
            }
            let raw = unsafe { descriptor.newTemporalScalerWithDevice(&raw_device) }?;
            let color_hal = unsafe { color.as_hal::<wgpu::hal::api::Metal>() }?;
            let depth_hal = unsafe { depth.as_hal::<wgpu::hal::api::Metal>() }?;
            let motion_hal = unsafe { motion.as_hal::<wgpu::hal::api::Metal>() }?;
            let output_hal = unsafe { output.as_hal::<wgpu::hal::api::Metal>() }?;
            let usages = unsafe {
                (
                    raw.colorTextureUsage(),
                    raw.depthTextureUsage(),
                    raw.motionTextureUsage(),
                    raw.outputTextureUsage(),
                )
            };
            log::info!(
                "Horizon renderer: MetalFX temporal {input:?} -> {output_size:?}, color {color_format:?}, depth {depth_format:?}, motion {motion_format:?}, usage {usages:?}"
            );
            // A texture without a usage bit the scaler asks for fails inside MetalFX, where
            // the error is a device abort rather than a nil scaler. Check first.
            let color_ok = color_hal.raw_handle().usage().contains(usages.0);
            let depth_ok = depth_hal.raw_handle().usage().contains(usages.1);
            let motion_ok = motion_hal.raw_handle().usage().contains(usages.2);
            let output_ok = output_hal.raw_handle().usage().contains(usages.3);
            if !color_ok || !depth_ok || !motion_ok || !output_ok {
                log::warn!(
                    "Horizon renderer: MetalFX temporal textures lack the required usage ({usages:?}); using Horizon's own path"
                );
                return None;
            }
            unsafe {
                raw.setInputContentWidth(input[0] as usize);
                raw.setInputContentHeight(input[1] as usize);
                raw.setColorTexture(Some(color_hal.raw_handle()));
                raw.setDepthTexture(Some(depth_hal.raw_handle()));
                raw.setMotionTexture(Some(motion_hal.raw_handle()));
                raw.setOutputTexture(Some(output_hal.raw_handle()));
                // The motion pass writes normalized texture-space vectors, so the scaler
                // multiplies them back into the input texture's pixels.
                raw.setMotionVectorScaleX(input[0] as f32);
                raw.setMotionVectorScaleY(input[1] as f32);
                // Horizon's projection is reversed (near plane at `far`), so zero is the
                // farthest depth.
                raw.setDepthReversed(true);
            }
            Some(Self { raw })
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub(super) fn temporal_encode(
        raw: &Retained<ProtocolObject<dyn MTLFXTemporalScaler>>,
        encoder: &mut wgpu::CommandEncoder,
        color: &wgpu::Texture,
        depth: &wgpu::Texture,
        motion: &wgpu::Texture,
        output: &wgpu::Texture,
        jitter: [f32; 2],
        reset: bool,
    ) -> bool {
        let Some(color_hal) = (unsafe { color.as_hal::<wgpu::hal::api::Metal>() }) else {
            return false;
        };
        let Some(depth_hal) = (unsafe { depth.as_hal::<wgpu::hal::api::Metal>() }) else {
            return false;
        };
        let Some(motion_hal) = (unsafe { motion.as_hal::<wgpu::hal::api::Metal>() }) else {
            return false;
        };
        let Some(output_hal) = (unsafe { output.as_hal::<wgpu::hal::api::Metal>() }) else {
            return false;
        };
        unsafe {
            raw.setColorTexture(Some(color_hal.raw_handle()));
            raw.setDepthTexture(Some(depth_hal.raw_handle()));
            raw.setMotionTexture(Some(motion_hal.raw_handle()));
            raw.setOutputTexture(Some(output_hal.raw_handle()));
            raw.setJitterOffsetX(jitter[0]);
            raw.setJitterOffsetY(jitter[1]);
            raw.setReset(reset);
        }
        unsafe {
            encoder.as_hal_mut::<wgpu::hal::api::Metal, _, _>(|hal| {
                let Some(command_buffer) = hal.and_then(|hal| hal.raw_command_buffer()) else {
                    return false;
                };
                raw.encodeToCommandBuffer(command_buffer);
                true
            })
        }
    }

    pub(super) struct SpatialScaler {
        pub(super) raw: Retained<ProtocolObject<dyn MTLFXSpatialScaler>>,
    }

    impl SpatialScaler {
        pub(super) fn new(
            device: &wgpu::Device,
            color: &wgpu::Texture,
            output: &wgpu::Texture,
            color_format: wgpu::TextureFormat,
            output_format: wgpu::TextureFormat,
            input: [u32; 2],
            output_size: [u32; 2],
        ) -> Option<Self> {
            if !available!(ios = 16.0, macos = 13.0) {
                return None;
            }
            let pixel_format = metal_format(color_format)?;
            let output_pixel_format = metal_format(output_format)?;
            // Apple's spatial scaler requires the input and output textures to use the same
            // pixel format. A mismatched descriptor can abort inside MetalFX instead of
            // returning nil, so refuse it here and let the caller keep TAA/native.
            if pixel_format != output_pixel_format {
                return None;
            }
            if input[0] == 0
                || input[1] == 0
                || output_size[0] < input[0]
                || output_size[1] < input[1]
            {
                return None;
            }
            let raw_device = raw_device(device)?;
            if !unsafe { MTLFXSpatialScalerDescriptor::supportsDevice(&raw_device) } {
                return None;
            }
            let descriptor = unsafe { MTLFXSpatialScalerDescriptor::new() };
            unsafe {
                descriptor.setColorTextureFormat(pixel_format);
                descriptor.setOutputTextureFormat(output_pixel_format);
                descriptor.setInputWidth(input[0] as usize);
                descriptor.setInputHeight(input[1] as usize);
                descriptor.setOutputWidth(output_size[0] as usize);
                descriptor.setOutputHeight(output_size[1] as usize);
                descriptor.setColorProcessingMode(match color_format {
                    // HDR values go past 1.0; MetalFX's HDR mode tone maps them reversibly.
                    wgpu::TextureFormat::Rgba16Float => MTLFXSpatialScalerColorProcessingMode::HDR,
                    // The wide SDR frame stays in [0, 1], but is linear, not sRGB.
                    wgpu::TextureFormat::Rgba16Unorm => {
                        MTLFXSpatialScalerColorProcessingMode::Linear
                    }
                    _ => MTLFXSpatialScalerColorProcessingMode::Perceptual,
                });
            }
            let raw = unsafe { descriptor.newSpatialScalerWithDevice(&raw_device) }?;
            log::info!(
                "Horizon renderer: MetalFX spatial {input:?} -> {output_size:?}, color {color_format:?}, output {output_format:?}"
            );
            // Fail early if the textures wgpu made cannot carry the usages MetalFX needs;
            // the caller then keeps its own copy path instead of presenting a black frame.
            let color_hal = unsafe { color.as_hal::<wgpu::hal::api::Metal>() }?;
            let output_hal = unsafe { output.as_hal::<wgpu::hal::api::Metal>() }?;
            // The scaler tells us the minimum usage bits its textures need. Check them
            // before encoding: a texture without render-target or shader-read usage would
            // otherwise fail inside MetalFX, where the error is a device abort.
            let color_usage = unsafe { raw.colorTextureUsage() };
            let output_usage = unsafe { raw.outputTextureUsage() };
            log::info!(
                "Horizon renderer: MetalFX texture usage color {color_usage:?}, output {output_usage:?}"
            );
            if !unsafe { color_hal.raw_handle() }
                .usage()
                .contains(color_usage)
                || !unsafe { output_hal.raw_handle() }
                    .usage()
                    .contains(output_usage)
            {
                log::warn!(
                    "Horizon renderer: MetalFX textures lack the required usage (color {color_usage:?}, output {output_usage:?}); using Horizon's own path"
                );
                return None;
            }
            unsafe {
                raw.setInputContentWidth(input[0] as usize);
                raw.setInputContentHeight(input[1] as usize);
                raw.setColorTexture(Some(color_hal.raw_handle()));
                raw.setOutputTexture(Some(output_hal.raw_handle()));
            }
            Some(Self { raw })
        }
    }

    pub(super) fn encode(
        raw: &Retained<ProtocolObject<dyn MTLFXSpatialScaler>>,
        encoder: &mut wgpu::CommandEncoder,
        color: &wgpu::Texture,
        output: &wgpu::Texture,
    ) -> bool {
        let Some(color_hal) = (unsafe { color.as_hal::<wgpu::hal::api::Metal>() }) else {
            return false;
        };
        let Some(output_hal) = (unsafe { output.as_hal::<wgpu::hal::api::Metal>() }) else {
            return false;
        };
        unsafe {
            raw.setColorTexture(Some(color_hal.raw_handle()));
            raw.setOutputTexture(Some(output_hal.raw_handle()));
        }
        unsafe {
            encoder.as_hal_mut::<wgpu::hal::api::Metal, _, _>(|hal| {
                let Some(command_buffer) = hal.and_then(|hal| hal.raw_command_buffer()) else {
                    return false;
                };
                raw.encodeToCommandBuffer(command_buffer);
                true
            })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// 720p internal -> 1080p output, the example the feature is specified with.
    #[test]
    fn a_1080p_output_at_quality_renders_720p() {
        let plan = ResolutionPlan::new([1920, 1080], 100, 1.5);
        assert_eq!(plan.output, [1920, 1080]);
        assert_eq!(plan.internal, [1280, 720]);
        assert_eq!(plan.ratio(), 1.5);
        assert_eq!(plan.describe(), "1280x720 -> 1920x1080");
    }

    /// Native resolution keeps the internal size equal to the output.
    #[test]
    fn native_has_one_pixel_in_for_one_out() {
        let plan = ResolutionPlan::new([1280, 720], 100, 1.0);
        assert_eq!(plan.output, plan.internal);
        assert_eq!(plan.ratio(), 1.0);
    }

    /// The Resolution Scale moves the output, and the upscaler still divides it.
    #[test]
    fn resolution_scale_moves_the_output_and_the_internal_size_follows() {
        let plan = ResolutionPlan::new([1920, 1080], 75, 2.0);
        assert_eq!(plan.output, [1440, 810]);
        assert_eq!(plan.internal, [720, 405]);
        // Tiny windows never produce a zero-sized texture.
        let tiny = ResolutionPlan::new([1, 1], 50, 3.0);
        assert_eq!(tiny.internal, [1, 1]);
    }

    /// A ratio below one never enlarges the internal picture: native is the floor.
    #[test]
    fn a_ratio_below_one_is_native() {
        let plan = ResolutionPlan::new([800, 600], 100, 0.5);
        assert_eq!(plan.internal, [800, 600]);
    }
}
