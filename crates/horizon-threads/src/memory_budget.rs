//! The memory the app may still take, and the render distance that fits it.
//!
//! iOS gives an app a share of the device's RAM and kills it (jetsam) when it passes it. The
//! limit is not the device's memory, it is the app's own, and it is lower than players expect:
//! a 4 GB phone may leave the app about 1.5 GB, a 8 GB one about 3 GB, and a build signed with
//! a free account loses the increased-memory-limit entitlement, so the limit is the plain one.
//! `os_proc_available_memory` is that headroom, and this module turns it into a render distance
//! the game can hold: the launcher's choice is lowered to it, never raised, and the memory
//! warning lowers it further.
//!
//! The table is conservative on purpose. It is calibrated from the game's own figures (a world
//! at distance 12 peaks around 1.1 GB with its textures and meshes) with room for the texture
//! atlas and the upload buffers of a large pack, and it is capped at
//! [`MAX_AUTOMATIC_RENDER_DISTANCE`] because a phone's frame time, not only its memory, makes
//! more chunks useless. Device measurements may move these numbers; the tests pin the shape
//! (never above the player's choice, never below [`MIN_RENDER_DISTANCE`], rising with memory).

/// The smallest render distance the game accepts and plays well at (vanilla's floor for a
/// playable world: spawn chunks and the view).
pub const MIN_RENDER_DISTANCE: i32 = 4;

/// The largest distance the automatic limit ever picks, whatever the headroom.
pub const MAX_AUTOMATIC_RENDER_DISTANCE: i32 = 24;

/// The bytes this process may still allocate before the system stops it, when the system says.
///
/// iOS: `os_proc_available_memory`, the jetsam headroom of this app. Elsewhere `None`: a desktop
/// has no such limit to read, and the game's behaviour there stays as it was.
#[cfg(target_os = "ios")]
pub fn headroom() -> Option<u64> {
    unsafe extern "C" {
        // Declared in <os/proc.h>; libc does not name it.
        fn os_proc_available_memory() -> usize;
    }
    // SAFETY: the call takes no arguments and only reads this process's memory limit.
    let bytes = unsafe { os_proc_available_memory() };
    (bytes > 0).then_some(bytes as u64)
}

/// No limit to read: the platforms without jetsam.
#[cfg(not(target_os = "ios"))]
pub fn headroom() -> Option<u64> {
    None
}

/// The largest render distance that fits `available` bytes of headroom, in chunks.
///
/// Only ever a ceiling for the player's choice: a small headroom lowers it, a large one leaves
/// the player's own setting alone.
pub fn safe_render_distance(available: u64) -> i32 {
    const MIB: u64 = 1 << 20;
    let mib = available / MIB;
    if mib < 640 {
        MIN_RENDER_DISTANCE
    } else if mib < 896 {
        6
    } else if mib < 1280 {
        8
    } else if mib < 1792 {
        12
    } else if mib < 2560 {
        16
    } else {
        MAX_AUTOMATIC_RENDER_DISTANCE
    }
}

/// `wanted`, lowered to what `available` bytes of headroom allow; never raised.
pub fn fit_render_distance(wanted: i32, available: u64) -> i32 {
    wanted.min(safe_render_distance(available))
}

#[cfg(test)]
mod tests {
    use super::*;

    const MIB: u64 = 1 << 20;

    /// Every step of the table, on both sides of each boundary.
    #[test]
    fn the_table_steps_at_its_boundaries() {
        assert_eq!(safe_render_distance(0), 4);
        assert_eq!(safe_render_distance(1), 4);
        assert_eq!(safe_render_distance(639 * MIB), 4);
        assert_eq!(safe_render_distance(640 * MIB), 6);
        assert_eq!(safe_render_distance(895 * MIB), 6);
        assert_eq!(safe_render_distance(896 * MIB), 8);
        assert_eq!(safe_render_distance(1279 * MIB), 8);
        assert_eq!(safe_render_distance(1280 * MIB), 12);
        assert_eq!(safe_render_distance(1791 * MIB), 12);
        assert_eq!(safe_render_distance(1792 * MIB), 16);
        assert_eq!(safe_render_distance(2559 * MIB), 16);
        assert_eq!(safe_render_distance(2560 * MIB), 24);
        assert_eq!(safe_render_distance(64 * 1024 * MIB), 24);
    }

    /// More memory never means less distance, and the answer stays in the game's playable range.
    #[test]
    fn more_headroom_never_lowers_the_limit() {
        let mut last = MIN_RENDER_DISTANCE;
        for mib in (0..4096).step_by(7) {
            let distance = safe_render_distance(mib * MIB);
            assert!(distance >= last, "{mib} MiB: {distance} after {last}");
            assert!((MIN_RENDER_DISTANCE..=MAX_AUTOMATIC_RENDER_DISTANCE).contains(&distance));
            last = distance;
        }
    }

    /// The player's own choice is only ever lowered: a phone with room keeps it as it is, and a
    /// small one is capped, never pushed up to the floor.
    #[test]
    fn the_players_choice_is_lowered_never_raised() {
        assert_eq!(fit_render_distance(8, 4096 * MIB), 8);
        assert_eq!(fit_render_distance(32, 4096 * MIB), 24);
        assert_eq!(fit_render_distance(32, 700 * MIB), 6);
        assert_eq!(fit_render_distance(2, 700 * MIB), 2);
        assert_eq!(fit_render_distance(2, 0), 2);
        assert_eq!(fit_render_distance(16, 1300 * MIB), 12);
    }

    /// A desktop has no jetsam limit to read, so nothing changes there.
    #[cfg(not(target_os = "ios"))]
    #[test]
    fn no_headroom_is_reported_off_ios() {
        assert_eq!(headroom(), None);
    }
}
