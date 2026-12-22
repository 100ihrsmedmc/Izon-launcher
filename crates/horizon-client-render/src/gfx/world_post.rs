//! Resolution scale, FXAA and TAA (Horizon settings): the world renders into its
//! own target at the scaled size, then one full-screen pass copies or
//! anti-aliases it onto the screen, under the hand and HUD. With none on,
//! the world renders straight to the screen.
//!
//! TAA jitters the world's projection by a sub-pixel offset each frame and blends
//! the frame into a history reprojected through the depth buffer: its motion
//! vectors are the camera's, so what moves on its own leans on the neighbourhood
//! clamp alone.

use glam::{DMat4, DVec3, Mat4, Vec2};

/// The least a world is scaled to when memory runs out.
const MIN_SCALE: f32 = 0.25;
/// The TAA history format: 8 bits would band as frames accumulate.
const HISTORY_FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Rgba16Float;

struct WorldTarget {
    size: [u32; 2],
    /// The size the upscaler shows, or `size` when nothing upscales. Kept so a resize
    /// rebuilds the target instead of reusing an upscaler made for the old output.
    output: [u32; 2],
    color: wgpu::TextureView,
    /// The same texture `color` views, kept for MetalFX, which reads the MTLTexture.
    color_texture: wgpu::Texture,
    depth: wgpu::TextureView,
    /// The same texture `depth` views, kept for MetalFX temporal's depth input.
    depth_texture: wgpu::Texture,
    group: wgpu::BindGroup,
    taa: Option<History>,
    /// MetalFX's output-size picture and the scaler that writes it (`None`: no MetalFX).
    metalfx: Option<MetalFxTarget>,
    /// MetalFX temporal's output, the motion texture its shader fills, and its scaler.
    metalfx_temporal: Option<MetalFxTemporalTarget>,
}

/// The spatial upscaler's output for one size, and the bindings that copy it to the screen.
struct MetalFxTarget {
    scaler: super::metalfx::SpatialScaler,
    output: wgpu::Texture,
    show: wgpu::BindGroup,
}

/// The temporal upscaler's per-size state: the motion texture `world_motion.wgsl` fills,
/// the output it writes, and the bindings that show it.
struct MetalFxTemporalTarget {
    scaler: super::metalfx::TemporalScaler,
    motion: wgpu::Texture,
    motion_view: wgpu::TextureView,
    motion_group: wgpu::BindGroup,
    output: wgpu::Texture,
    show: wgpu::BindGroup,
}

/// `world_motion.wgsl`'s `Motion`.
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct MotionUniform {
    reproject: [[f32; 4]; 4],
    jitter: [f32; 4],
}

/// The motion pass: its pipeline and the uniform buffer one frame's camera fills.
struct MotionResources {
    layout: wgpu::BindGroupLayout,
    pipeline: wgpu::RenderPipeline,
    uniform: wgpu::Buffer,
}

/// TAA's two history textures at the output size (the world's, times the upscale), written
/// in turn: `resolve[i]` writes `history[i]` from the world and `history[1 - i]`; `show[i]`
/// copies `history[i]` to the screen.
struct History {
    size: [u32; 2],
    history: [wgpu::TextureView; 2],
    resolve: [wgpu::BindGroup; 2],
    show: [wgpu::BindGroup; 2],
}

/// `world_post.wgsl`'s `Taa`.
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct TaaUniform {
    /// This frame's unjittered clip space to the previous frame's.
    reproject: [[f32; 4]; 4],
    /// xy: this frame's jitter in clip space; z: 1 when the history is unusable.
    jitter: [f32; 4],
}

/// TAA's GPU resources, absent when the device cannot compile the shader.
struct TaaResources {
    layout: wgpu::BindGroupLayout,
    pipeline: wgpu::RenderPipeline,
    uniform: wgpu::Buffer,
}

/// One frame handed to an upscaler backend: the jittered world at `render_size` and what
/// it needs to rebuild it at `output_size`. The motion is the camera's alone (`reproject`);
/// objects that move on their own carry no motion vectors yet.
// Only TAA reads it so far; a vendor backend reads the rest (#12918).
#[allow(dead_code)]
pub(super) struct UpscaleFrame<'a> {
    /// The world's colour, rendered with this frame's jitter.
    pub color: &'a wgpu::TextureView,
    /// The world's depth, at `render_size`.
    pub depth: &'a wgpu::TextureView,
    pub render_size: [u32; 2],
    pub output_size: [u32; 2],
    /// The jitter in clip space, as added to the projection.
    pub jitter_clip: [f32; 2],
    /// The same jitter in rendered pixels, y down.
    pub jitter_pixels: [f32; 2],
    /// This frame's unjittered clip space to the previous frame's.
    pub reproject: [[f32; 4]; 4],
    /// The history is unusable: a cut, a resize, a frame without the upscaler.
    pub reset: bool,
    /// Frames jittered so far.
    pub index: u32,
}

/// Something that turns the jittered low-resolution world into the output picture.
/// TAA (`TaaResources`) is the only backend; `Target` is the per-size state a backend
/// keeps beside the world target (TAA's history textures).
pub(super) trait UpscalerBackend {
    type Target;
    /// The name its GPU timing is shown under.
    fn name(&self) -> &'static str;
    /// Write this frame's output and return the bind group that shows it (`draw_onto`).
    fn resolve<'t>(
        &self,
        queue: &wgpu::Queue,
        encoder: &mut wgpu::CommandEncoder,
        frame: &UpscaleFrame<'_>,
        target: &'t Self::Target,
        timing: Option<&mut super::pack_timing::PassTiming>,
    ) -> &'t wgpu::BindGroup;
}

impl UpscalerBackend for TaaResources {
    type Target = History;

    fn name(&self) -> &'static str {
        "TAA"
    }

    fn resolve<'t>(
        &self,
        queue: &wgpu::Queue,
        encoder: &mut wgpu::CommandEncoder,
        frame: &UpscaleFrame<'_>,
        taa: &'t History,
        timing: Option<&mut super::pack_timing::PassTiming>,
    ) -> &'t wgpu::BindGroup {
        // The resolve bind group already samples `frame.color` and `frame.depth`.
        let i = (frame.index % 2) as usize;
        let uniform = TaaUniform {
            reproject: frame.reproject,
            jitter: [
                frame.jitter_clip[0],
                frame.jitter_clip[1],
                if frame.reset { 1.0 } else { 0.0 },
                0.0,
            ],
        };
        queue.write_buffer(&self.uniform, 0, bytemuck::bytes_of(&uniform));
        let attachments = [Some(wgpu::RenderPassColorAttachment {
            view: &taa.history[i],
            resolve_target: None,
            depth_slice: None,
            ops: wgpu::Operations {
                load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                store: wgpu::StoreOp::Store,
            },
        })];
        let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("Horizon TAA"),
            timestamp_writes: timing.and_then(|t| t.writes(self.name())),
            color_attachments: &attachments,
            ..Default::default()
        });
        pass.set_pipeline(&self.pipeline);
        pass.set_bind_group(0, &taa.resolve[i], &[]);
        pass.draw(0..3, 0..1);
        drop(pass);
        &taa.show[i]
    }
}

pub struct Post {
    layout: wgpu::BindGroupLayout,
    sampler: wgpu::Sampler,
    copy: wgpu::RenderPipeline,
    fxaa: wgpu::RenderPipeline,
    /// Contrast-adaptive sharpening of TAA's upscaled picture: the jittered frames are
    /// spread over more output pixels, and the blend softens edges.
    sharpen: wgpu::RenderPipeline,
    /// The strength `sharpen` was built with (`set_sharpness`), and what rebuilding it takes.
    sharpness: f32,
    shader: wgpu::ShaderModule,
    pipeline_layout: wgpu::PipelineLayout,
    format: wgpu::TextureFormat,
    /// World resolution relative to the window (0.5..=2.0).
    pub scale: f32,
    pub antialias: bool,
    pub taa: bool,
    /// Output pixels per rendered pixel while TAA or MetalFX is on (1: native): the world
    /// renders this much smaller and the upscaler rebuilds it at the resolution scale's size.
    pub upscale: f32,
    /// MetalFX Spatial, where the player picked it and the device offers it.
    pub metal_fx: bool,
    /// MetalFX Temporal, where the player picked it and the device offers it.
    pub metal_fx_temporal: bool,
    /// Whether this device can run MetalFX for the frame's format, asked once at creation.
    metal_fx_available: bool,
    /// Whether this device can run MetalFX temporal for the frame's format, asked once at creation.
    metal_fx_temporal_available: bool,
    /// A scaler that could not be made: the run keeps Horizon's own path, without retrying
    /// every resize.
    metalfx_failed: bool,
    /// A temporal scaler that could not be made: the same fallback as `metalfx_failed`.
    metalfx_temporal_failed: bool,
    /// The motion pass's pipeline and uniform buffer, made when the device offers temporal.
    motion: Option<MotionResources>,
    /// TAA runs this frame (`jitter`): not on the title screen or under a shader pack.
    taa_on: bool,
    /// This frame jittered, through TAA or MetalFX temporal: `jitter_pixels` is this frame's.
    jitter_on: bool,
    target: Option<WorldTarget>,
    taa_resources: Option<TaaResources>,
    /// Frames jittered so far (the Halton index), and which history the next resolve writes.
    taa_frame: u32,
    /// The last TAA frame's unjittered `view_proj` and camera, `None` once a frame ran without it.
    taa_previous: Option<(DMat4, DVec3)>,
    taa_this_frame: TaaUniform,
    light_key: Option<(bool, [f32; 4], [f32; 4], [[f32; 4]; 2])>,
}

impl Post {
    pub fn new(device: &wgpu::Device, format: wgpu::TextureFormat) -> Self {
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("Horizon post"),
            source: wgpu::ShaderSource::Wgsl(include_str!("../world_post.wgsl").into()),
        });
        let layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("Horizon post bindings"),
            entries: &[
                wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture {
                        sample_type: wgpu::TextureSampleType::Float { filterable: true },
                        view_dimension: wgpu::TextureViewDimension::D2,
                        multisampled: false,
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 1,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering),
                    count: None,
                },
            ],
        });
        let texture = |binding, sample_type| wgpu::BindGroupLayoutEntry {
            binding,
            visibility: wgpu::ShaderStages::FRAGMENT,
            ty: wgpu::BindingType::Texture {
                sample_type,
                view_dimension: wgpu::TextureViewDimension::D2,
                multisampled: false,
            },
            count: None,
        };
        let float = wgpu::TextureSampleType::Float { filterable: true };
        let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("Horizon post"),
            bind_group_layouts: &[Some(&layout)],
            ..Default::default()
        });
        let pipeline = |entry: &str, layout: &wgpu::PipelineLayout, format| {
            device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some("Horizon post"),
                layout: Some(layout),
                vertex: wgpu::VertexState {
                    module: &shader,
                    entry_point: Some("vs_post"),
                    compilation_options: Default::default(),
                    buffers: &[],
                },
                primitive: Default::default(),
                depth_stencil: None,
                multisample: Default::default(),
                fragment: Some(wgpu::FragmentState {
                    module: &shader,
                    entry_point: Some(entry),
                    compilation_options: Default::default(),
                    targets: &[Some(wgpu::ColorTargetState {
                        format,
                        blend: None,
                        write_mask: wgpu::ColorWrites::ALL,
                    })],
                }),
                multiview_mask: None,
                cache: crate::gfx::pipeline_cache::current(),
            })
        };
        let taa_resources = {
            let taa_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
                label: Some("Horizon TAA bindings"),
                entries: &[
                    texture(0, float),
                    wgpu::BindGroupLayoutEntry {
                        binding: 1,
                        visibility: wgpu::ShaderStages::FRAGMENT,
                        ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Filtering),
                        count: None,
                    },
                    texture(2, float),
                    // A depth view through an unfilterable float binding: the
                    // texel is the same, and the GLSL backend can read it.
                    texture(3, wgpu::TextureSampleType::Float { filterable: false }),
                    wgpu::BindGroupLayoutEntry {
                        binding: 4,
                        visibility: wgpu::ShaderStages::FRAGMENT,
                        ty: wgpu::BindingType::Buffer {
                            ty: wgpu::BufferBindingType::Uniform,
                            has_dynamic_offset: false,
                            min_binding_size: None,
                        },
                        count: None,
                    },
                ],
            });
            let taa_pipeline_layout =
                device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
                    label: Some("Horizon TAA"),
                    bind_group_layouts: &[Some(&taa_layout)],
                    ..Default::default()
                });
            let validation = device.push_error_scope(wgpu::ErrorFilter::Validation);
            let internal = device.push_error_scope(wgpu::ErrorFilter::Internal);
            let taa_pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some("Horizon TAA"),
                layout: Some(&taa_pipeline_layout),
                vertex: wgpu::VertexState {
                    module: &shader,
                    entry_point: Some("vs_post"),
                    compilation_options: Default::default(),
                    buffers: &[],
                },
                primitive: Default::default(),
                depth_stencil: None,
                multisample: Default::default(),
                fragment: Some(wgpu::FragmentState {
                    module: &shader,
                    entry_point: Some("fs_taa"),
                    compilation_options: Default::default(),
                    targets: &[Some(wgpu::ColorTargetState {
                        format: HISTORY_FORMAT,
                        blend: None,
                        write_mask: wgpu::ColorWrites::ALL,
                    })],
                }),
                multiview_mask: None,
                cache: crate::gfx::pipeline_cache::current(),
            });
            let internal = pollster::block_on(internal.pop());
            match internal.or(pollster::block_on(validation.pop())) {
                None => {
                    let uniform = device.create_buffer(&wgpu::BufferDescriptor {
                        label: Some("Horizon TAA"),
                        size: std::mem::size_of::<TaaUniform>() as u64,
                        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
                        mapped_at_creation: false,
                    });
                    Some(TaaResources {
                        layout: taa_layout,
                        pipeline: taa_pipeline,
                        uniform,
                    })
                }
                Some(e) => {
                    log::warn!("Horizon renderer: temporal anti-aliasing unavailable ({e})");
                    None
                }
            }
        };
        let sampler = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("Horizon post"),
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            ..Default::default()
        });
        let metal_fx_temporal_available = super::metalfx::temporal_supported(device, format);
        let motion = metal_fx_temporal_available
            .then(|| motion_resources(device))
            .flatten();
        Self {
            shader: shader.clone(),
            pipeline_layout: pipeline_layout.clone(),
            copy: pipeline("fs_copy", &pipeline_layout, format),
            fxaa: pipeline("fs_fxaa", &pipeline_layout, format),
            sharpen: sharpen_pipeline(device, &shader, &pipeline_layout, format, 0.85),
            sharpness: 0.85,
            layout,
            sampler,
            format,
            scale: 1.0,
            antialias: false,
            taa: false,
            upscale: 1.0,
            metal_fx: false,
            metal_fx_temporal: false,
            metal_fx_available: super::metalfx::spatial_supported(device, format),
            metal_fx_temporal_available,
            metalfx_failed: false,
            metalfx_temporal_failed: false,
            motion,
            taa_on: false,
            jitter_on: false,
            target: None,
            taa_resources,
            taa_frame: 0,
            taa_previous: None,
            taa_this_frame: bytemuck::Zeroable::zeroed(),
            light_key: None,
        }
    }

    // History stores baked light, so a change must reject it before jitter records the next frame.
    pub(super) fn baked_light(
        &mut self,
        gain: bool,
        settings: [f32; 4],
        gains: [f32; 4],
        windows: [[f32; 4]; 2],
    ) {
        // These uniforms do not change baked colour without gain. Keep compatibility
        // history stable when only its final display settings change.
        let key = Some(if gain {
            (true, settings, gains, windows)
        } else {
            (false, [0.0; 4], [0.0; 4], [[0.0; 4]; 2])
        });
        if self.light_key != key {
            self.taa_previous = None;
            self.light_key = key;
        }
    }

    /// Whether TAA is supported on this GPU/backend.
    pub fn supports_taa(&self) -> bool {
        self.taa_resources.is_some()
    }

    /// Whether MetalFX is doing the upscale this frame: picked, offered by the device, and
    /// no scaler has failed yet.
    fn metalfx_on(&self) -> bool {
        self.metal_fx && self.metal_fx_available && !self.metalfx_failed
    }

    /// Whether MetalFX temporal is doing the upscale this frame, on the same terms.
    fn metalfx_temporal_on(&self) -> bool {
        self.metal_fx_temporal
            && self.metal_fx_temporal_available
            && !self.metalfx_temporal_failed
            && self.motion.is_some()
    }

    /// Whether this frame's world pass jitters for MetalFX temporal. It jitters for the
    /// scaler whatever draws the world: a shader pack turns TAA off, but the temporal scaler
    /// undoes its own jitter, and without it the history smears a still picture.
    pub fn metalfx_temporal_wants_jitter(&self) -> bool {
        self.metalfx_temporal_on()
    }

    /// The world's rendered size and the size it is shown at (TAA's history or MetalFX's
    /// output).
    fn sizes(&self, window: [u32; 2]) -> ([u32; 2], [u32; 2]) {
        let upscale = if self.metalfx_on() || self.metalfx_temporal_on() || self.taa_on {
            self.upscale
        } else {
            1.0
        };
        self.sizes_with_upscale(window, upscale)
    }

    fn sizes_with_upscale(&self, window: [u32; 2], upscale: f32) -> ([u32; 2], [u32; 2]) {
        let output = window.map(|v| ((v as f32 * self.scale).round() as u32).clamp(1, 8192));
        (
            output.map(|v| ((v as f32 / upscale).round() as u32).max(1)),
            output,
        )
    }

    /// The next TAA frame's input size, even before its first jitter or resize.
    pub(super) fn taa_render_size(&self, window: [u32; 2]) -> [u32; 2] {
        self.sizes_with_upscale(window, self.upscale).0
    }

    /// TAA's sub-pixel jitter this frame, as a clip-space matrix to multiply into the
    /// world's projection (identity while `on` is false); `view_proj` is the unjittered
    /// projection, relative to `camera`. Call it before `prepare`, once per frame.
    pub fn jitter(&mut self, window: [u32; 2], on: bool, view_proj: Mat4, camera: DVec3) -> Mat4 {
        // MetalFX temporal needs the same sub-pixel jitter TAA does: it is what the
        // scaler undoes when it rebuilds the picture. The two never run together.
        let temporal = on && self.metalfx_temporal_on();
        self.taa_on =
            on && self.taa && self.taa_resources.is_some() && !self.metalfx_on() && !temporal;
        self.jitter_on = self.taa_on || temporal;
        if !self.jitter_on {
            self.taa_previous = None;
            return Mat4::IDENTITY;
        }
        self.taa_frame = self.taa_frame.wrapping_add(1);
        let (size, _) = self.sizes(window);
        // Halton (2, 3) over 8 frames per output pixel (FSR's count), in rendered
        // pixels around the centre.
        let phases = (8.0 * self.upscale * self.upscale).ceil() as u32;
        let i = self.taa_frame % phases + 1;
        let offset = Vec2::new(halton(i, 2), halton(i, 3)) - 0.5;
        let jitter = offset * 2.0 / Vec2::new(size[0] as f32, size[1] as f32);
        let current = view_proj.as_dmat4();
        let (reproject, reset) = match self.taa_previous {
            Some((previous, previous_camera)) => (
                reprojection(previous, previous_camera, current, camera),
                0.0,
            ),
            None => (DMat4::IDENTITY, 1.0),
        };
        self.taa_previous = Some((current, camera));
        self.taa_this_frame = TaaUniform {
            reproject: reproject.as_mat4().to_cols_array_2d(),
            jitter: [jitter.x, jitter.y, reset, 0.0],
        };
        Mat4::from_translation(jitter.extend(0.0))
    }

    /// Whether this frame's depth must outlive the world pass: TAA and MetalFX temporal
    /// both read it afterwards.
    pub fn reads_depth(&self) -> bool {
        self.jitter_on
    }

    /// This frame's jitter in rendered pixels, y down (FSR's `jitterOffset`); zero
    /// without TAA or MetalFX temporal.
    pub fn jitter_pixels(&self) -> [f32; 2] {
        let Some(size) = self.size().filter(|_| self.jitter_on) else {
            return [0.0; 2];
        };
        let j = self.taa_this_frame.jitter;
        [j[0] * size[0] as f32 * 0.5, -j[1] * size[1] as f32 * 0.5]
    }

    /// The world's colour and depth targets this frame, or `None` to draw
    /// it straight to the screen.
    /// `always`: a target even at scale 1 without anti-aliasing (a shader pack reads it).
    pub fn prepare(
        &mut self,
        device: &wgpu::Device,
        window: [u32; 2],
        always: bool,
    ) -> Option<(wgpu::TextureView, wgpu::TextureView)> {
        if self.scale == 1.0
            && !self.antialias
            && !self.taa_on
            && !self.metalfx_on()
            && !self.metalfx_temporal_on()
            && !always
        {
            self.target = None;
            return None;
        }
        // The old target goes first: a slider drag would otherwise hold the old and the new
        // targets together, and the sum is what runs a small GPU out of memory.
        loop {
            let (size, output) = self.sizes(window);
            let upscaled =
                (self.taa_on || self.metalfx_on() || self.metalfx_temporal_on()).then_some(output);
            if self.target.as_ref().is_some_and(|t| {
                t.size == size
                    && t.output == output
                    && t.metalfx.is_some() == self.metalfx_on()
                    && t.metalfx_temporal.is_some() == self.metalfx_temporal_on()
            }) {
                break;
            }
            self.target = None;
            // Errors raised are fatal, so catch an out-of-memory one and scale down. A texture
            // that failed is invalid, so its view fails validation too: catch that as well.
            let validation = device.push_error_scope(wgpu::ErrorFilter::Validation);
            let memory = device.push_error_scope(wgpu::ErrorFilter::OutOfMemory);
            let target = self.build_target(device, size, upscaled);
            let error = pollster::block_on(memory.pop()).or(pollster::block_on(validation.pop()));
            if error.is_none() {
                // New textures: no history yet.
                self.taa_this_frame.jitter[2] = 1.0;
                self.target = Some(target);
                break;
            }
            drop(target);
            if self.scale <= MIN_SCALE {
                log::warn!(
                    "Horizon renderer: no video memory for the scaled world at {size:?} ({}); drawing at the window's size",
                    error.map_or_else(String::new, |e| e.to_string())
                );
                self.scale = 1.0;
                self.target = None;
                return None;
            }
            let reduced = (self.scale * 0.75).max(MIN_SCALE);
            log::warn!(
                "Horizon renderer: out of video memory for the scaled world at {size:?}; resolution scale {:.2} -> {reduced:.2} ({})",
                self.scale,
                error.map_or_else(String::new, |e| e.to_string())
            );
            self.scale = reduced;
            if self.scale == 1.0 && !self.antialias && !self.taa_on && !always {
                return None;
            }
        }
        // What the scaler did this frame, for the settings row: a switch that is on while
        // the device refused the scaler must not read as if it were running.
        if let Some(target) = &self.target {
            super::metalfx::record_temporal_state(if target.metalfx_temporal.is_some() {
                super::metalfx::TemporalState::Running
            } else if self.metal_fx_temporal {
                super::metalfx::TemporalState::Failed
            } else {
                super::metalfx::TemporalState::Unknown
            });
        }
        self.target
            .as_ref()
            .map(|t| (t.color.clone(), t.depth.clone()))
    }

    /// The world's colour and depth targets at `size`, and TAA's history when `history_size`
    /// is set.
    fn build_target(
        &mut self,
        device: &wgpu::Device,
        size: [u32; 2],
        history_size: Option<[u32; 2]>,
    ) -> WorldTarget {
        {
            let make_tex = |label, size: [u32; 2], format, usage| {
                device.create_texture(&wgpu::TextureDescriptor {
                    label: Some(label),
                    size: wgpu::Extent3d {
                        width: size[0],
                        height: size[1],
                        depth_or_array_layers: 1,
                    },
                    mip_level_count: 1,
                    sample_count: 1,
                    dimension: wgpu::TextureDimension::D2,
                    format,
                    usage,
                    view_formats: &[],
                })
            };
            // COPY_SRC: a native pack's material stage reads copies of them (`opaque_depth`,
            // `opaque_color`).
            let sampled = wgpu::TextureUsages::RENDER_ATTACHMENT
                | wgpu::TextureUsages::TEXTURE_BINDING
                | wgpu::TextureUsages::COPY_SRC;
            let color_texture = make_tex("Scaled world", size, self.format, sampled);
            let color = color_texture.create_view(&Default::default());
            // TEXTURE_BINDING: occlusion culling, TAA and the motion pass read it.
            let depth_texture = make_tex(
                "Scaled world depth",
                size,
                wgpu::TextureFormat::Depth32Float,
                sampled | wgpu::TextureUsages::COPY_SRC,
            );
            let depth = depth_texture.create_view(&Default::default());
            let group = self.bind(device, &color);
            // MetalFX replaces TAA for this target: its history textures would never be read,
            // and two output-size pictures are what a small GPU notices.
            let taa = if self.metalfx_on() || self.metalfx_temporal_on() {
                None
            } else {
                history_size.and_then(|output| {
                    let res = self.taa_resources.as_ref()?;
                    let history = [0, 1].map(|_| {
                        make_tex("TAA history", output, HISTORY_FORMAT, sampled)
                            .create_view(&Default::default())
                    });
                    let resolve = [0, 1].map(|i| {
                        device.create_bind_group(&wgpu::BindGroupDescriptor {
                            label: Some("Horizon TAA"),
                            layout: &res.layout,
                            entries: &[
                                wgpu::BindGroupEntry {
                                    binding: 0,
                                    resource: wgpu::BindingResource::TextureView(&color),
                                },
                                wgpu::BindGroupEntry {
                                    binding: 1,
                                    resource: wgpu::BindingResource::Sampler(&self.sampler),
                                },
                                wgpu::BindGroupEntry {
                                    binding: 2,
                                    resource: wgpu::BindingResource::TextureView(&history[1 - i]),
                                },
                                wgpu::BindGroupEntry {
                                    binding: 3,
                                    resource: wgpu::BindingResource::TextureView(&depth),
                                },
                                wgpu::BindGroupEntry {
                                    binding: 4,
                                    resource: res.uniform.as_entire_binding(),
                                },
                            ],
                        })
                    });
                    let show = [0, 1].map(|i| self.bind(device, &history[i]));
                    Some(History {
                        size: output,
                        history,
                        resolve,
                        show,
                    })
                })
            };
            // MetalFX writes into a texture of its own at the output size, which the copy
            // pass then shows. The scaler is made here, with the textures it will read and
            // write; a device that refuses one leaves `metalfx_failed` set so the run keeps
            // Horizon's own path.
            let metalfx = if self.metalfx_on() {
                history_size.and_then(|output| {
                    // MetalFX's output is a render target and must use the same pixel format
                    // as its input. Changing Bgra8Unorm to Rgba8Unorm here (as an earlier
                    // revision did for storage support) made the descriptor disagree with
                    // the texture and crashed inside MetalFX on device.
                    let output_format = self.format;
                    // Render-target is what the spatial scaler asks for; shader-write is
                    // added where the format allows it (BGRA8 storage is an optional
                    // WebGPU feature). The scaler's own usage check below rejects a
                    // texture that still lacks a required bit.
                    let mut usage = sampled;
                    if !matches!(
                        output_format,
                        wgpu::TextureFormat::Bgra8Unorm | wgpu::TextureFormat::Bgra8UnormSrgb
                    ) || device.features().contains(wgpu::Features::BGRA8UNORM_STORAGE)
                    {
                        usage |= wgpu::TextureUsages::STORAGE_BINDING;
                    }
                    let texture = make_tex("MetalFX output", output, output_format, usage);
                    match super::metalfx::SpatialScaler::new(
                        device,
                        &color_texture,
                        &texture,
                        self.format,
                        output_format,
                        size,
                        output,
                    ) {
                        Some(scaler) => {
                            let view = texture.create_view(&Default::default());
                            let show = self.bind(device, &view);
                            Some(MetalFxTarget {
                                scaler,
                                output: texture,
                                show,
                            })
                        }
                        None => {
                            self.metalfx_failed = true;
                            log::warn!(
                                "Horizon renderer: MetalFX spatial scaler unavailable at {size:?} -> {output:?}; using Horizon's own path"
                            );
                            None
                        }
                    }
                })
            } else {
                None
            };
            // MetalFX temporal writes into an output texture of its own too, but reads a
            // motion texture this renderer's motion pass fills and the depth above. Its
            // scaler is made with all four; a device that refuses one leaves
            // `metalfx_temporal_failed` set so the run keeps Horizon's own path.
            let metalfx_temporal = if self.metalfx_temporal_on() {
                match history_size {
                    Some(output) => {
                        match self.build_temporal(
                            device,
                            size,
                            output,
                            &color_texture,
                            &depth_texture,
                            &depth,
                        ) {
                            Some(target) => {
                                // A new scaler has no history: make the next frame say so.
                                self.taa_previous = None;
                                Some(target)
                            }
                            None => {
                                self.metalfx_temporal_failed = true;
                                log::warn!(
                                    "Horizon renderer: MetalFX temporal scaler unavailable at {size:?} -> {output:?}; using Horizon's own path"
                                );
                                None
                            }
                        }
                    }
                    None => None,
                }
            } else {
                None
            };
            WorldTarget {
                size,
                output: history_size.unwrap_or(size),
                color,
                color_texture,
                depth,
                depth_texture,
                group,
                taa,
                metalfx,
                metalfx_temporal,
            }
        }
    }

    /// MetalFX temporal's per-size state, made from the world's colour and depth at `size`.
    /// `None` when the scaler cannot be made; the caller then records the failure.
    fn build_temporal(
        &self,
        device: &wgpu::Device,
        size: [u32; 2],
        output: [u32; 2],
        color: &wgpu::Texture,
        depth_texture: &wgpu::Texture,
        depth: &wgpu::TextureView,
    ) -> Option<MetalFxTemporalTarget> {
        let motion = self.motion.as_ref()?;
        let make_tex = |label, size: [u32; 2], format, usage| {
            device.create_texture(&wgpu::TextureDescriptor {
                label: Some(label),
                size: wgpu::Extent3d {
                    width: size[0],
                    height: size[1],
                    depth_or_array_layers: 1,
                },
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format,
                usage,
                view_formats: &[],
            })
        };
        // The motion pass renders into this every frame: it is a render target and a
        // texture MetalFX reads.
        let motion_texture = make_tex(
            "MetalFX motion",
            size,
            wgpu::TextureFormat::Rgba16Float,
            wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
        );
        let motion_view = motion_texture.create_view(&Default::default());
        let output_format = self.format;
        // The temporal scaler's output is a render target it writes and a texture the copy
        // pass reads, in the world's pixel format.
        let texture = make_tex(
            "MetalFX temporal output",
            output,
            output_format,
            wgpu::TextureUsages::RENDER_ATTACHMENT
                | wgpu::TextureUsages::TEXTURE_BINDING
                | wgpu::TextureUsages::COPY_SRC,
        );
        let scaler = super::metalfx::TemporalScaler::new(
            device,
            color,
            depth_texture,
            &motion_texture,
            &texture,
            self.format,
            wgpu::TextureFormat::Depth32Float,
            wgpu::TextureFormat::Rgba16Float,
            output_format,
            size,
            output,
        )?;
        let motion_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("Horizon motion"),
            layout: &motion.layout,
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: wgpu::BindingResource::TextureView(depth),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: motion.uniform.as_entire_binding(),
                },
            ],
        });
        let view = texture.create_view(&Default::default());
        let show = self.bind(device, &view);
        Some(MetalFxTemporalTarget {
            scaler,
            motion: motion_texture,
            motion_view,
            motion_group,
            output: texture,
            show,
        })
    }

    /// Whether this renderer's device offers MetalFX Spatial for the frame format.
    pub fn supports_metalfx(&self) -> bool {
        self.metal_fx_available
    }

    /// Whether this renderer's device offers MetalFX Temporal for the frame format.
    pub fn supports_metalfx_temporal(&self) -> bool {
        self.metal_fx_temporal_available && self.motion.is_some()
    }

    /// Lets the next frame try MetalFX again after an earlier scaler creation failed.
    /// The settings switch calls this when it is turned back on, so a transient failure
    /// (a resize, a memory spike) does not disable the feature for the rest of the run.
    pub fn retry_metalfx(&mut self) {
        self.metalfx_failed = false;
    }

    /// The same for the temporal scaler.
    pub fn retry_metalfx_temporal(&mut self) {
        self.metalfx_temporal_failed = false;
    }

    /// The Upscaling Sharpness setting, 0..=1: rebuilds the sharpen pipeline when it changed.
    pub fn set_sharpness(&mut self, device: &wgpu::Device, sharpness: f32) {
        let sharpness = sharpness.clamp(0.0, 1.0);
        if sharpness != self.sharpness {
            self.sharpen = sharpen_pipeline(
                device,
                &self.shader,
                &self.pipeline_layout,
                self.format,
                sharpness,
            );
            self.sharpness = sharpness;
        }
    }

    /// The size of the world's own target, when it has one.
    pub fn size(&self) -> Option<[u32; 2]> {
        self.target.as_ref().map(|t| t.size)
    }

    /// Bindings that copy (or anti-alias) `view` onto the screen in `finish_with`.
    pub fn bind(&self, device: &wgpu::Device, view: &wgpu::TextureView) -> wgpu::BindGroup {
        device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("Horizon post"),
            layout: &self.layout,
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: wgpu::BindingResource::TextureView(view),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: wgpu::BindingResource::Sampler(&self.sampler),
                },
            ],
        })
    }

    /// Draw the scaled world onto `screen`, through TAA when this frame's `jitter` had it on.
    pub fn finish(
        &self,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        encoder: &mut wgpu::CommandEncoder,
        screen: &wgpu::TextureView,
        before: &mut Vec<wgpu::CommandBuffer>,
        mut timing: Option<&mut super::pack_timing::PassTiming>,
    ) {
        let Some(target) = &self.target else { return };
        // MetalFX temporal: the motion pass is a wgpu pass, so it goes into this encoder
        // before the world's commands are closed; the scaler then runs in an encoder that
        // has never seen a wgpu pass, exactly as the spatial path does.
        if let Some(mf) = &target.metalfx_temporal {
            if let Some(motion) = &self.motion {
                queue.write_buffer(
                    &motion.uniform,
                    0,
                    bytemuck::bytes_of(&MotionUniform {
                        reproject: self.taa_this_frame.reproject,
                        jitter: self.taa_this_frame.jitter,
                    }),
                );
                let attachments = [Some(wgpu::RenderPassColorAttachment {
                    view: &mf.motion_view,
                    resolve_target: None,
                    depth_slice: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(wgpu::Color::TRANSPARENT),
                        store: wgpu::StoreOp::Store,
                    },
                })];
                let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: Some("Horizon motion"),
                    color_attachments: &attachments,
                    ..Default::default()
                });
                pass.set_pipeline(&motion.pipeline);
                pass.set_bind_group(0, &mf.motion_group, &[]);
                pass.draw(0..3, 0..1);
            }
            let world = std::mem::replace(
                encoder,
                device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
                    label: Some("Horizon after MetalFX"),
                }),
            );
            let mut upscale = device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
                label: Some("Horizon MetalFX"),
            });
            let encoded = mf.scaler.encode(
                &mut upscale,
                &target.color_texture,
                &target.depth_texture,
                &mf.motion,
                &mf.output,
                self.jitter_pixels(),
                self.taa_this_frame.jitter[2] > 0.5,
            );
            before.push(world.finish());
            if encoded {
                before.push(upscale.finish());
                let pipeline = if self.upscale > 1.0 {
                    &self.sharpen
                } else {
                    &self.copy
                };
                self.draw_onto(encoder, screen, &mf.show, pipeline, timing);
            } else {
                // The world's commands are in `before`: show the reduced picture as the
                // fallback would, rather than a cleared screen.
                self.finish_with(encoder, screen, &target.group, timing);
            }
            return;
        }
        // MetalFX's encoder is raw Metal, and wgpu 30 refuses to mix its own encoding API
        // with the raw one on a single command encoder. Keep the world's commands, encode
        // MetalFX in an encoder that has never seen a wgpu pass, then continue the frame
        // (the show pass and the HUD) in a fresh wgpu encoder. All of them go to the
        // frame's one submission at the end; submitting here would hit wgpu's staging belt.
        if let Some(mf) = &target.metalfx {
            let world = std::mem::replace(
                encoder,
                device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
                    label: Some("Horizon after MetalFX"),
                }),
            );
            let mut upscale = device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
                label: Some("Horizon MetalFX"),
            });
            let encoded = mf
                .scaler
                .encode(&mut upscale, &target.color_texture, &mf.output);
            // Keep the world and MetalFX command buffers for the frame's single
            // submission. Submitting here would hit wgpu's staging belt while the rest of
            // the frame still has mapped staging buffers.
            before.push(world.finish());
            if encoded {
                before.push(upscale.finish());
            }
            if encoded {
                let pipeline = if self.upscale > 1.0 {
                    &self.sharpen
                } else {
                    &self.copy
                };
                self.draw_onto(encoder, screen, &mf.show, pipeline, timing);
                return;
            }
        }
        let Some(taa) = target.taa.as_ref().filter(|_| self.taa_previous.is_some()) else {
            self.finish_with(encoder, screen, &target.group, timing.as_deref_mut());
            return;
        };
        let Some(res) = &self.taa_resources else {
            self.finish_with(encoder, screen, &target.group, timing.as_deref_mut());
            return;
        };
        let size = self.size().unwrap_or([1, 1]);
        let frame = UpscaleFrame {
            color: &target.color,
            depth: &target.depth,
            render_size: size,
            output_size: taa.size,
            jitter_clip: [self.taa_this_frame.jitter[0], self.taa_this_frame.jitter[1]],
            jitter_pixels: self.jitter_pixels(),
            reproject: self.taa_this_frame.reproject,
            reset: self.taa_this_frame.jitter[2] > 0.5,
            index: self.taa_frame,
        };
        let shown = res.resolve(queue, encoder, &frame, taa, timing.as_deref_mut());
        let pipeline = if self.upscale > 1.0 {
            &self.sharpen
        } else {
            &self.copy
        };
        self.draw_onto(encoder, screen, shown, pipeline, timing);
    }

    /// Draw what `group` binds (`bind`) onto `screen`.
    pub fn finish_with(
        &self,
        encoder: &mut wgpu::CommandEncoder,
        screen: &wgpu::TextureView,
        group: &wgpu::BindGroup,
        timing: Option<&mut super::pack_timing::PassTiming>,
    ) {
        let pipeline = if self.antialias {
            &self.fxaa
        } else {
            &self.copy
        };
        self.draw_onto(encoder, screen, group, pipeline, timing);
    }

    /// Draw what `group` binds onto `screen` through `pipeline`.
    fn draw_onto(
        &self,
        encoder: &mut wgpu::CommandEncoder,
        screen: &wgpu::TextureView,
        group: &wgpu::BindGroup,
        pipeline: &wgpu::RenderPipeline,
        timing: Option<&mut super::pack_timing::PassTiming>,
    ) {
        let attachments = [Some(wgpu::RenderPassColorAttachment {
            view: screen,
            resolve_target: None,
            depth_slice: None,
            ops: wgpu::Operations {
                load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                store: wgpu::StoreOp::Store,
            },
        })];
        let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("Horizon post"),
            timestamp_writes: timing.and_then(|t| t.writes("Post")),
            color_attachments: &attachments,
            ..Default::default()
        });
        pass.set_pipeline(pipeline);
        pass.set_bind_group(0, group, &[]);
        pass.draw(0..3, 0..1);
    }
}

/// `world_motion.wgsl`: one full-screen triangle reading the world's depth and writing the
/// per-pixel motion MetalFX temporal reprojects with.
fn motion_resources(device: &wgpu::Device) -> Option<MotionResources> {
    let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: Some("Horizon motion"),
        source: wgpu::ShaderSource::Wgsl(include_str!("world_motion.wgsl").into()),
    });
    let layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
        label: Some("Horizon motion"),
        entries: &[
            wgpu::BindGroupLayoutEntry {
                binding: 0,
                visibility: wgpu::ShaderStages::FRAGMENT,
                ty: wgpu::BindingType::Texture {
                    sample_type: wgpu::TextureSampleType::Float { filterable: false },
                    view_dimension: wgpu::TextureViewDimension::D2,
                    multisampled: false,
                },
                count: None,
            },
            wgpu::BindGroupLayoutEntry {
                binding: 1,
                visibility: wgpu::ShaderStages::FRAGMENT,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Uniform,
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            },
        ],
    });
    let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
        label: Some("Horizon motion"),
        bind_group_layouts: &[Some(&layout)],
        ..Default::default()
    });
    let pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
        label: Some("Horizon motion"),
        layout: Some(&pipeline_layout),
        vertex: wgpu::VertexState {
            module: &shader,
            entry_point: Some("vs_motion"),
            compilation_options: Default::default(),
            buffers: &[],
        },
        primitive: Default::default(),
        depth_stencil: None,
        multisample: Default::default(),
        fragment: Some(wgpu::FragmentState {
            module: &shader,
            entry_point: Some("fs_motion"),
            compilation_options: Default::default(),
            targets: &[Some(wgpu::ColorTargetState {
                format: wgpu::TextureFormat::Rgba16Float,
                blend: None,
                write_mask: wgpu::ColorWrites::ALL,
            })],
        }),
        multiview_mask: None,
        cache: crate::gfx::pipeline_cache::current(),
    });
    let uniform = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("Horizon motion"),
        size: std::mem::size_of::<MotionUniform>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    Some(MotionResources {
        layout,
        pipeline,
        uniform,
    })
}

/// `fs_sharpen` at `sharpness` (its override), drawing onto `format`.
fn sharpen_pipeline(
    device: &wgpu::Device,
    shader: &wgpu::ShaderModule,
    layout: &wgpu::PipelineLayout,
    format: wgpu::TextureFormat,
    sharpness: f32,
) -> wgpu::RenderPipeline {
    let constants = [("sharpness", f64::from(sharpness))];
    device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
        label: Some("Horizon sharpen"),
        layout: Some(layout),
        vertex: wgpu::VertexState {
            module: shader,
            entry_point: Some("vs_post"),
            compilation_options: Default::default(),
            buffers: &[],
        },
        primitive: Default::default(),
        depth_stencil: None,
        multisample: Default::default(),
        fragment: Some(wgpu::FragmentState {
            module: shader,
            entry_point: Some("fs_sharpen"),
            compilation_options: wgpu::PipelineCompilationOptions {
                constants: &constants,
                ..Default::default()
            },
            targets: &[Some(wgpu::ColorTargetState {
                format,
                blend: None,
                write_mask: wgpu::ColorWrites::ALL,
            })],
        }),
        multiview_mask: None,
        cache: crate::gfx::pipeline_cache::current(),
    })
}

/// This frame's clip space to the previous frame's, for camera-relative projections:
/// a point `camera - previous_camera` further from the previous camera than from this one.
pub(super) fn reprojection(
    previous: DMat4,
    previous_camera: DVec3,
    current: DMat4,
    camera: DVec3,
) -> DMat4 {
    previous * DMat4::from_translation(camera - previous_camera) * current.inverse()
}

/// The radical inverse of `i` in `base`: a low-discrepancy sequence in 0..1.
fn halton(mut i: u32, base: u32) -> f32 {
    let (mut f, mut r) = (1.0, 0.0);
    while i > 0 {
        f /= base as f32;
        r += f * (i % base) as f32;
        i /= base;
    }
    r
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reprojection_finds_where_a_block_was_last_frame() {
        let projection = DMat4::perspective_rh(1.2, 16.0 / 9.0, 1024.0, 0.05);
        let previous = projection * DMat4::from_rotation_y(0.3);
        let current = projection * DMat4::from_rotation_y(0.35);
        let (previous_camera, camera) = (DVec3::new(10.0, 64.0, 5.0), DVec3::new(10.5, 64.2, 4.0));
        let block = DVec3::new(14.0, 66.0, -8.0);
        let clip = |m: DMat4, eye: DVec3| m * (block - eye).extend(1.0);
        let now = clip(current, camera);
        let then = reprojection(previous, previous_camera, current, camera) * (now / now.w);
        let expected = clip(previous, previous_camera);
        assert!((then.truncate() / then.w - expected.truncate() / expected.w).length() < 1e-9);
    }

    #[test]
    fn jitter_stays_inside_the_pixel() {
        for i in 1..=128 {
            let (x, y) = (halton(i, 2), halton(i, 3));
            assert!((0.0..1.0).contains(&x) && (0.0..1.0).contains(&y));
        }
        assert_eq!(
            [halton(1, 2), halton(2, 2), halton(3, 2)],
            [0.5, 0.25, 0.75]
        );
    }

    #[test]
    fn culling_uses_the_next_taa_size_before_the_first_jitter_or_resize() {
        let Some((device, _)) = test_device() else {
            return;
        };
        let mut post = Post::new(&device, wgpu::TextureFormat::Rgba8Unorm);
        assert!(!post.taa_on);
        assert!(post.size().is_none());
        for (window, scale, upscale, expected) in [
            ([1280, 720], 1.0, 1.0, [1280, 720]),
            ([1281, 721], 0.5, 2.0, [321, 181]),
            ([3840, 2160], 0.25, 4.0, [240, 135]),
            ([10000, 10000], 2.0, 4.0, [2048, 2048]),
            ([0, 0], 0.5, 4.0, [1, 1]),
        ] {
            post.scale = scale;
            post.upscale = upscale;
            post.taa_on = false;
            assert_eq!(post.taa_render_size(window), expected);
            post.taa_on = true;
            assert_eq!(post.sizes(window).0, expected);
        }
    }

    #[test]
    fn baked_light_changes_and_returning_from_a_pack_reject_taa_history() {
        let Some((device, _)) = test_device() else {
            eprintln!("TAA baked-light GPU skipped: no test device");
            return;
        };
        let mut post = Post::new(&device, wgpu::TextureFormat::Rgba16Float);
        post.taa = true;
        if !post.supports_taa() {
            eprintln!("TAA baked-light GPU skipped: TAA unsupported");
            return;
        }
        let key = (
            [5.0, 4.0, 1.0, 0.0],
            [0.2, 0.5, 0.6, 1.0],
            [[0.1; 4], [0.4; 4]],
        );
        for gain in [true, false, true] {
            post.baked_light(gain, key.0, key.1, key.2);
            post.jitter([32, 32], true, Mat4::IDENTITY, DVec3::ZERO);
            assert_eq!(post.taa_this_frame.jitter[2], 1.0);
            post.baked_light(gain, key.0, key.1, key.2);
            post.jitter([32, 32], true, Mat4::IDENTITY, DVec3::ZERO);
            assert_eq!(post.taa_this_frame.jitter[2], 0.0);
        }
        for field in 0..16 {
            let mut changed = key;
            match field {
                0..=3 => changed.0[field] += 0.01,
                4..=7 => changed.1[field - 4] += 0.01,
                _ => changed.2[(field - 8) / 4][(field - 8) % 4] += 0.01,
            }
            post.baked_light(true, changed.0, changed.1, changed.2);
            post.jitter([32, 32], true, Mat4::IDENTITY, DVec3::ZERO);
            assert_eq!(post.taa_this_frame.jitter[2], 1.0);
        }
        post.baked_light(false, key.0, key.1, key.2);
        post.jitter([32, 32], true, Mat4::IDENTITY, DVec3::ZERO);
        assert_eq!(post.taa_this_frame.jitter[2], 1.0);
        post.baked_light(false, [0.0; 4], [0.0; 4], [[0.0; 4]; 2]);
        post.jitter([32, 32], true, Mat4::IDENTITY, DVec3::ZERO);
        assert_eq!(post.taa_this_frame.jitter[2], 0.0);
        // A pack disables TAA even when the light settings stay the same. Its first
        // world frame after the pack is dropped must not reuse the pre-pack history.
        post.jitter([32, 32], false, Mat4::IDENTITY, DVec3::ZERO);
        post.jitter([32, 32], true, Mat4::IDENTITY, DVec3::ZERO);
        assert_eq!(post.taa_this_frame.jitter[2], 1.0);
        post.jitter([32, 32], true, Mat4::IDENTITY, DVec3::ZERO);
        assert_eq!(post.taa_this_frame.jitter[2], 0.0);
        eprintln!(
            "TAA baked-light GPU checked gain, all settings/gains/windows and the first frame after a pack"
        );
    }

    fn test_device() -> Option<(wgpu::Device, wgpu::Queue)> {
        let instance = crate::gfx::test_gpu::instance();
        let adapter = pollster::block_on(instance.request_adapter(&Default::default())).ok()?;
        pollster::block_on(adapter.request_device(&Default::default())).ok()
    }

    /// The motion pass only runs on Metal, so the shader must validate and translate to
    /// MSL here: a typo in it would otherwise only show on a device.
    #[test]
    fn the_motion_shader_validates_and_translates_to_metal() {
        let module = naga::front::wgsl::parse_str(include_str!("world_motion.wgsl")).unwrap();
        let info = naga::valid::Validator::new(
            naga::valid::ValidationFlags::all(),
            naga::valid::Capabilities::all(),
        )
        .validate(&module)
        .unwrap();
        for (entry, stage) in [
            ("vs_motion", naga::ShaderStage::Vertex),
            ("fs_motion", naga::ShaderStage::Fragment),
        ] {
            naga::back::msl::write_string(
                &module,
                &info,
                &naga::back::msl::Options {
                    fake_missing_bindings: true,
                    ..Default::default()
                },
                &naga::back::msl::PipelineOptions {
                    entry_point: Some((stage, entry.to_owned())),
                    ..Default::default()
                },
            )
            .unwrap_or_else(|e| panic!("{entry}: {e:?}"));
        }
    }

    #[test]
    fn world_post_pipelines_compile_or_fall_back() {
        let Some((device, _)) = test_device() else {
            return;
        };
        let post = Post::new(&device, wgpu::TextureFormat::Rgba8Unorm);
        // Copy and FXAA pipelines always compile; TAA compiles if supported by backend.
        let _ = post.supports_taa();
    }
}
