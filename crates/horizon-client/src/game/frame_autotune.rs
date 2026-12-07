//! What the settings' automatic modes decide from each rendered frame: GPU Culling's Auto
//! (`autotune`) and Dynamic Resolution (`dynamic_resolution`).

use horizon_client::autotune::GpuCullingAuto;
use horizon_client::dynamic_resolution::{DynamicResolution, Pace};
use horizon_client::gfx::Renderer;
use horizon_client::graphics::{GpuCullingMode, Graphics, Upscaling};
use horizon_client::perf_overlay::FrameGraph;

/// One rendered frame of `r`, its CPU and whole time in milliseconds. `settled`: the player is
/// in a world that has loaded, the only frames either mode counts (a chunk load's slow frames
/// would read as a slow scene).
pub(super) fn observe(
    g: &mut Graphics,
    settled: bool,
    (culling, dynamic): (&mut GpuCullingAuto, &mut DynamicResolution),
    graph: &mut FrameGraph,
    r: &mut Renderer,
    (cpu_ms, frame_ms): (f32, f32),
) {
    // A pack holds eleven colour buffers, and a render size that moves rebuilds every one of
    // them; the iOS shader mode fixes the ratio and holds sixty for exactly that. Applied here,
    // not only where the graphics file is read: the Shader packs screen, the startup menu and the
    // launcher's switch set the pack directly, and a pack that arrives that way would otherwise
    // run with Dynamic Resolution on.
    #[cfg(target_os = "ios")]
    if g.ios_shader_mode_stale() {
        g.apply_ios_shader_mode();
    }
    // The performance overlay names the scale while it moves on its own.
    graph.dynamic_scale = g
        .dynamic_resolution
        .then(|| dynamic.scale(g.resolution_scale));
    if !settled {
        return;
    }
    let gpu_ms = r.gpu_times.last().copied();
    // GPU Culling's Auto, only where it can be switched.
    if g.gpu_culling == GpuCullingMode::Auto
        && horizon_client::graphics::gpu_culling_offer()
            .reason()
            .is_none()
        && let Some(on) = culling.observe(cpu_ms, gpu_ms, frame_ms)
    {
        log::info!(
            "Horizon: GPU Culling Auto turns it {} ({})",
            if on { "on" } else { "off" },
            culling.state()
        );
        if r.set_gpu_culling(on).is_err() {
            culling.reset();
        }
    }
    // Dynamic Resolution: gentle while a shader pack runs (its history starts over at each
    // change), quick for Horizon's own renderer.
    if g.dynamic_resolution {
        let pace = if r.shader_pack_kind().is_some() {
            Pace::Gentle
        } else {
            Pace::Quick
        };
        if let Some(scale) =
            dynamic.observe(gpu_ms, frame_ms, g.resolution_scale, g.target_fps, pace)
        {
            // Debug only: it changes as often as the scene does, which would flood the log.
            log::debug!("Horizon: Dynamic Resolution sets the world to {scale}%");
            apply_world_post(r, g, scale);
        }
    }
    // A pack's fixed ratio is the iOS shader mode's answer; Auto-Tune measuring the GPU at that
    // ratio and raising it to Native is what left 6.0.0 at 80 fps (the native frame was a little
    // over the 8.33 ms slot). The pack's full-screen passes do not shrink with the pixel count,
    // so the one-shot estimate cannot see the cost of the step up.
    if r.shader_pack_kind().is_none()
        && let Some(pick) = auto_tune(g, gpu_ms)
    {
        log::info!(
            "Horizon: Auto-Tune set the upscaler to {} for a {} fps target",
            pick.label(),
            g.target_fps
        );
        let scale = world_scale(g, dynamic);
        apply_world_post(r, g, scale);
    }
}

/// The first five seconds in a world decide the upscaler once, from what the GPU took, and never
/// move again: the frame rate follows the GPU time, so the ratio the frame needs is the ratio the
/// GPU time is over its budget by, square-rooted. A ratio that keeps moving rebuilds a shader
/// pack's eleven colour buffers each time, which the log showed as a gigabyte and a stalled frame.
fn auto_tune(g: &mut Graphics, gpu_ms: Option<f32>) -> Option<Upscaling> {
    static FRAMES: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
    static SUM: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    static DONE: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
    use std::sync::atomic::Ordering;
    if !g.auto_tune || DONE.load(Ordering::Relaxed) {
        return None;
    }
    let gpu = gpu_ms?;
    // The average of the window, not one frame: the first build took the last frame's time, and a
    // single slow frame - a chunk load, a pack's first pass - moved the ratio a whole step.
    SUM.fetch_add((gpu.max(0.0) * 1000.0) as u64, Ordering::Relaxed);
    let frames = FRAMES.fetch_add(1, Ordering::Relaxed) + 1;
    if frames < 300 {
        return None;
    }
    let gpu = SUM.load(Ordering::Relaxed) as f32 / 1000.0 / frames as f32;
    DONE.store(true, Ordering::Relaxed);
    let budget = 1000.0 / g.target_fps.max(1) as f32;
    let need = g.upscaling.ratio() * (gpu / budget.max(1.0)).sqrt();
    let pick = Upscaling::ALL
        .iter()
        .copied()
        .find(|u| u.ratio() >= need)
        .unwrap_or(Upscaling::UltraPerformance);
    if pick == g.upscaling {
        return None;
    }
    g.upscaling = pick;
    g.taa = true;
    Some(pick)
}

/// The world's resolution scale in percent: Dynamic Resolution's where it is on, else the
/// setting's.
pub(super) fn world_scale(g: &Graphics, dynamic: &DynamicResolution) -> u32 {
    if g.dynamic_resolution {
        dynamic.scale(g.resolution_scale)
    } else {
        g.resolution_scale
    }
}

/// The world's post-processing settings, at the resolution scale `scale` (percent).
pub(super) fn apply_world_post(r: &mut Renderer, g: &Graphics, scale: u32) {
    r.set_world_post(
        scale as f32 / 100.0,
        g.fxaa,
        g.taa,
        g.upscaling.ratio(),
        g.upscaling_sharpness as f32 / 100.0,
    );
}
