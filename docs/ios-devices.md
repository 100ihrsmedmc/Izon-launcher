# IZON on iPhone and iPad: devices, memory and settings

IZON is an arm64 app with an iOS/iPadOS 17.0 deployment target. “Can run IZON” means the device
can install iOS/iPadOS 17 or later; how well it runs is a separate question. Apple's supported
device list changes with every OS release, so check the current iOS release's list as well.

## Device families that meet the OS floor

| Family | Oldest examples that meet iOS/iPadOS 17 | What to expect |
| --- | --- | --- |
| iPhone | iPhone XS, XS Max and XR; iPhone SE (2nd generation) and later | A12 or newer. The 3–4 GB phones usually settle at a low render distance, especially with a shader pack. |
| iPad | iPad (6th generation, 2018) and later; iPad mini (5th generation) and later; iPad Air (3rd generation) and later; iPad Pro 11-inch (1st generation, 2018) and later; iPad Pro 12.9-inch (2nd generation, 2017) and later | The 2–4 GB iPads can launch; the launcher's slider stops at the 4-chunk floor on the smallest. M-series iPads have the most headroom. |

The app does not choose a profile by model name. It asks iOS how much memory the process may
still allocate (`os_proc_available_memory`) and reports the distance that fits. A free-signed
build loses the increased-memory-limit entitlement, so its ceiling can be lower than a
paid-signed build on the same device.

## The render-distance ceiling

The table in `crates/horizon-threads/src/memory_budget.rs` is the launcher slider's ceiling,
never a rewrite of a saved choice:

| Headroom iOS leaves the app | Ceiling |
| --- | --- |
| below 640 MiB | 4 chunks |
| 640–895 MiB | 6 chunks |
| 896–1279 MiB | 8 chunks |
| 1280–1791 MiB | 12 chunks |
| 1792–2559 MiB | 16 chunks |
| 2560 MiB or more | 24 chunks |

The player's own setting can be lower. A memory warning logs the distance that fits; it does not
change the setting. The numbers are conservative and come from the game's own peak figures, not
from a device-wide survey. They are not a promise that every device at that distance will hold
60 fps.

## Settings that matter most

| Device class | Starting point |
| --- | --- |
| 2–3 GB iPad or iPhone, little headroom | Render distance 4–6; simulation distance 4–5; no shader pack or **Performance** preset; Shader Shadow Distance 4–6; far terrain off; 60 fps target; Battery Mode for long sessions |
| 4 GB iPhone or iPad | Render distance 6–8; **Performance** preset with a pack; Shader Shadow Distance 6–8; far terrain off or a short distance |
| 6 GB iPad | Render distance 8–12; **Balanced** preset; Shader Shadow Distance 8–12; far terrain 32–64 |
| 8 GB iPad Pro (M-series) | Render distance 12–24 (the ceiling still applies); **Quality** or **Ultra**; Shader Shadow Distance Auto or 12–16; far terrain 64–128 |

The presets now set the shadow tier too: **Full Performance** 4 chunks, **Performance** 8,
**Balanced** 12; **Quality** and **Ultra** keep the pack's own `shadowDistance`. The tier only
limits shadows; the world's render distance is unchanged.

Other switches worth knowing:

- **Dynamic Resolution** is off by default. Turned on, it moves the resolution to hold the
  target frame rate; it is the only display setting that changes itself, and only when you ask.
- **TAA + Upscaling** are the largest frame-time saving on a phone; the Performance presets use
  them. A shader pack no longer changes either one for you.
- **Chunk Preloading** removes stutter when exploring a prepared area. It does not raise the
  frame rate and it is not a substitute for a lower render distance. Start at 1,000–10,000
  chunks on a phone, not 100,000.
- **Shader Shadow Distance** is the first thing to lower when a pack is GPU-bound. Regular
  chunks past the tier still use the pack's terrain program and lighting; optional far LOD
  tiles are the known exception and stay on the plain pipelines.
- **Battery Mode** caps frames and worker threads; it is for long sessions, not benchmarks.

## How to measure without inventing numbers

There is no device-wide “no bottlenecks” claim. Measure the device you have:

1. Record the iPad/iPhone model, iOS version, IPA version and build, world seed, coordinates,
   render distance, shader pack and Shader Shadow Distance.
2. Use a repeatable scene: stand still for 60 s, then walk a fixed route for 5 minutes. Note the
   thermal state before and after.
3. Read the game's own F3 frame time and the launcher's log (`logs/latest.log`). The log records
   the display rate and the memory headroom; it does not record a frame rate.
4. For a profile, attach Xcode and use **Metal System Trace** (GPU passes) and **Time Profiler**
   (streaming, lighting, meshing and the server thread). A capture names the device and the
   build, so it can be compared later.
5. Change one thing at a time: Shader Shadow Distance 8 vs 16, render distance 8 vs 16, pack on
   vs off. Keep the same scene.
6. On a desktop or CI, `cargo run --profile fast -p horizon-client -- --benchmark ...` and
   `HORIZON_SPIKES=MS` give reproducible frame-time data for the engine. Those runs are not a
   substitute for an iPad measurement.

Report the frame-time distribution (median, 1% low, worst frame), not a single “fps” number. A
result without the device, pack, scene and build is not comparable.
