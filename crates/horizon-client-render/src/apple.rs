//! The Apple GPU's paths, chosen from what the adapter and the system report: Metal's
//! features, the device's limits, and the memory this process may still take. Nothing here
//! reads a model name or a chip generation: a device that reports a capability gets its path,
//! and one that does not gets the fallback, so an A18 Pro and an M4 take the same path when
//! their drivers report the same features.
//!
//! The profile is recorded once, when the renderer is made, and read by the parts that size
//! their work from it (the shadow map under memory pressure, today). A rebuilt renderer keeps
//! the first record: the device does not change under it.

use std::sync::OnceLock;

/// Below this headroom the renderer eases off: a large pack's textures and upload buffers fit
/// in the rest of the app's share, not beside them.
pub const TIGHT_BYTES: u64 = 2 << 30;
/// Below this headroom the shadow map is halved rather than quartered.
pub const PRESSED_BYTES: u64 = 4 << 30;

/// What the adapter and the system report about this machine.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Capabilities {
    /// The Metal backend: the only one iOS ships.
    pub metal: bool,
    /// The GPU shares the system's memory, as Apple silicon's does: a buffer is not copied
    /// across a bus, and the memory a texture takes is the app's own.
    pub unified_memory: bool,
    /// Bytes this process may still allocate before the system stops it, when it says.
    pub available_memory: Option<u64>,
    /// The backend draws many indirect draws in one call.
    pub multi_draw: bool,
    /// The device writes timestamps, so frame timing is measured on the GPU.
    pub timestamp_queries: bool,
    /// The largest texture side the device makes.
    pub max_texture_dimension_2d: u32,
    /// The CPUs the system lets this process run on.
    pub cores: usize,
}

impl Capabilities {
    pub fn detect(
        info: &wgpu::AdapterInfo,
        features: wgpu::Features,
        limits: &wgpu::Limits,
        available_memory: Option<u64>,
    ) -> Self {
        let metal = info.backend == wgpu::Backend::Metal;
        Self {
            metal,
            unified_memory: metal && info.device_type == wgpu::DeviceType::IntegratedGpu,
            available_memory,
            multi_draw: features.contains(wgpu::Features::MULTI_DRAW_INDIRECT_COUNT),
            timestamp_queries: features.contains(wgpu::Features::TIMESTAMP_QUERY),
            max_texture_dimension_2d: limits.max_texture_dimension_2d,
            cores: std::thread::available_parallelism().map_or(1, |n| n.get()),
        }
    }
}

/// The paths this device takes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Profile {
    /// One indirect multi-draw per page of the translucent arena instead of a call per section.
    pub multi_draw: bool,
    /// The shadow map's side, in pixels, when the pack asks for more than the headroom holds;
    /// `None` leaves the pack's own, up to the device's limit.
    pub shadow_map_cap: Option<u32>,
}

/// The profile of `caps`: the same features give the same paths, whatever the chip is called.
pub fn profile(caps: &Capabilities) -> Profile {
    let shadow_map_cap = match caps.available_memory {
        Some(bytes) if bytes < TIGHT_BYTES => Some(1024),
        Some(bytes) if bytes < PRESSED_BYTES => Some(2048),
        _ => None,
    };
    Profile {
        multi_draw: caps.multi_draw,
        shadow_map_cap: shadow_map_cap.map(|side| side.min(caps.max_texture_dimension_2d.max(1))),
    }
}

/// What the startup log says the renderer chose from.
pub fn describe(caps: &Capabilities, profile: &Profile) -> String {
    let mib =
        |bytes: Option<u64>| bytes.map_or("unknown".to_owned(), |b| format!("{} MiB", b >> 20));
    format!(
        "metal {}, unified memory {}, headroom {}, multi-draw {}, timestamps {}, {} cores; shadow map cap {}",
        caps.metal,
        caps.unified_memory,
        mib(caps.available_memory),
        caps.multi_draw,
        caps.timestamp_queries,
        caps.cores,
        profile
            .shadow_map_cap
            .map_or("none".to_owned(), |side| format!("{side} px")),
    )
}

static CAPABILITIES: OnceLock<Capabilities> = OnceLock::new();

/// Records what the renderer's adapter reported. The first record stands: a rebuilt renderer
/// runs on the same device.
pub fn record(caps: Capabilities) {
    let _ = CAPABILITIES.set(caps);
}

/// What the renderer's adapter reported, or the fallback (nothing known: every optional path
/// stays off) before one is made.
pub fn capabilities() -> Capabilities {
    CAPABILITIES.get().copied().unwrap_or_default()
}

/// The profile of the recorded capabilities.
pub fn current_profile() -> Profile {
    profile(&capabilities())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn adapter(backend: wgpu::Backend, device_type: wgpu::DeviceType) -> wgpu::AdapterInfo {
        wgpu::AdapterInfo {
            name: "Apple M4".into(),
            vendor: 0,
            device: 0,
            device_type,
            device_pci_bus_id: String::new(),
            driver: String::new(),
            driver_info: String::new(),
            backend,
            subgroup_min_size: 0,
            subgroup_max_size: 0,
            transient_saves_memory: None,
            limit_bucket: None,
        }
    }

    /// The profile follows the memory the system reports, and only that: the same features on
    /// a chip with more headroom keep the pack's own shadow map.
    #[test]
    fn the_shadow_map_cap_follows_the_headroom() {
        let caps = Capabilities::detect(
            &adapter(wgpu::Backend::Metal, wgpu::DeviceType::IntegratedGpu),
            wgpu::Features::MULTI_DRAW_INDIRECT_COUNT | wgpu::Features::TIMESTAMP_QUERY,
            &wgpu::Limits::default(),
            Some(5 << 30),
        );
        assert!(caps.metal && caps.unified_memory);
        assert!(caps.multi_draw && caps.timestamp_queries);
        assert_eq!(profile(&caps).shadow_map_cap, None);

        let pressed = Capabilities {
            available_memory: Some(3 << 30),
            ..caps
        };
        assert_eq!(profile(&pressed).shadow_map_cap, Some(2048));

        let tight = Capabilities {
            available_memory: Some(1 << 30),
            ..caps
        };
        assert_eq!(profile(&tight).shadow_map_cap, Some(1024));
    }

    /// A device that reports no headroom (every desktop) keeps the pack's own shadow map, and
    /// one whose texture limit is smaller than the cap takes the smaller side.
    #[test]
    fn a_device_without_a_headroom_or_with_small_textures_keeps_its_own() {
        let desktop = Capabilities::detect(
            &adapter(wgpu::Backend::Vulkan, wgpu::DeviceType::DiscreteGpu),
            wgpu::Features::empty(),
            &wgpu::Limits::default(),
            None,
        );
        assert!(!desktop.metal && !desktop.unified_memory);
        assert!(!desktop.multi_draw && !desktop.timestamp_queries);
        assert_eq!(profile(&desktop).shadow_map_cap, None);

        let small = Capabilities {
            available_memory: Some(1 << 30),
            max_texture_dimension_2d: 512,
            ..desktop
        };
        assert_eq!(profile(&small).shadow_map_cap, Some(512));
    }
}
