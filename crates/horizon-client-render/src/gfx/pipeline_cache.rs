//! A GPU pipeline cache that outlives the process.
//!
//! wgpu's pipeline cache keeps the driver's compiled form of each pipeline created with it,
//! serializes to bytes, and seeds a later cache from those bytes. What that saves is the
//! expensive part of a cold start: on Metal, the driver compiling a shader to AIR and linking
//! a pipeline state; on Vulkan, the same work inside `vkCreate*Pipelines`.
//!
//! Metal's own per-app cache already makes the *second* launch of one build cheap; an
//! `MTLBinaryArchive` is what makes a pipeline the driver has never compiled for this app
//! cheap, and what survives an OS cache eviction. Apple recommends shipping such an archive
//! as an asset built at development time, and warns that populating one at runtime needs
//! corruption handling; Horizon builds it at runtime because it has no Mac to prebuild on, so
//! the fallbacks below are the ones that warning asks for: a blob that does not validate, a
//! backend that cannot serialize, or a cache that fails to create all leave normal pipeline
//! creation, only without the cache.
//!
//! The blob is wgpu's own format, which already carries the backend and adapter identity in
//! its header; `wgpu-core` refuses a blob whose header does not match, and on Metal
//! `MTLBinaryArchive` itself refuses an archive from another GPU or Metal version. Nothing
//! here keys on a value that changes between launches of the same build.

use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

/// The largest blob read back at start or written at the end. A bigger one is treated as
/// corrupt: it would be a cache that has collected pipelines for builds no longer installed,
/// and a cold run rebuilds a smaller one.
const MAX_BYTES: u64 = 64 << 20;

/// What this run's cache did, for the start-up log and the F3 screen.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Stats {
    /// The backend offers a serializable pipeline cache and one was made.
    pub created: bool,
    /// Previous bytes were found and handed to the driver. It does not say the driver used
    /// them: wgpu and Metal validate, and a miss is silent.
    pub seeded: bool,
    /// Bytes read from disk at start.
    pub loaded_bytes: usize,
    /// Bytes written to disk at the end, if the cache was saved.
    pub saved_bytes: usize,
}

static CACHE: OnceLock<Option<wgpu::PipelineCache>> = OnceLock::new();
static PATH: OnceLock<Option<PathBuf>> = OnceLock::new();
static STATS: Mutex<Stats> = Mutex::new(Stats {
    created: false,
    seeded: false,
    loaded_bytes: 0,
    saved_bytes: 0,
});

/// Where a game folder keeps the cache: `cache/pipelines.bin`, beside the DX12 shader cache.
pub fn file(home: &Path) -> PathBuf {
    home.join("cache").join("pipelines.bin")
}

/// The cache every pipeline created this run should use, or `None` where there is none.
pub fn current() -> Option<&'static wgpu::PipelineCache> {
    CACHE.get().and_then(Option::as_ref)
}

/// What the cache did this run.
pub fn stats() -> Stats {
    *STATS.lock().unwrap_or_else(|e| e.into_inner())
}

/// Opens the cache for `device`, seeding it from `home`'s blob when there is one, and makes
/// it the one [`current`] returns. Does nothing where the adapter has no serializable cache.
///
/// Called once per device, right after it is created and before any pipeline is.
#[allow(unsafe_code)] // `Device::create_pipeline_cache` is the one `unsafe` call in this crate
// outside `metalfx`; the rest keeps lib.rs's `deny(unsafe_code)`.
pub fn open(device: &wgpu::Device, adapter: &wgpu::Adapter, home: &Path) {
    if !adapter.features().contains(wgpu::Features::PIPELINE_CACHE) {
        let _ = CACHE.set(None);
        log::info!(
            "Horizon renderer: no persistent pipeline cache on {} (the adapter does not offer one)",
            adapter.get_info().backend.to_str()
        );
        return;
    }
    let path = file(home);
    let data = read_capped(&path);
    let loaded_bytes = data.as_ref().map_or(0, Vec::len);
    // SAFETY: the bytes are a previous `PipelineCache::get_data` written by `save` below, and
    // wgpu validates them against the backend and adapter before the driver sees them.
    // `fallback: true` makes a blob that does not validate a cold cache, never an error.
    let cache = unsafe {
        device.create_pipeline_cache(&wgpu::PipelineCacheDescriptor {
            label: Some("Horizon pipeline cache"),
            data: data.as_deref(),
            fallback: true,
        })
    };
    let stats = Stats {
        created: true,
        seeded: data.is_some(),
        loaded_bytes,
        saved_bytes: 0,
    };
    *STATS.lock().unwrap_or_else(|e| e.into_inner()) = stats;
    let _ = PATH.set(Some(path));
    let _ = CACHE.set(Some(cache));
    log::info!(
        "Horizon renderer: pipeline cache {} ({} bytes {})",
        if stats.seeded {
            "seeded from the last run"
        } else {
            "cold"
        },
        loaded_bytes,
        if stats.seeded { "read" } else { "to read" },
    );
}

/// Writes the cache to disk, replacing the previous blob atomically, and returns the bytes
/// written. Cheap to call more than once; a later call supersedes an earlier one.
///
/// A blob larger than [`MAX_BYTES`] is dropped with the file rather than written: the next
/// run starts cold and rebuilds a smaller one.
pub fn save() -> Option<usize> {
    let cache = current()?;
    let path = PATH.get()?.as_ref()?;
    let data = cache.get_data()?;
    if data.len() as u64 > MAX_BYTES {
        log::warn!(
            "Horizon renderer: pipeline cache is {} bytes, over the {MAX_BYTES}-byte cap; dropping it",
            data.len()
        );
        let _ = std::fs::remove_file(path);
        return None;
    }
    match write_atomic(path, &data) {
        Ok(()) => {
            let mut stats = STATS.lock().unwrap_or_else(|e| e.into_inner());
            stats.saved_bytes = data.len();
            log::info!(
                "Horizon renderer: pipeline cache saved, {} bytes to {}",
                data.len(),
                path.display()
            );
            Some(data.len())
        }
        Err(e) => {
            log::warn!(
                "Horizon renderer: could not save the pipeline cache to {}: {e}",
                path.display()
            );
            None
        }
    }
}

/// The blob at `path`, or `None` when it is missing, unreadable, empty or over the cap.
fn read_capped(path: &Path) -> Option<Vec<u8>> {
    let meta = std::fs::metadata(path).ok()?;
    if !meta.is_file() || meta.len() == 0 || meta.len() > MAX_BYTES {
        return None;
    }
    std::fs::read(path).ok()
}

/// Writes `data` to `path` through a temporary file in the same folder, so a crash mid-write
/// leaves the previous blob rather than a truncated one.
fn write_atomic(path: &Path, data: &[u8]) -> std::io::Result<()> {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let mut tmp = path.to_path_buf();
    tmp.set_extension("tmp");
    std::fs::write(&tmp, data)?;
    std::fs::rename(&tmp, path)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scratch(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "horizon-pipeline-cache-test-{}-{name}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn the_cache_lives_in_the_game_folders_cache_folder() {
        assert_eq!(
            file(Path::new("/home/player/game")),
            Path::new("/home/player/game/cache/pipelines.bin")
        );
    }

    /// What `save` writes is what the next run reads back, through the temporary file.
    #[test]
    fn a_saved_blob_reads_back_whole_and_leaves_no_temporary() {
        let dir = scratch("roundtrip");
        let path = file(&dir);
        write_atomic(&path, b"compiled pipelines").unwrap();
        assert_eq!(
            read_capped(&path).as_deref(),
            Some(&b"compiled pipelines"[..])
        );
        assert!(
            !path.with_extension("tmp").exists(),
            "the temporary is renamed, not left"
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// A second save replaces the first, rather than appending to it.
    #[test]
    fn a_later_save_replaces_the_earlier_blob() {
        let dir = scratch("replace");
        let path = file(&dir);
        write_atomic(&path, b"first run").unwrap();
        write_atomic(&path, b"second run, longer").unwrap();
        assert_eq!(
            read_capped(&path).as_deref(),
            Some(&b"second run, longer"[..])
        );
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// A missing file, an empty one and one over the cap are all "no cache": a cold start
    /// rather than a blob handed to the driver.
    #[test]
    fn a_missing_empty_or_oversized_blob_is_no_cache() {
        let dir = scratch("bounds");
        let path = file(&dir);
        assert_eq!(read_capped(&path), None, "missing");

        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, b"").unwrap();
        assert_eq!(read_capped(&path), None, "empty");

        let oversized = vec![0u8; (MAX_BYTES + 1) as usize];
        std::fs::write(&path, &oversized).unwrap();
        assert_eq!(read_capped(&path), None, "over the cap");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
