//! A line every few seconds saying how fast frames are going, and how the slow ones behave: the
//! measurement a settings or code change is judged by without a profiler. Frame times come in
//! half-millisecond buckets, so the 99th and 99.9th percentile - the 1% and 0.1% lows read as
//! frame times - cost a few additions a frame.
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, Instant};

/// How often the line is written.
const EVERY: Duration = Duration::from_secs(5);
/// A frame slower than this (30 fps) is a stutter worth counting.
const SLOW_MS: f32 = 33.3;
/// A frame time's bucket, and how many buckets (120 ms of them).
const BUCKET_MS: f32 = 0.5;
const BUCKETS: usize = 240;

struct Perf {
    since: Instant,
    frames: u32,
    cpu_ms: f64,
    gpu_ms: f64,
    gpu_frames: u32,
    hist: [u32; BUCKETS],
    /// The longest frame of the window, and how many missed a 30 fps frame.
    most_ms: f32,
    slow: u32,
}

impl Perf {
    fn fresh() -> Self {
        Self {
            since: Instant::now(),
            frames: 0,
            cpu_ms: 0.0,
            gpu_ms: 0.0,
            gpu_frames: 0,
            hist: [0; BUCKETS],
            most_ms: 0.0,
            slow: 0,
        }
    }

    fn add(&mut self, frame_ms: f32, cpu_ms: f32, gpu_ms: Option<f32>) {
        self.frames += 1;
        self.cpu_ms += f64::from(cpu_ms);
        if let Some(gpu) = gpu_ms {
            self.gpu_ms += f64::from(gpu);
            self.gpu_frames += 1;
        }
        let bucket = (frame_ms / BUCKET_MS) as usize;
        self.hist[bucket.min(BUCKETS - 1)] += 1;
        self.most_ms = self.most_ms.max(frame_ms);
        if frame_ms > SLOW_MS {
            self.slow += 1;
        }
    }
}

/// The frame time `q` of the way through the window's frames, in milliseconds: `0.99` is the
/// frame the slowest hundredth of frames took - a 1% low read the way a stutter is felt.
fn percentile(hist: &[u32; BUCKETS], total: u32, q: f32) -> f32 {
    if total == 0 {
        return 0.0;
    }
    // `q` arrives as an `f32`: 0.99 × 100 is 99.00000095, which `ceil` would round up to the
    // 100th frame. The nearest rank is the frame the percentile names.
    let want = (f64::from(total) * f64::from(q)).round() as u32;
    let mut seen = 0;
    for (i, &count) in hist.iter().enumerate() {
        seen += count;
        if seen >= want.max(1) {
            return (i as f32 + 0.5) * BUCKET_MS;
        }
    }
    BUCKETS as f32 * BUCKET_MS
}

/// One drawn frame: `frame_ms` its interval start to start, `cpu_ms` its time on the render thread
/// without the wait for the display, `gpu_ms` what the GPU timer said, where the device offers one.
pub fn frame(frame_ms: f32, cpu_ms: f32, gpu_ms: Option<f32>) {
    static PERF: OnceLock<Mutex<Perf>> = OnceLock::new();
    let Ok(mut p) = PERF.get_or_init(|| Mutex::new(Perf::fresh())).lock() else {
        return;
    };
    p.add(frame_ms, cpu_ms, gpu_ms);
    let elapsed = p.since.elapsed();
    if elapsed < EVERY {
        return;
    }
    let frames = f64::from(p.frames);
    let fps = frames / elapsed.as_secs_f64();
    let cpu = p.cpu_ms / frames;
    let gpu = (p.gpu_frames > 0).then(|| p.gpu_ms / f64::from(p.gpu_frames));
    let count = p.frames;
    let (most, slow) = (p.most_ms, p.slow);
    let (p50, p99, p999) = (
        percentile(&p.hist, count, 0.5),
        percentile(&p.hist, count, 0.99),
        percentile(&p.hist, count, 0.999),
    );
    match gpu {
        Some(gpu) => log::info!(
            "Horizon perf: {fps:.0} fps, p50 {p50:.1} ms, p99 {p99:.1} ms, p99.9 {p999:.1} ms, \
             max {most:.1} ms, {slow} slow, cpu {cpu:.1} ms, gpu {gpu:.1} ms over {:.1} s",
            elapsed.as_secs_f64()
        ),
        None => log::info!(
            "Horizon perf: {fps:.0} fps, p50 {p50:.1} ms, p99 {p99:.1} ms, p99.9 {p999:.1} ms, \
             max {most:.1} ms, {slow} slow, cpu {cpu:.1} ms over {:.1} s",
            elapsed.as_secs_f64()
        ),
    }
    *p = Perf::fresh();
}

#[cfg(test)]
mod tests {
    use super::{BUCKET_MS, BUCKETS, Perf, percentile};

    /// A hundred frames: 95 at 5 ms, four at 10 ms, one at 20 ms. The 1% low is the tenth of a
    /// millisecond bucket the slowest hundredth landed in, not the window's average.
    #[test]
    fn the_slow_tail_is_read_where_the_slow_frames_are() {
        let mut hist = [0u32; BUCKETS];
        hist[10] = 95; // 10 * 0.5 = 5.0 ms
        hist[20] = 4; // 10.0 ms
        hist[40] = 1; // 20.0 ms
        let total = 100;
        assert!((percentile(&hist, total, 0.5) - 5.25).abs() < 0.01);
        assert!((percentile(&hist, total, 0.99) - 10.25).abs() < f32_eps());
        assert!((percentile(&hist, total, 0.999) - 20.25).abs() < 0.01);
        assert_eq!(percentile(&hist, 0, 0.99), 0.0);
    }

    /// Every bucket is half a millisecond, and the last one catches anything slower than the
    /// window rather than being dropped.
    #[test]
    fn a_frame_past_the_window_lands_in_the_last_bucket() {
        let mut p = Perf::fresh();
        p.add(500.0, 1.0, None);
        assert_eq!(p.hist[BUCKETS - 1], 1);
        assert_eq!(p.frames, 1);
        assert!((BUCKETS as f32 * BUCKET_MS) >= 100.0);
    }

    fn f32_eps() -> f32 {
        0.01
    }
}
