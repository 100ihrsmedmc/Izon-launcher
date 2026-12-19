//! iOS's EDR headroom: what `UIScreen` reports about the display the game presents to. wgpu
//! reads the equivalent macOS values (`NSScreen`) itself; on iOS it returns nothing, so the
//! game's display watch asks here instead.
//!
//! `currentEDRHeadroom` and `potentialEDRHeadroom` are multipliers over SDR white (`1.0`),
//! like macOS's, and carry no absolute nits. UIKit is main-thread-only, so a call off the
//! main thread reports nothing rather than risking undefined behaviour.

#[cfg(target_os = "ios")]
use objc2::MainThreadMarker;
#[cfg(target_os = "ios")]
use objc2::msg_send;
#[cfg(target_os = "ios")]
use objc2::rc::Retained;
#[cfg(target_os = "ios")]
use objc2::runtime::{AnyClass, AnyObject};

/// What `UIScreen` reports for the game's display, in wgpu's terms: its EDR headroom, and
/// whether it is showing EDR now. `None` off the main thread, or when the screen gives no
/// usable value.
#[cfg(target_os = "ios")]
pub fn display_hdr_info() -> Option<wgpu::DisplayHdrInfo> {
    if MainThreadMarker::new().is_none() {
        static WARN_ONCE: std::sync::Once = std::sync::Once::new();
        WARN_ONCE.call_once(|| {
            log::warn!(
                "Horizon HDR: the iOS display was read off the main thread; HDR stays SDR until it is read there"
            );
        });
        return None;
    }
    let screen_class = AnyClass::get(c"UIScreen")?;
    // Safety: `UIScreen` is main-thread-only, and this is the main thread.
    let screen: Option<Retained<AnyObject>> = unsafe { msg_send![screen_class, mainScreen] };
    let screen = screen?;
    // Safety: `UIScreen` answers both selectors from iOS 16, below the app's iOS 17 floor;
    // `CGFloat` is `f64` on the 64-bit iOS targets this builds for.
    let (current, potential): (f64, f64) = unsafe {
        (
            msg_send![&*screen, currentEDRHeadroom],
            msg_send![&*screen, potentialEDRHeadroom],
        )
    };
    headroom_info(current, potential)
}

/// The report `current` and `potential` EDR headroom make; `None` when neither is usable.
/// Potential is fixed for a screen, current follows its brightness, so only potential says
/// whether the display can show HDR (as macOS's does).
fn headroom_info(current: f64, potential: f64) -> Option<wgpu::DisplayHdrInfo> {
    let usable = |v: f64| v.is_finite().then_some(v as f32).filter(|&v| v > 0.0);
    let (current, potential) = (usable(current), usable(potential));
    if current.is_none() && potential.is_none() {
        return None;
    }
    Some(wgpu::DisplayHdrInfo {
        luminance: None,
        headroom: Some(wgpu::DisplayHeadroom {
            current,
            potential,
            reference: None,
        }),
        chromaticity: None,
        coarse: Some(wgpu::DisplayCoarseRange {
            high_dynamic_range: current.map(|n| n > 1.0),
            gamut: None,
        }),
        bits_per_color: None,
    })
}

#[cfg(test)]
mod tests {
    use super::headroom_info;

    #[test]
    fn the_edr_multipliers_become_headroom_and_hdr() {
        let info = headroom_info(1.0, 4.0).unwrap();
        let headroom = info.headroom.unwrap();
        assert_eq!(
            (headroom.current, headroom.potential),
            (Some(1.0), Some(4.0))
        );
        // A screen that is not showing EDR now can still be asked to.
        assert_eq!(info.coarse.unwrap().high_dynamic_range, Some(false));
        assert_eq!(info.luminance, None);
    }

    #[test]
    fn unusable_readings_report_nothing() {
        for (current, potential) in [(f64::NAN, f64::INFINITY), (0.0, -1.0), (0.0, 0.0)] {
            assert!(
                headroom_info(current, potential).is_none(),
                "{current} {potential}"
            );
        }
        // One usable value is enough: current may be missing while potential is not.
        assert!(headroom_info(f64::NAN, 2.0).is_some());
        assert!(headroom_info(2.0, f64::NAN).is_some());
    }
}
