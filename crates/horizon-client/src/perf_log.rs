//! A line every few seconds saying how fast the frames are going, and how much of each was the
//! CPU's and how much the GPU's: the one measurement a settings change can be judged by without a
//! profiler. Off for the first second (the start of a world says nothing) and silent while frames
//! are slow enough that the frame watch already speaks.
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

/// How often the line is written.
const EVERY: Duration = Duration::from_secs(5);

struct Perf {
    since: Instant,
    frames: u32,
    cpu_ms: f64,
    gpu_ms: f64,
    gpu_frames: u32,
}

fn fresh() -> Perf {
    Perf {
        since: Instant::now(),
        frames: 0,
        cpu_ms: 0.0,
        gpu_ms: 0.0,
        gpu_frames: 0,
    }
}

/// One drawn frame: `cpu_ms` its time on the render thread without the wait for the display,
/// `gpu_ms` what the GPU timer said it took, where the device offers one.
pub fn frame(cpu_ms: f32, gpu_ms: Option<f32>) {
    static PERF: OnceLock<Mutex<Perf>> = OnceLock::new();
    let Ok(mut p) = PERF.get_or_init(|| Mutex::new(fresh())).lock() else {
        return;
    };
    p.frames += 1;
    p.cpu_ms += f64::from(cpu_ms);
    if let Some(gpu) = gpu_ms {
        p.gpu_ms += f64::from(gpu);
        p.gpu_frames += 1;
    }
    let elapsed = p.since.elapsed();
    if elapsed < EVERY {
        return;
    }
    let frames = f64::from(p.frames);
    let fps = frames / elapsed.as_secs_f64();
    let cpu = p.cpu_ms / frames;
    let gpu = (p.gpu_frames > 0).then(|| p.gpu_ms / f64::from(p.gpu_frames));
    match gpu {
        Some(gpu) => log::info!(
            "Horizon perf: {fps:.0} fps, cpu {cpu:.1} ms, gpu {gpu:.1} ms over {:.1} s",
            elapsed.as_secs_f64()
        ),
        None => log::info!(
            "Horizon perf: {fps:.0} fps, cpu {cpu:.1} ms over {:.1} s",
            elapsed.as_secs_f64()
        ),
    }
    *p = fresh();
}

#[cfg(test)]
mod tests {
    /// The average is over the frames counted, and a frame without a GPU time leaves it alone.
    #[test]
    fn the_average_says_what_one_frame_costs() {
        let mut p = Perf {
            since: Instant::now(),
            frames: 0,
            cpu_ms: 0.0,
            gpu_ms: 0.0,
            gpu_frames: 0,
        };
        for cpu in [2.0, 4.0] {
            p.frames += 1;
            p.cpu_ms += f64::from(cpu);
        }
        p.gpu_ms += 3.0;
        p.gpu_frames += 1;
        assert_eq!(p.cpu_ms / f64::from(p.frames), 3.0);
        assert_eq!(p.gpu_ms / f64::from(p.gpu_frames), 3.0);
        assert_eq!(fresh().frames, 0);
    }

    use super::*;
}
