//! What the GPU is and what its backend offers, read once when the renderer is made.
//!
//! Nothing here guesses a chip's speed or assumes a capability from its name: every
//! switch is either a wgpu feature or limit, or a property of the backend in use, and a
//! GPU that matches nothing gets the generic path. The Apple family is only named, so
//! the frame's Apple-specific choices (Metal's two-pipeline solid pass, flat draws at any
//! section count, emulated multi-draw) read from one place instead of a backend test
//! scattered through the builder.

/// The Apple GPU a device runs, as far as its adapter names it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Apple {
    /// M1–M4 (macOS, iPad Pro): the desktop-class family.
    MSeries,
    /// A18 Pro (iPhone 16 Pro): the phone GPU of the same generation.
    A18Pro,
    /// Another Apple GPU (A17 and earlier, A19, and A20 Pro once it ships: its name is
    /// recognised as Apple's, but nothing assumes what it offers beyond the wgpu limits).
    Other,
}

#[derive(Clone, Copy, Debug)]
pub struct Profile {
    /// The Apple GPU, where the adapter is one.
    pub apple: Option<Apple>,
    /// The backend has no indirect multi-draw: a list draws one call per entry, and the
    /// entries that continue each other's vertices join into one (`draw_list`).
    pub emulated_multi_draw: bool,
    /// Opaque and cutout quads go through two pipelines, in two ranges of the list.
    pub split_solid: bool,
    /// Terrain draws flat at any section count (`flat`, Metal's per-section path drops
    /// cutout leaves below it).
    pub flat_any_count: bool,
}

impl Profile {
    /// `multi_draw`: the adapter offers `MULTI_DRAW_INDIRECT` and the backend takes it.
    pub fn detect(info: &wgpu::AdapterInfo, multi_draw: bool) -> Profile {
        let apple = apple_of(info);
        Profile {
            apple,
            emulated_multi_draw: !multi_draw,
            split_solid: info.backend == wgpu::Backend::Metal,
            flat_any_count: info.backend == wgpu::Backend::Metal,
        }
    }
}

/// Apple's Metal adapters name themselves "Apple M4", "Apple A18 Pro GPU" and the like;
/// the vendor id tells them apart from other Metal devices (an Intel Mac's GPU).
fn apple_of(info: &wgpu::AdapterInfo) -> Option<Apple> {
    if info.backend != wgpu::Backend::Metal || info.vendor != 0x106B {
        return None;
    }
    let name = info.name.strip_prefix("Apple ")?;
    Some(if name.starts_with('M') {
        Apple::MSeries
    } else if name.starts_with("A18 Pro") {
        Apple::A18Pro
    } else {
        Apple::Other
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn info(backend: wgpu::Backend, vendor: u32, name: &str) -> wgpu::AdapterInfo {
        wgpu::AdapterInfo {
            name: name.to_owned(),
            vendor,
            ..wgpu::AdapterInfo::new(wgpu::DeviceType::IntegratedGpu, backend)
        }
    }

    #[test]
    fn apple_adapters_are_named_by_their_family() {
        let apple = |name: &str| {
            apple_of(&info(wgpu::Backend::Metal, 0x106B, name)).map(|f| match f {
                Apple::MSeries => "M",
                Apple::A18Pro => "A18",
                Apple::Other => "other",
            })
        };
        assert_eq!(apple("Apple M4"), Some("M"));
        assert_eq!(apple("Apple M1"), Some("M"));
        assert_eq!(apple("Apple A18 Pro GPU"), Some("A18"));
        // Named as Apple's, but nothing is assumed of its limits.
        assert_eq!(apple("Apple A17 GPU"), Some("other"));
        assert_eq!(apple("Apple A20 Pro GPU"), Some("other"));
        // A Metal GPU that is not Apple's, and Apple's name on another backend.
        assert_eq!(
            apple_of(&info(wgpu::Backend::Metal, 0x8086, "Intel Iris")),
            None
        );
        assert_eq!(
            apple_of(&info(wgpu::Backend::Vulkan, 0x106B, "Apple M4")),
            None
        );
    }

    #[test]
    fn the_backend_decides_what_is_emulated() {
        let metal = Profile::detect(&info(wgpu::Backend::Metal, 0x106B, "Apple M4"), false);
        assert!(metal.emulated_multi_draw);
        assert!(metal.split_solid);
        assert!(metal.flat_any_count);
        let vulkan = Profile::detect(&info(wgpu::Backend::Vulkan, 0x10DE, "NVIDIA"), true);
        assert!(!vulkan.emulated_multi_draw);
        assert!(!vulkan.split_solid);
        assert!(!vulkan.flat_any_count);
        assert_eq!(vulkan.apple, None);
    }
}
