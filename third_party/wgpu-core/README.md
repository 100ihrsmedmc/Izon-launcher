# wgpu-core

[wgpu-core](https://github.com/gfx-rs/wgpu) 30.0.1, the validation and resource layer under
`wgpu`, by the gfx-rs developers. Licensed under MIT or Apache-2.0; both licenses are in this
folder.

Vendored for one change: `pipeline_cache::adapter_key` gains a Metal arm, so a Metal pipeline
cache can be validated and persisted. Upstream only accepts Vulkan there and refuses every
other backend as unsupported, which would make the Metal `MTLBinaryArchive` cache in
`third_party/wgpu-hal` write nothing ([gfx-rs/wgpu#11241](https://github.com/gfx-rs/wgpu/pull/11241)).

The patch is the `wgt::Backend::Metal` arm of `adapter_key` in `src/pipeline_cache.rs`, marked
with a comment. Everything else is the crate as published. `Cargo.toml` in this folder is the
published (normalized) manifest; the workspace selects this copy through `[patch.crates-io]`.

Drop this folder and its `[patch.crates-io]` line, together with the `wgpu-hal` patch, once a
wgpu release carries a Metal pipeline cache of its own.
