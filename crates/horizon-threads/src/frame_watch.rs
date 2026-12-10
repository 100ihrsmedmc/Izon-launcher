//! The frame loop's heartbeat, and what it was doing: iOS ends a frozen app without a word, so a
//! freeze leaves the log's last line as the only clue. The loop beats every frame and marks the
//! phase it is in; the platform's watcher reads both and writes them, with the loop thread's
//! stack, so the log says which part froze rather than only that something did.

use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU64, Ordering};
use std::time::Instant;

/// What the frame loop is doing. `mark` before a step that may take long.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum Phase {
    /// No frame yet.
    Idle = 0,
    /// A frame is being drawn.
    Frame = 1,
    /// A world is loading.
    WorldLoad = 2,
    /// The world is being written.
    Save = 3,
}

impl Phase {
    pub const fn name(self) -> &'static str {
        match self {
            Self::Idle => "idle",
            Self::Frame => "frame",
            Self::WorldLoad => "world load",
            Self::Save => "save",
        }
    }

    const fn from_byte(byte: u8) -> Self {
        match byte {
            1 => Self::Frame,
            2 => Self::WorldLoad,
            3 => Self::Save,
            _ => Self::Idle,
        }
    }
}

static START: OnceLock<Instant> = OnceLock::new();
static BEAT_MS: AtomicU64 = AtomicU64::new(0);
static FRAMES: AtomicU64 = AtomicU64::new(0);
static PHASE: AtomicU8 = AtomicU8::new(Phase::Idle as u8);
/// Whether frames are expected at all: false while the app is in the background, where iOS stops
/// drawing and a loop that draws nothing is behaving rather than frozen.
static ACTIVE: AtomicBool = AtomicBool::new(true);

fn now_ms() -> u64 {
    let start = START.get_or_init(Instant::now);
    u64::try_from(start.elapsed().as_millis()).unwrap_or(u64::MAX)
}

/// A frame was drawn: called by the frame loop, once a frame.
pub fn beat() {
    BEAT_MS.store(now_ms(), Ordering::Relaxed);
    FRAMES.fetch_add(1, Ordering::Relaxed);
    PHASE.store(Phase::Frame as u8, Ordering::Relaxed);
}

/// The loop is about to do something that may take long.
pub fn mark(phase: Phase) {
    PHASE.store(phase as u8, Ordering::Relaxed);
}

/// How long since the last frame, and what the loop was doing. Zero until the first frame, so a
/// slow start is not a freeze.
pub fn stalled() -> (u64, Phase) {
    if FRAMES.load(Ordering::Relaxed) == 0 {
        return (0, Phase::from_byte(PHASE.load(Ordering::Relaxed)));
    }
    let now = now_ms();
    let beat = BEAT_MS.load(Ordering::Relaxed);
    (
        now.saturating_sub(beat),
        Phase::from_byte(PHASE.load(Ordering::Relaxed)),
    )
}

/// Says whether frames are expected, and restarts the clock when they are: the time the app spent
/// in the background is not a stall, and the watcher must not read it as one.
pub fn set_active(active: bool) {
    ACTIVE.store(active, Ordering::Relaxed);
    if active {
        BEAT_MS.store(now_ms(), Ordering::Relaxed);
    }
}

/// Whether frames are expected (`set_active`).
pub fn active() -> bool {
    ACTIVE.load(Ordering::Relaxed)
}

/// The frames drawn so far.
pub fn frames() -> u64 {
    FRAMES.load(Ordering::Relaxed)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A background app draws nothing; coming back restarts the clock instead of counting the
    /// time away as a frozen loop.
    #[test]
    fn a_background_app_is_not_a_frozen_one() {
        beat();
        assert!(active());
        set_active(false);
        assert!(!active());
        std::thread::sleep(std::time::Duration::from_millis(30));
        set_active(true);
        let (stalled, _) = stalled();
        assert!(
            stalled < 25,
            "the background time is not a stall: {stalled} ms"
        );
    }

    #[test]
    fn a_beat_clears_the_stall_and_says_a_frame_is_being_drawn() {
        beat();
        assert_eq!(stalled(), (0, Phase::Frame));
        assert!(frames() >= 1);
    }

    #[test]
    fn a_mark_says_what_the_loop_is_doing_until_the_next_frame() {
        beat();
        mark(Phase::Save);
        assert_eq!(stalled().1, Phase::Save);
        beat();
        assert_eq!(stalled().1, Phase::Frame);
    }

    #[test]
    fn every_phase_survives_the_byte_it_is_stored_as() {
        for phase in [Phase::Idle, Phase::Frame, Phase::WorldLoad, Phase::Save] {
            assert_eq!(Phase::from_byte(phase as u8), phase);
            assert!(!phase.name().is_empty());
        }
    }
}
