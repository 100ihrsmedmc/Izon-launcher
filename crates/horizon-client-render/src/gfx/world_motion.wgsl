// MetalFX temporal motion vectors (`world_post.rs`): for each rendered pixel, where its
// content was in the previous frame, in normalized texture space with y down. MetalFX
// multiplies the vector by the input size, so a pixel that did not move writes zero.
//
// The world is rendered with this frame's jitter in its projection, and motion is measured
// in the unjittered frame MetalFX jitters itself, so the pixel's own jitter is removed
// first. Depth is Horizon's reversed projection (zero is the farthest); the reprojection
// matrix maps this frame's unjittered clip space to the previous frame's, camera movement
// included, so static geometry reprojects exactly and what moves on its own carries no
// motion of its own.
struct Motion {
    reproject: mat4x4<f32>,
    // xy: this frame's jitter in clip space.
    jitter: vec4<f32>,
};
@group(0) @binding(0) var depth: texture_2d<f32>;
@group(0) @binding(1) var<uniform> motion: Motion;

struct MotionOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) uv: vec2<f32>,
};

@vertex fn vs_motion(@builtin(vertex_index) i: u32) -> MotionOut {
    let p = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
    var out: MotionOut;
    out.clip = vec4(p * 2.0 - 1.0, 0.0, 1.0);
    out.uv = vec2(p.x, 1.0 - p.y);
    return out;
}

@fragment fn fs_motion(in: MotionOut) -> @location(0) vec4<f32> {
    let size = vec2<i32>(textureDimensions(depth));
    let p = clamp(vec2<i32>(in.uv * vec2<f32>(size)), vec2(0), size - 1);
    let d = textureLoad(depth, p, 0).r;
    // The jitter moved the scene by `jitter` in clip space, so this pixel shows the point
    // at `uv - jitter` of the unjittered picture.
    let uv = in.uv - motion.jitter.xy * vec2(0.5, -0.5);
    let ndc = vec2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0);
    let previous = motion.reproject * vec4(ndc, d, 1.0);
    // Behind the previous camera: no usable history for this pixel.
    if previous.w <= 1e-6 {
        return vec4(0.0);
    }
    let past = vec2(0.5, -0.5) * previous.xy / previous.w + 0.5;
    let velocity = past - uv;
    // More than half the frame is a cut or a bad depth, not motion.
    if any(abs(velocity) > vec2(0.5)) {
        return vec4(0.0);
    }
    return vec4(velocity, 0.0, 1.0);
}
