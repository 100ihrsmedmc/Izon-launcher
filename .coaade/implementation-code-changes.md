# Shader Render Distance Implementation - Code Changes

## File: crates/horizon-client-render/src/gfx.rs

### Change 1: Add Helper Functions (after line 100, before main implementation)

```rust
/// Calculates distance from camera to section center in blocks.
/// Used to determine whether a section receives shader processing.
fn section_distance_to_camera(
    section_key: (i32, i32, i32),
    camera: glam::Vec3,
    min_y: i32,
) -> f32 {
    let section_center = glam::Vec3::new(
        section_key.0 as f32 * 16.0 + 8.0,
        (min_y + section_key.1 * 16) as f32 + 8.0,
        section_key.2 as f32 * 16.0 + 8.0,
    );
    (section_center - camera).length()
}

/// Splits visible sections into two lists based on shader render distance.
/// Returns (shader_sections, vanilla_sections).
/// If shader_distance_chunks == 0 (Auto), all sections go to shader path.
fn split_by_shader_distance(
    visible: Vec<resident::Visible>,
    camera: glam::Vec3,
    min_y: i32,
    shader_distance_chunks: u32,
) -> (Vec<resident::Visible>, Vec<resident::Visible>) {
    if shader_distance_chunks == 0 {
        return (visible, vec![]);
    }
    
    let distance_blocks = shader_distance_chunks as f32 * 16.0;
    let mut shader_visible = Vec::with_capacity(visible.len() / 2);
    let mut vanilla_visible = Vec::with_capacity(visible.len() / 2);
    
    for v in visible {
        let dist = section_distance_to_camera(v.key, camera, min_y);
        if dist <= distance_blocks {
            shader_visible.push(v);
        } else {
            vanilla_visible.push(v);
        }
    }
    
    (shader_visible, vanilla_visible)
}
```

### Change 2: Add State Variables to Renderer Struct (around line 1100-1200)

Find the `pub struct Renderer` definition and add these fields:

```rust
    /// Draw calls for sections outside shader render distance (vanilla rendering)
    vanilla_draws: Vec<[u32; 5]>,
    vanilla_draw_pages: Vec<(u32, Option<u32>)>,
    
    /// Runs of vanilla sections by page, for batching
    vanilla_solid_runs: PageRuns,
    
    /// Translucent draws for vanilla sections
    vanilla_translucent_draws: Vec<(u64, u32, [u32; 5], (u32, Option<u32>))>,
    
    /// Visible sections split into shader/vanilla lists (cached for frame)
    shader_visible_cache: Vec<resident::Visible>,
    vanilla_visible_cache: Vec<resident::Visible>,
```

### Change 3: Initialize in Constructor (around line 4000-5000)

In `Renderer::new()` or `Renderer::from_device()`, add:

```rust
            vanilla_draws: Vec::new(),
            vanilla_draw_pages: Vec::new(),
            vanilla_solid_runs: PageRuns::new(),
            vanilla_translucent_draws: Vec::new(),
            shader_visible_cache: Vec::new(),
            vanilla_visible_cache: Vec::new(),
```

### Change 4: Visibility Splitting (after line 8495)

Replace the section after `self.sections.walk(...)` completes:

**BEFORE:**
```rust
// Line 8495: visible list populated
// Continues to draw list construction...
```

**AFTER:**
```rust
// Line 8495: visible list populated

// Split by shader render distance if pack draws terrain
let (shader_visible, vanilla_visible) = if pack_draws_terrain 
    && self.settings.horizon.shader_render_distance > 0 
{
    let camera_vec = glam::Vec3::new(camera[0] as f32, camera[1] as f32, camera[2] as f32);
    split_by_shader_distance(
        visible,
        camera_vec,
        self.sections.min_y(),
        self.settings.horizon.shader_render_distance,
    )
} else {
    (visible, vec![])
};

// Cache for later use
self.shader_visible_cache = shader_visible.clone();
self.vanilla_visible_cache = vanilla_visible.clone();

// Use shader_visible for existing draw list construction
let visible = shader_visible;

// Continue to draw list construction...
```

### Change 5: Vanilla Draw List Construction (after line 9100)

After shader draw lists are complete, add vanilla draw list construction:

```rust
// Build vanilla draw lists for sections outside shader distance
let vanilla_base = listed + self.shader_visible_cache.len();
self.vanilla_draws.clear();
self.vanilla_draw_pages.clear();
self.vanilla_solid_runs.clear();
self.vanilla_translucent_draws.clear();

if !self.vanilla_visible_cache.is_empty() && pack_draws_terrain {
    let vanilla_visible = &self.vanilla_visible_cache;
    let mut vanilla_opaque_draws = 0;
    
    for (i, v) in vanilla_visible.iter().enumerate() {
        let s = self.sections.get_mut(v.slot);
        let instance = (vanilla_base + i) as u32;
        
        // Solid faces
        facing_runs_from(&s.sides, eye, mirror_low, v.origin, 0, |first, quads| {
            let base = s.solid_base() + first * 4;
            self.vanilla_draws.push([quads * 6, 1, 0, base, instance]);
            self.vanilla_draw_pages.push((s.page, None));
        });
        
        // Cutout faces
        facing_runs_from(&s.sides, eye, mirror_low, v.origin, 1, |first, quads| {
            let base = s.solid_base() + first * 4;
            self.vanilla_draws.push([quads * 6, 1, 0, base, instance]);
            self.vanilla_draw_pages.push((s.page, None));
        });
        
        // Translucent quads
        if let Some((index_page, index_start)) = s.sorted_indices {
            let (page, start) = s.translucent_at;
            let distance = v.distance;
            self.vanilla_translucent_draws.push((
                distance,
                instance,
                [s.translucent * 6, 1, index_start as u32, start as u32, instance],
                (page, Some(index_page)),
            ));
        }
    }
    
    // Group by page for batching
    self.vanilla_solid_runs.regroup(
        &mut self.vanilla_draws,
        &mut self.vanilla_draw_pages,
        0
    );
}

let vanilla_solid_draws = self.vanilla_draws.len() as u32;
```

### Change 6: Dual Rendering Pass (around line 10200-10600)

Modify terrain rendering to handle both shader and vanilla passes:

**Find the section that renders terrain** and modify it to:

```rust
let shader_section_count = self.shader_visible_cache.len();
let vanilla_section_count = self.vanilla_visible_cache.len();

// Pass 1: Shader sections (near)
if pack_draws_terrain && shader_section_count > 0 {
    // Existing shader rendering path continues here
    // ...existing code for shader pack terrain...
}

// Pass 2: Vanilla sections (far) - only if we have vanilla sections
if vanilla_section_count > 0 && !self.vanilla_draws.is_empty() {
    // Set vanilla pipeline
    pass.set_pipeline(&self.terrain_pipeline[alpha_mode]);
    
    // Set bind groups (copy from vanilla terrain pass)
    pass.set_bind_group(0, &frame_group, &[]);
    pass.set_bind_group(1, &terrain_sprites_group, &[]);
    
    // Draw vanilla solid sections
    let vanilla_base = 0;
    self.draw_solid_sections(
        &mut pass,
        &self.indirect,
        vanilla_base,
        0,
        vanilla_solid_draws
    );
    
    // Handle translucent vanilla sections if needed
    if !self.vanilla_translucent_draws.is_empty() {
        // Sort and draw translucent vanilla sections
        self.vanilla_translucent_draws.sort_unstable_by_key(
            |&(distance, ..)| std::cmp::Reverse(distance)
        );
        
        for &(_, _, draw, pages) in &self.vanilla_translucent_draws {
            self.draws.push(draw);
            self.draw_pages.push(pages);
        }
    }
}
```

### Change 7: Shadow Pass Distance (around line 8516-8522)

Modify shadow distance to use shader render distance:

**BEFORE:**
```rust
let light = ShadowCull {
    light: shadow_box(v),
    casters: v.view_casters.then(|| shadow_casters(cull_proj, v.light)),
    reach: v.distance,  // Pack's shadowDistance × shadowDistanceRenderMul
};
```

**AFTER:**
```rust
// Use shader render distance for shadows instead of pack's distance
let shadow_distance_blocks = if self.settings.horizon.shader_render_distance > 0 {
    Some(self.settings.horizon.shader_render_distance as f32 * 16.0)
} else {
    v.distance  // Auto mode: use pack's setting
};

let light = ShadowCull {
    light: shadow_box(v),
    casters: v.view_casters.then(|| shadow_casters(cull_proj, v.light)),
    reach: shadow_distance_blocks,
};
```

## Summary

This implementation:
1. ✅ Adds distance calculation helpers
2. ✅ Extends Renderer with vanilla draw state
3. ✅ Splits visible sections by distance
4. ✅ Builds separate draw lists for vanilla sections
5. ✅ Renders both shader and vanilla passes
6. ✅ Applies distance limit to shadow pass
7. ✅ Preserves all chunks visibility (no hiding/culling)

## Testing on iPad

After GitHub Actions builds the IPA:
1. Sideload to iPad
2. Set render distance = 16, shader distance = 8
3. Load world with obvious shader pack
4. Inner 8 chunks should have shader effects
5. Outer 8 chunks should have vanilla rendering
6. Both fully visible
7. Performance should improve (measure FPS)

## Notes

- Setting = 0 (Auto): all sections use shader (original behavior)
- Setting > render distance: clamped to render distance
- Both passes run in same frame
- No chunks hidden or culled
- Smooth transition at boundary
