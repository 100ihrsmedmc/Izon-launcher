# The pipeline cache

Every `create_render_pipeline` and `create_compute_pipeline` asks the driver to turn a shader
into machine code the GPU can run. On Metal that means translating Horizon's WGSL to MSL,
compiling the MSL to AIR, and handing the AIR to the Metal compiler, which on a large shader
pack is where most of a cold start goes. The results are worth keeping: they are the same
every launch, and the work is done again only because nothing on disk remembers it.

Horizon keeps them. `cache/pipelines.bin` in the game folder holds one blob of compiled
pipelines, written once the start-up pipelines exist and read back on the next launch, so a
warm start asks the driver to load code instead of compiling it.

## What carries the cache

`gfx/pipeline_cache.rs` opens a `wgpu::PipelineCache` right after the device is created and
`current()` returns it to every pipeline the crate builds. `gfx.rs`'s descriptors all pass
`cache: pipeline_cache::current()`, so nothing is created outside it; three descriptors build
on another with `..descriptor` and inherit it that way.

On Metal the cache is an `MTLBinaryArchive`, the approach of
[gfx-rs/wgpu#9623](https://github.com/gfx-rs/wgpu/pull/9623). wgpu 30.0.1 left the Metal
implementation of `create_pipeline_cache` as a stub that returns an error, so
`third_party/wgpu-hal` implements it: the archive is set on each pipeline descriptor, which
makes the driver look there before compiling, and each pipeline that was built is added back to
the archive for the next run. `MTLBinaryArchive` only loads from and serializes to a file URL,
so both directions go through a scratch file in the temp directory.

`third_party/wgpu-core` is vendored for the other half: `pipeline_cache::adapter_key` refuses a
pipeline cache on every backend but Vulkan, so without a Metal arm there
([gfx-rs/wgpu#11241](https://github.com/gfx-rs/wgpu/pull/11241)) the blob would always come back
empty. The two patches are one feature and are dropped together when a wgpu release carries
them.

## Cache keys and invalidation

The blob is not trusted on its own. wgpu-core writes a key beside the data — the backend, the
adapter's name and device/vendor ids, and the driver's version string, which on Metal carries
the OS and Metal version — and refuses a blob whose key does not match the machine it is opened
on. A cache copied to another iPad, or one left from before a system update, therefore does not
load: the archive rejects it, the run is cold, and a fresh blob replaces it. Nothing about the
key is an address or a build timestamp, so the same build on the same machine keeps its cache
across restarts and reinstalls.

Inside the archive Metal does its own matching: a pipeline whose shaders, vertex layout, render
targets or state changed is a different pipeline and is compiled. Horizon does not add a
version of its own on top, so changing a shader does not throw the whole file away.

## Limits and fallbacks

- Only adapters that offer `Features::PIPELINE_CACHE` get one. That is Metal (through the
  archive) and Vulkan; elsewhere `current()` is `None`, every pipeline passes `cache: None`, and
  the renderer behaves exactly as it did before. The feature is requested with the adapter's
  other optional ones, so a device without it is not refused.
- The file is capped at 64 MiB. A larger blob is treated as a cache that has collected pipelines
  for builds no longer installed: it is deleted and the next run starts cold rather than reading
  it.
- Writing goes through a temporary file beside the target and a rename, so a crash mid-write
  leaves the previous blob intact.
- A missing, unreadable, empty or oversized file is no cache, not an error. A save that fails is
  logged and the launch continues.
- Pipelines a shader pack adds after start-up are created with the cache and so can load from it,
  but are not written: the file is written once, after the start-up pipelines exist.

## Checking it

The start-up log says which of the two runs happened:

```
Horizon renderer: pipeline cache seeded from the last run (18874368 bytes read)
Horizon renderer: pipeline cache cold (0 bytes to read)
Horizon renderer: no persistent pipeline cache on Metal (the adapter does not offer one)
```

and the end of the start-up sequence says what was written:

```
Horizon renderer: pipeline cache saved, 18874368 bytes to /…/cache/pipelines.bin
```

`pipeline_cache::stats()` returns the same numbers (`created`, `seeded`, `loaded_bytes`,
`saved_bytes`). To force a cold run, delete `cache/pipelines.bin`.

A blob being handed to the driver does not prove the driver used it: Metal validates each
pipeline against the archive and a miss is silent. The number that matters is the time from the
device being created to the last start-up pipeline, and it is measured the way the other frame
times are, in `docs/graphics.md`.

## What is not measured

There is no Apple GPU in the environment these changes were written in, so the cold and warm
start times, the hit rate, the file size on a real shader pack and the effect on 1% lows are
still to be measured on the iPad Pro M4. The steps are: start the game twice with
`cache/pipelines.bin` deleted and then present, and compare the start-up log's pipeline phase
and the frame times from `horizon-ctl`'s benchmark; then repeat with the shader pack that is
used in play, since that is where the pipeline count is highest.
