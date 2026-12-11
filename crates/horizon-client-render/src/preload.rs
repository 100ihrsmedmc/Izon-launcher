//! Chunk preloading from Video Settings: the game's own pregeneration
//! (`/pregen`) started from the options screen instead of the chat, for a
//! world this player hosts. The generation itself is `horizon_client::pregen`;
//! this module holds the option's range, its estimates and the text the screen
//! shows, so they are testable without a world.
use crate::{lang, text::Text};

/// The smallest target the screen offers.
pub const MIN_CHUNKS: u32 = 1_000;
/// The largest target the screen offers.
pub const MAX_CHUNKS: u32 = 100_000;
/// The slider's step.
pub const STEP: u32 = 1_000;
/// Above this, the screen warns of the disk and the time the target takes.
pub const WARN_CHUNKS: u32 = 10_000;
/// The target the switch starts on when it is turned on.
pub const DEFAULT_CHUNKS: u32 = MIN_CHUNKS;
/// What a saved chunk takes in a region file, compressed: vanilla's usual
/// range for ordinary terrain.
const CHUNK_DISK_BYTES: u64 = 10 * 1024;
/// Chunks a second the pregeneration band finishes on a desktop's workers
/// (`pregeneration.md` reports it); a phone is slower, so the screen says
/// "about".
const CHUNKS_PER_SECOND: f64 = 60.0;

/// `chunks` brought into the slider's range and step.
pub fn clamp_chunks(chunks: u32) -> u32 {
    chunks.clamp(MIN_CHUNKS, MAX_CHUNKS) / STEP * STEP
}

/// The chunk radius whose square holds at least `chunks` chunks:
/// `(2r + 1)^2 >= chunks`.
pub fn radius_chunks(chunks: u32) -> i32 {
    let chunks = u64::from(clamp_chunks(chunks));
    let mut side = 1;
    while (side as u64) * (side as u64) < chunks {
        side += 1;
    }
    // A square centred on a chunk has an odd side.
    if side % 2 == 0 {
        side += 1;
    }
    (side - 1) / 2
}

/// The side and the chunk count of the square `radius` covers.
pub fn area(radius: i32) -> (i32, u64) {
    let side = 2 * radius.max(0) + 1;
    (side, (side as u64) * (side as u64))
}

/// The target's square in chunks, as the screen shows it ("33 x 33").
pub fn area_text(chunks: u32) -> String {
    let (side, total) = area(radius_chunks(chunks));
    Text::tr("%s x %s chunks", &[&side, &total]).plain()
}

/// The disk the pregenerated chunks take, in MiB.
pub fn disk_mib(chunks: u64) -> u64 {
    (chunks * CHUNK_DISK_BYTES).div_ceil(1024 * 1024)
}

/// How long `chunks` take at the estimate, in seconds.
pub fn seconds(chunks: u64) -> u64 {
    (chunks as f64 / CHUNKS_PER_SECOND).round() as u64
}

/// What the screen warns about a target above [`WARN_CHUNKS`]; `None` below it.
pub fn warning(chunks: u32) -> Option<String> {
    let chunks = clamp_chunks(chunks);
    (chunks > WARN_CHUNKS).then(|| {
        let (_, total) = area(radius_chunks(chunks));
        Text::tr(
            "Large preload: about %s MB on disk and %s to generate, kept after you stop. \
             It does not change your render distance or what the shaders draw, and only the \
             chunks near you stay in memory.",
            &[&disk_mib(total), &duration(seconds(total))],
        )
        .plain()
    })
}

/// A target's line under the slider: its square, its disk and its time.
pub fn estimate_text(chunks: u32) -> String {
    let (_, total) = area(radius_chunks(chunks));
    Text::tr(
        "%s MB on disk, about %s to generate; only nearby chunks stay in memory",
        &[&disk_mib(total), &duration(seconds(total))],
    )
    .plain()
}

/// `1h 02m 03s`, as `/pregen` reports its time left.
pub fn duration(seconds: u64) -> String {
    match (seconds / 3600, seconds / 60 % 60, seconds % 60) {
        (0, 0, s) => format!("{s}s"),
        (0, m, s) => format!("{m}m {s:02}s"),
        (h, m, s) => format!("{h}h {m:02}m {s:02}s"),
    }
}

/// What the screen asks the world's server to do.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Action {
    /// Preload this many chunks around the player, if nothing is running. The count comes
    /// from the window's own settings: the server keeps the copy it opened the world with.
    Start {
        chunks: u32,
    },
    Pause,
    Resume,
    Cancel,
}

/// The pregeneration of the world this window hosts, as the screen shows it.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct View {
    /// This window runs the world's server (single player or a LAN host): only
    /// then can the option do anything.
    pub hosted: bool,
    /// A world is open in this window. At the title screen the switch is still
    /// the saved choice for the world about to open.
    pub in_world: bool,
    pub running: bool,
    pub paused: bool,
    pub done: u64,
    pub total: u64,
    /// Chunks a second so far, while it runs.
    pub per_second: f64,
}
impl View {
    /// Nothing running, no world: the value before a server says anything.
    pub const NONE: View = View {
        hosted: false,
        in_world: false,
        running: false,
        paused: false,
        done: 0,
        total: 0,
        per_second: 0.0,
    };
    /// Seconds left at the rate so far (which holds while it is paused: the rate is over
    /// the time it ran).
    pub fn left(&self) -> Option<u64> {
        (self.per_second > 0.0 && self.total > self.done)
            .then(|| ((self.total - self.done) as f64 / self.per_second).round() as u64)
    }
    /// The status row's value.
    pub fn status(&self) -> String {
        if !self.in_world {
            return lang::get_or(
                "Starts when you open a world you host",
                "Starts when you open a world you host",
            );
        }
        if !self.hosted {
            return lang::get_or("Only in a world you host", "Only in a world you host");
        }
        if self.running || self.paused {
            let left = self
                .left()
                .map_or_else(|| lang::get_or("unknown", "unknown"), duration);
            let key = if self.paused {
                "Paused: %s of %s chunks, %s left"
            } else {
                "Preloading: %s of %s chunks, %s left"
            };
            return Text::tr(key, &[&self.done, &self.total, &left]).plain();
        }
        if self.total > 0 && self.done >= self.total {
            return Text::tr("Done: %s chunks", &[&self.done]).plain();
        }
        lang::get_or("Idle", "Idle")
    }
}

/// The world's pregeneration as its server last published it, for the screen: the screen is
/// in this crate, the server in the game's, and both are in this process.
static VIEW: std::sync::Mutex<View> = std::sync::Mutex::new(View::NONE);
/// What the screen asked the world's server for, until the game hands it over
/// (`Game::preload_frame`), which is the next frame the options are drawn.
static REQUESTS: std::sync::Mutex<Vec<Action>> = std::sync::Mutex::new(Vec::new());

/// Say what the world's pregeneration is doing now, for the screen.
pub fn publish(view: View) {
    *VIEW.lock().expect("the preload view's lock") = view;
}

/// The last published view, for the screen's rows.
pub fn current() -> View {
    *VIEW.lock().expect("the preload view's lock")
}

/// Ask the world's server to start, pause, resume or cancel the pregeneration.
pub fn request(action: Action) {
    REQUESTS
        .lock()
        .expect("the preload requests' lock")
        .push(action);
}

/// The actions asked for since the last call, for the game to hand to its server.
pub fn take() -> Vec<Action> {
    std::mem::take(&mut *REQUESTS.lock().expect("the preload requests' lock"))
}

/// The view and the requests are one per process, so the tests that use them take turns.
#[cfg(test)]
pub(crate) fn test_turn() -> std::sync::MutexGuard<'static, ()> {
    static TURN: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let guard = TURN.lock().expect("a test's turn at the queue");
    let _ = take();
    guard
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_range_is_the_screens_and_the_step_holds() {
        assert_eq!(clamp_chunks(0), MIN_CHUNKS);
        assert_eq!(clamp_chunks(1), MIN_CHUNKS);
        assert_eq!(clamp_chunks(1_500), MIN_CHUNKS);
        assert_eq!(clamp_chunks(2_500), 2_000);
        assert_eq!(clamp_chunks(u32::MAX), MAX_CHUNKS);
        assert_eq!(clamp_chunks(MAX_CHUNKS + 1), MAX_CHUNKS);
    }

    #[test]
    fn a_target_covers_a_square_of_at_least_its_count() {
        for chunks in [1_000, 2_000, 10_000, 25_000, 100_000] {
            let radius = radius_chunks(chunks);
            let (side, total) = area(radius);
            assert!(
                total >= u64::from(chunks),
                "{chunks}: {side} x {side} = {total}"
            );
            assert_eq!(side, 2 * radius + 1);
            // The square one chunk smaller each way would not hold the target.
            let (_, smaller) = area(radius - 1);
            assert!(smaller < u64::from(chunks), "{chunks} fits {smaller}");
        }
    }

    #[test]
    fn only_a_large_target_warns() {
        assert!(warning(WARN_CHUNKS).is_none());
        assert!(warning(WARN_CHUNKS + STEP).is_some());
        let text = warning(MAX_CHUNKS).unwrap();
        assert!(text.contains("disk"), "{text}");
        assert!(text.contains("render distance"), "{text}");
    }

    #[test]
    fn the_estimate_grows_with_the_target() {
        assert!(disk_mib(area(radius_chunks(10_000)).1) > disk_mib(area(radius_chunks(1_000)).1));
        assert!(seconds(area(radius_chunks(10_000)).1) > seconds(area(radius_chunks(1_000)).1));
        assert_eq!(duration(0), "0s");
        assert_eq!(duration(3_723), "1h 02m 03s");
    }

    /// The screen and the world's server are in one process with no reference between them:
    /// the game publishes the view and takes the requests the screen made.
    #[test]
    fn a_published_view_and_an_asked_action_cross_between_screen_and_server() {
        let _turn = test_turn();
        assert_eq!(current(), View::NONE);
        let running = View {
            hosted: true,
            in_world: true,
            running: true,
            done: 340,
            total: 1_089,
            per_second: 60.0,
            ..View::default()
        };
        publish(running);
        assert_eq!(current(), running);
        request(Action::Start { chunks: 2_000 });
        request(Action::Cancel);
        assert_eq!(
            take(),
            vec![Action::Start { chunks: 2_000 }, Action::Cancel]
        );
        assert!(take().is_empty(), "the queue is emptied by taking it");
        publish(View::NONE);
    }

    #[test]
    fn the_status_reads_idle_running_paused_and_done() {
        let hosted = View {
            hosted: true,
            in_world: true,
            ..View::default()
        };
        assert_eq!(hosted.status(), "Idle");
        let running = View {
            hosted: true,
            in_world: true,
            running: true,
            done: 340,
            total: 1_089,
            per_second: 60.0,
            ..View::default()
        };
        assert_eq!(running.left(), Some(12));
        assert!(running.status().contains("340"), "{}", running.status());
        assert!(running.status().contains("12s"), "{}", running.status());
        let paused = View {
            paused: true,
            running: false,
            ..running
        };
        assert!(
            paused.status().starts_with("Paused") && paused.status().contains("12s"),
            "{}",
            paused.status()
        );
        let done = View {
            running: false,
            done: 1_089,
            ..running
        };
        assert_eq!(done.status(), "Done: 1089 chunks");
        let remote = View {
            hosted: false,
            in_world: true,
            ..running
        };
        assert_eq!(remote.status(), "Only in a world you host");
        let title = View {
            hosted: false,
            in_world: false,
            ..running
        };
        assert_eq!(title.status(), "Starts when you open a world you host");
    }
}
