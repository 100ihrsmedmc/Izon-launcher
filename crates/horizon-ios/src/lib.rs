//! The iOS app's Rust side, a static library the Swift app links (`ios/`).
//!
//! Swift's `main` calls [`hz_run`], which never returns: winit starts `UIApplicationMain` and
//! the loop calls back `hz_swift_show_launcher` (Swift shows its SwiftUI launcher window). Play
//! calls [`hz_play`] with the game's command line; the game starts inside the same loop
//! (`horizon_client::ios`). The touch controls send control lines with [`hz_input`].
//!
//! C declarations: `ios/Horizon/Bridge/HorizonCore.h`.

use std::ffi::{CStr, CString, c_char};
use std::sync::Mutex;

/// mimalloc, as on the desktop: world generation, meshing and the tick allocate and free small
/// blocks on every worker at once, and the system heap serialises those (16 % of a chunk's
/// generation time on Windows, a quarter more memory held). The game's own binary sets this in
/// `horizon-client/src/main.rs`; a static library has no `main`, so it is set here, in the crate
/// the app links. `horizon-threads` is the same allocator the desktop uses.
#[global_allocator]
static ALLOCATOR: horizon_threads::GameAllocator = horizon_threads::GAME_ALLOCATOR;

unsafe extern "C" {
    /// iOS 13+: how much more this process may allocate before iOS ends it (jetsam).
    fn os_proc_available_memory() -> usize;
    fn hz_swift_show_launcher();
    fn hz_swift_game_started();
    fn hz_swift_game_failed();
}

fn show_launcher() {
    // Safety: a Swift `@_cdecl` function with no arguments, called on the main thread.
    unsafe { hz_swift_show_launcher() }
}
fn game_started() {
    // Safety: as above.
    unsafe { hz_swift_game_started() }
}
fn game_failed() {
    // Safety: as above.
    unsafe { hz_swift_game_failed() }
}

/// Reads a C string from Swift; `None` for null or text that isn't UTF-8.
///
/// # Safety
/// `ptr` is null or a NUL-terminated string valid for the call.
unsafe fn text(ptr: *const c_char) -> Option<String> {
    if ptr.is_null() {
        return None;
    }
    // Safety: the caller's contract.
    unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .ok()
        .map(str::to_owned)
}

/// Runs the app. Call once, from `main`, on the main thread; returns only if the loop could not start.
#[unsafe(no_mangle)]
pub extern "C" fn hz_run() -> i32 {
    install_panic_note();
    let hooks = horizon_client::ios::Hooks {
        show_launcher,
        game_started,
        game_failed,
    };
    match horizon_client::ios::run(hooks) {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("Horizon: the event loop did not start: {e}");
            1
        }
    }
}

/// Play: `args_json` is a JSON array of the game's arguments, e.g.
/// `["--game-dir", "/…/Documents/game", "--resources", "/…/Documents/resources/26.3",
/// "--home", "/…/Library/Horizon", "--session-file", "/…/tmp/session.json"]`.
/// The working directory becomes `--game-dir`'s, where the game keeps its files.
///
/// # Safety
/// `args_json` is null or a NUL-terminated string valid for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hz_play(args_json: *const c_char) -> bool {
    // Safety: the caller's contract.
    let Some(json) = (unsafe { text(args_json) }) else {
        return false;
    };
    let Ok(args) = serde_json::from_str::<Vec<String>>(&json) else {
        return false;
    };
    // The start's steps, written as each ends: the last one in the file is where a start that
    // vanished got to (Documents/logs/startup-trace.json).
    if let Some(home) = args.iter().skip_while(|a| *a != "--home").nth(1) {
        let _ = std::fs::create_dir_all(home);
        // Safety: before the game starts its threads; only this thread runs Rust yet.
        unsafe {
            std::env::set_var(
                "HORIZON_STARTUP_TRACE",
                std::path::Path::new(home).join("startup-trace.json"),
            )
        };
    }
    if let Some(dir) = args.iter().skip_while(|a| *a != "--game-dir").nth(1) {
        let _ = std::fs::create_dir_all(dir);
        let _ = std::env::set_current_dir(dir);
    }
    watch_memory();
    watch_frames();
    horizon_client::ios::request_play(args);
    true
}

/// Logs the memory iOS still allows this process every second and each time it falls by 32 MiB,
/// flushing the log each time: iOS ends a process over its limit without a word, and
/// these lines show whether that is what happened (a fast fall just before the log ends).
fn watch_memory() {
    static STARTED: std::sync::Once = std::sync::Once::new();
    STARTED.call_once(|| {
        let _ = std::thread::Builder::new()
            .name("memory-watch".into())
            .spawn(|| {
                let mib = |b: usize| b / (1024 * 1024);
                let mut logged = usize::MAX;
                let mut at = std::time::Instant::now();
                loop {
                    // Safety: no arguments; reads the process's own memory limit.
                    let left = unsafe { os_proc_available_memory() };
                    // Also every second: the first lines may come before the log opens.
                    if logged == usize::MAX
                        || left + 32 * 1024 * 1024 < logged
                        || left > logged + 256 * 1024 * 1024
                        || at.elapsed().as_secs() >= 1
                    {
                        at = std::time::Instant::now();
                        log::info!(
                            "Horizon iOS: {} MiB left before the memory limit",
                            mib(left)
                        );
                        horizon_client::logging::flush();
                        logged = left;
                    }
                    std::thread::sleep(std::time::Duration::from_millis(50));
                }
            });
    });
}

/// Writes a frame loop that stopped: every 8 s the phase it was in, the memory left and the frames
/// drawn, then once the loop thread's stack. A freeze leaves the log's last line as the only clue,
/// and a stack names the call that is holding it.
fn watch_frames() {
    static STARTED: std::sync::Once = std::sync::Once::new();
    STARTED.call_once(|| {
        // The thread that runs the loop: the one that calls this.
        let loop_thread = horizon_threads::stack_dump::Watched::current();
        let _ = std::thread::Builder::new()
            .name("frame-watch".into())
            .spawn(move || {
                const STALL_MS: u64 = 8_000;
                const STACK_AFTER_MS: u64 = 10_000;
                let mut reported = 0;
                let mut dumps = 0;
                loop {
                    std::thread::sleep(std::time::Duration::from_millis(500));
                    if !horizon_threads::frame_watch::active() {
                        // The app is in the background: no frames are expected there.
                        reported = 0;
                        dumps = 0;
                        continue;
                    }
                    let (stalled, phase) = horizon_threads::frame_watch::stalled();
                    if stalled < STALL_MS {
                        reported = 0;
                        continue;
                    }
                    if stalled < reported + STALL_MS {
                        continue;
                    }
                    reported = stalled;
                    let left = horizon_threads::memory_budget::headroom()
                        .map_or(String::new(), |bytes| format!(", {} MiB left", bytes >> 20));
                    log::warn!(
                        "Horizon: no frame for {} s (phase: {}, {} frames drawn{left})",
                        stalled / 1000,
                        phase.name(),
                        horizon_threads::frame_watch::frames()
                    );
                    if dumps < 2 && stalled >= STACK_AFTER_MS * (dumps + 1) {
                        dumps += 1;
                        match loop_thread.stack(std::time::Duration::from_secs(2)) {
                            Ok(stack) => {
                                log::warn!("Horizon: the frame loop's stack while frozen:\n{stack}")
                            }
                            Err(why) => {
                                log::warn!("Horizon: the frame loop's stack was not read: {why:?}")
                            }
                        }
                    }
                    horizon_client::logging::flush();
                }
            });
    });
}

/// A touch control's control line (`key space down`, `mouse left click`, `turn 2.5 -1`), run at
/// the next frame. Any thread.
///
/// # Safety
/// `line` is null or a NUL-terminated string valid for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hz_input(line: *const c_char) {
    // Safety: the caller's contract.
    if let Some(line) = unsafe { text(line) } {
        horizon_client::ios::push_input(line);
    }
}

/// A line from Swift into the game's own log, beside the frames it explains: the display's
/// refresh rate and the app's lifecycle say why a run's frames are 8.2 or 16.8 ms apart.
///
/// # Safety
/// `line` is null or a NUL-terminated string valid for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hz_note(line: *const c_char) {
    // Safety: the caller's contract.
    if let Some(line) = unsafe { text(line) } {
        log::info!("Horizon: {line}");
    }
}

/// Runs one control-socket line in the game (`stats`, `state`, `memory`, `lan open`, `connect`,
/// `render-distance`, ...) and returns its JSON reply. Blocks up to five seconds, so call it off
/// the main thread. The reply stays valid until the next call.
///
/// # Safety
/// `line` is null or a NUL-terminated string valid for the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn hz_command(line: *const c_char) -> *const c_char {
    static LAST_REPLY: Mutex<Option<CString>> = Mutex::new(None);
    let mut kept = LAST_REPLY.lock().unwrap_or_else(|e| e.into_inner());
    *kept = None;
    // Safety: the caller's contract.
    let Some(line) = (unsafe { text(line) }) else {
        return std::ptr::null();
    };
    let reply = horizon_client::ios::command(line)
        .recv_timeout(std::time::Duration::from_secs(5))
        .unwrap_or_else(|_| r#"{"error":"the game did not answer"}"#.to_owned());
    *kept = CString::new(reply.replace('\0', " ")).ok();
    kept.as_ref().map_or(std::ptr::null(), |c| c.as_ptr())
}

/// The memory this process may still allocate before iOS ends it (jetsam headroom), in bytes.
#[unsafe(no_mangle)]
pub extern "C" fn hz_available_memory() -> u64 {
    // Safety: no arguments; reads the process's own memory limit.
    unsafe { os_proc_available_memory() as u64 }
}

/// Whether the player is in the world with no screen open: the touch controls show only then,
/// and elsewhere a finger is the pointer.
#[unsafe(no_mangle)]
pub extern "C" fn hz_playing() -> bool {
    horizon_client::ios::playing()
}

/// The largest render distance this device's memory allows, in chunks, for the launcher's
/// slider; 0 when iOS reports no limit. The game caps itself with the same figure
/// (`horizon_threads::memory_budget`), so this only shows the player what fits.
#[unsafe(no_mangle)]
pub extern "C" fn hz_max_render_distance() -> i32 {
    horizon_threads::memory_budget::headroom()
        .map(horizon_threads::memory_budget::safe_render_distance)
        .unwrap_or(0)
}

static LAST_ERROR: Mutex<Option<CString>> = Mutex::new(None);

/// Why the last Play stopped before the game opened, or null. The text stays valid until the
/// next call.
#[unsafe(no_mangle)]
pub extern "C" fn hz_last_error() -> *const c_char {
    let mut kept = LAST_ERROR.lock().unwrap_or_else(|e| e.into_inner());
    *kept = horizon_client::ios::take_error()
        .map(|e| CString::new(e.replace('\0', " ")).unwrap_or_default());
    kept.as_ref().map_or(std::ptr::null(), |c| c.as_ptr())
}

/// The virtual mouse: the cursor at (x, y), in pixels from the game view's top left.
#[unsafe(no_mangle)]
pub extern "C" fn hz_pointer_move(x: f64, y: f64) {
    horizon_client::ios::pointer_move(x, y);
}

/// The virtual mouse's button: 0 left, 1 right, 2 middle.
#[unsafe(no_mangle)]
pub extern "C" fn hz_pointer_button(button: u8, pressed: bool) {
    horizon_client::ios::pointer_button(button, pressed);
}

/// The virtual mouse's wheel, in lines (up is positive).
#[unsafe(no_mangle)]
pub extern "C" fn hz_pointer_wheel(lines: f32) {
    horizon_client::ios::pointer_wheel(lines);
}

/// Before anything else hooks panics: write the message, the thread and a backtrace to
/// Documents/logs/panic.txt and the log, flushed, then go on to the next hook (the game's crash
/// report and the default message). A panic on iOS often ends the process before buffered
/// lines reach the log.
fn install_panic_note() {
    let previous = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let thread = std::thread::current()
            .name()
            .unwrap_or("unnamed")
            .to_owned();
        let text = format!(
            "panic on thread {thread}: {info}\n\n{}",
            std::backtrace::Backtrace::force_capture()
        );
        if let Some(home) = std::env::var_os("HOME") {
            let dir = std::path::Path::new(&home).join("Documents/logs");
            let _ = std::fs::create_dir_all(&dir);
            let _ = std::fs::write(dir.join("panic.txt"), &text);
        }
        log::error!("Horizon iOS: {text}");
        horizon_client::logging::flush();
        previous(info);
    }));
}
