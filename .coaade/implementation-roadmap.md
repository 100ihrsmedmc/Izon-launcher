# Implementation Roadmap: Independent Shader Render Distance

**Status:** 🚨 CURRENT IMPLEMENTATION INCOMPLETE  
**Required:** Full rendering pipeline modification  
**Environment:** macOS + Rust + Xcode + iPad for testing

---

## Quick Summary

### What We Have ✅
- Configuration system (storage, parsing, serialization)
- UI slider (0-128 chunks, 0 = Auto)
- Tests for configuration
- Shader expression changes (insufficient)

### What We Need 🔧
- Section distance calculation
- Visible section splitting by distance
- Dual draw list construction (shader + vanilla)
- Dual rendering pass execution
- Shadow pass distance integration

### Why Current Implementation Fails ❌
Changes `g.renderDistance` uniform → affects fog/expressions only  
Does NOT limit which sections receive shader processing  
All chunks still get full shader lighting/shadows/reflections  
**No performance improvement achieved**

---

## Phase 1: Core Distance System

### 1.1 Add Helper Functions

**File:** `crates/horizon-client-render/src/gfx.rs`  
**Location:** After struct definitions, before impl Renderer (~line 1500)

```rust
/// Calculates distance from camera to section center in blocks.
/// Used to determine whether a section receives shader processing.
fn section_distance_to_camera(
    section_key: (i32, i32, i32),  // (x, y, z) in section coords
    camera: glam::Vec3,             // Camera position in block coords
    min_y: i32,                     // World min Y in blocks
) -> f32 {
    // Section center in block coordinates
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
    // Auto mode: no split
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

**Unit Tests:**

```rust
#[cfg(test)]
mod shader_distance_tests {
    use super::*;
    
    #[test]
    fn distance_calculation_at_origin() {
        let camera = glam::Vec3::new(0.0, 64.0, 0.0);
        let min_y = -64;
        let section = (0, 8, 0);  // Section containing camera
        
        let dist = section_distance_to_camera(section, camera, min_y);
        // Camera at (0, 64, 0), section center at (8, 64, 8)
        // Distance = sqrt(64 + 64) ≈ 11.3
        assert!((dist - 11.3).abs() < 1.0);
    }
    
    #[test]
    fn distance_calculation_far_section() {
        let camera = glam::Vec3::new(0.0, 64.0, 0.0);
        let min_y = -64;
        let section = (16, 8, 0);  // 16 chunks away on X axis
        
        let dist = section_distance_to_camera(section, camera, min_y);
        // Distance ≈ 256 blocks (16 chunks * 16)
        assert!((dist - 256.0).abs() < 20.0);
    }
    
    #[test]
    fn split_respects_distance_boundary() {
        let visible = vec![
            mock_visible((0, 8, 0)),   // Near: 11 blocks
            mock_visible((8, 8, 0)),   // Near: 128 blocks
            mock_visible((16, 8, 0)),  // Far: 256 blocks
            mock_visible((24, 8, 0)),  // Far: 384 blocks
        ];
        
        let camera = glam::Vec3::new(0.0, 64.0, 0.0);
        let (shader, vanilla) = split_by_shader_distance(visible, camera, -64, 10);
        
        // 10 chunks = 160 blocks, so first 2 sections are near
        assert_eq!(shader.len(), 2);
        assert_eq!(vanilla.len(), 2);
    }
    
    #[test]
    fn auto_mode_no_split() {
        let visible = vec![
            mock_visible((0, 8, 0)),
            mock_visible((16, 8, 0)),
        ];
        
        let (shader, vanilla) = split_by_shader_distance(
            visible.clone(), 
            glam::Vec3::ZERO, 
            -64, 
            0  // Auto mode
        );
        
        assert_eq!(shader.len(), visible.len());
        assert_eq!(vanilla.len(), 0);
    }
}
```

---

## Phase 2: Renderer State Extension

### 2.1 Add State Variables

**File:** `crates/horizon-client-render/src/gfx.rs`  
**Location:** In `Renderer` struct definition (~line 1100)

```rust
pub struct Renderer {
    // ... existing fields ...
    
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
}
```

### 2.2 Initialize in Constructor

**Location:** `Renderer::new()` or `Renderer::from_device()` (~line 4000-5000)

```rust
vanilla_draws: Vec::new(),
vanilla_draw_pages: Vec::new(),
vanilla_solid_runs: PageRuns::new(),
vanilla_translucent_draws: Vec::new(),
shader_visible_cache: Vec::new(),
vanilla_visible_cache: Vec::new(),
```

---

## Phase 3: Visibility Splitting

### 3.1 Integration Point

**File:** `crates/horizon-client-render/src/gfx.rs`  
**Function:** `draw_frame()` or similar  
**Location:** After line 8495 (after `sections.walk()` populates `visible`)

**Before (current):**
```rust
// Line 8477-8495
let mut visible = std::mem::take(&mut self.visible);
visible.clear();
crate::spans::time("visibility", || {
    self.sections.walk(
        camera, radius, &Frusta(view, mirror),
        |k| !culling || reachable.contains(k),
        |x, z| { ... },
        gpu_frame,
        &mut visible,
    )
});

// visible now contains ALL sections
// Proceeds to draw list construction...
```

**After (new):**
```rust
// Line 8477-8495: Same as before
let mut visible = std::mem::take(&mut self.visible);
visible.clear();
crate::spans::time("visibility", || {
    self.sections.walk(
        camera, radius, &Frusta(view, mirror),
        |k| !culling || reachable.contains(k),
        |x, z| { ... },
        gpu_frame,
        &mut visible,
    )
});

// NEW: Split by shader render distance
let (shader_visible, vanilla_visible) = if pack_draws_terrain 
    && self.settings.horizon.shader_render_distance > 0 
{
    split_by_shader_distance(
        visible,
        glam::Vec3::from(camera),
        self.sections.min_y(),
        self.settings.horizon.shader_render_distance,
    )
} else {
    // No split: all sections use current rendering path
    (visible, vec![])
};

// Cache for later use
self.shader_visible_cache = shader_visible.clone();
self.vanilla_visible_cache = vanilla_visible.clone();

// Use shader_visible for existing draw list construction
let visible = shader_visible;

// Continue to draw list construction (line 8700+)...
```

**Key Points:**
- Shader pack active (`pack_draws_terrain`) triggers split
- Setting > 0 required (0 = Auto = no split)
- Both lists cached for use in multiple passes
- Existing code uses `shader_visible` without changes

---

## Phase 4: Dual Draw List Construction

### 4.1 Shader Section Draw Lists

**Location:** Lines 8700-9100 (existing code)  
**Change:** Use `shader_visible` (already done by Phase 3)

**Current code continues as-is**, building draw lists from visible sections.

### 4.2 Vanilla Section Draw Lists

**Location:** After line 9100 (after shader draw lists complete)

```rust
// Line 9100: Shader draw lists complete
// self.draws, self.draw_pages contain shader section draws

// NEW: Build vanilla draw lists
let vanilla_base = listed + shader_visible.len();
self.vanilla_draws.clear();
self.vanilla_draw_pages.clear();
self.vanilla_solid_runs.clear();
self.vanilla_translucent_draws.clear();

if !vanilla_visible.is_empty() {
    crate::spans::time("vanilla draw lists", || {
        let mut vanilla_opaque_draws = 0;
        
        for (i, v) in vanilla_visible.iter().enumerate() {
            let s = self.sections.get_mut(v.slot);
            let instance = (vanilla_base + i) as u32;
            
            // Solid faces (same logic as shader path)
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
                let distance = /* calculate distance for sorting */;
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
    });
}

let vanilla_solid_draws = self.vanilla_draws.len() as u32;
```

**Considerations:**
- Instance indices continue from shader list (`vanilla_base`)
- Same facing calculation logic as shader path
- Separate page grouping for efficient batching
- Translucent sections sorted independently

---

## Phase 5: Dual Rendering Pass

### 5.1 Terrain Pass Modification

**Location:** Lines 10200-10600  
**Current:** Single if/else for shader vs vanilla

**Before:**
```rust
if pack_draws_terrain {
    // ALL sections go through shader pipeline
    flat.draw(pass, &shader_calls, shader_vertices);
} else {
    // ALL sections go through vanilla pipeline
    self.draw_solid_sections(&mut pass, ...);
}
```

**After:**
```rust
let shader_section_count = self.shader_visible_cache.len();
let vanilla_section_count = self.vanilla_visible_cache.len();

// Pass 1: Shader sections (near)
if pack_draws_terrain && shader_section_count > 0 {
    crate::spans::time("shader terrain", || {
        // Existing shader rendering path
        if let Some(flat) = &self.flat {
            flat.draw(pass, &shader_calls, shader_vertices);
        }
        
        // ... existing shader pipeline code ...
    });
}

// Pass 2: Vanilla sections (far)
if vanilla_section_count > 0 {
    crate::spans::time("vanilla terrain", || {
        // Standard terrain pipeline
        pass.set_pipeline(&self.terrain_pipeline[alpha_mode]);
        
        // Opaque draws
        self.draw_solid_sections(
            &mut pass,
            &self.indirect,
            vanilla_base,
            0,
            vanilla_solid_draws
        );
        
        // Cutout draws (if split_solid)
        if split_solid {
            pass.set_pipeline(&self.terrain_pipeline[cutout_alpha]);
            // ... draw cutout sections ...
        }
        
        // Translucent draws
        if !self.vanilla_translucent_draws.is_empty() {
            // Sort by distance
            self.vanilla_translucent_draws.sort_unstable_by_key(
                |&(distance, ..)| std::cmp::Reverse(distance)
            );
            
            // Add to main translucent draws or render separately
            for &(_, _, draw, pages) in &self.vanilla_translucent_draws {
                self.draws.push(draw);
                self.draw_pages.push(pages);
            }
        }
    });
}
```

**Key Points:**
- Both passes run in same frame
- Shader pass draws near sections
- Vanilla pass draws far sections
- Both visible simultaneously
- No depth conflicts (different sections)

### 5.2 Other Passes

**Water Pass** (if `pack_draws_water`):
```rust
// Only shader sections go to pack's water program
if pack_draws_water && shader_section_count > 0 {
    // Existing pack water rendering
}

// Vanilla sections use standard water rendering
if vanilla_section_count > 0 {
    // Standard water pipeline
}
```

**Weather Pass** (if `pack_draws_weather`):
```rust
// Same pattern: shader sections to pack, vanilla sections to standard
```

---

## Phase 6: Shadow Pass Integration

### 6.1 Use Shader Distance for Shadows

**Location:** Lines 8514-8550

**Current:**
```rust
let light = ShadowCull {
    light: shadow_box(v),
    casters: v.view_casters.then(|| shadow_casters(cull_proj, v.light)),
    reach: v.distance,  // ← Pack's shadowDistance × shadowDistanceRenderMul
};
```

**Modified:**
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
    reach: shadow_distance_blocks,  // ← Use our distance, not pack's
};
```

**Rationale:**
- Shadows only from sections that have shader rendering
- Consistent with main terrain pass
- Prevents shadows from vanilla-rendered distant terrain

---

## Phase 7: Testing

### 7.1 Compilation Tests

**Environment:** macOS with Rust toolchain

```bash
cd /path/to/izon-launcher
cargo check --workspace
cargo test --lib shader_distance_tests
cargo build --release
```

**Expected:** No compilation errors, all unit tests pass

### 7.2 iPad Visual Tests

**Test 1: Basic Functionality**
1. Set world render distance: 16 chunks
2. Set shader render distance: 8 chunks
3. Load world with obvious shader pack (lighting/shadows)
4. Expected: Inner 8 chunks have shader effects, outer 8 chunks normal rendering

**Test 2: Boundary Transition**
1. Stand at exact boundary (8 chunks from origin)
2. Walk slowly across boundary
3. Expected: Smooth transition, no popping or flickering

**Test 3: Distance = 0 (Auto)**
1. Set shader render distance: 0 (Auto)
2. Expected: All chunks within render distance get shader effects (original behavior)

**Test 4: Distance > Render Distance**
1. Set shader render distance: 32
2. Set world render distance: 16
3. Expected: All 16 chunks get shader effects (clamped to render distance)

**Test 5: Performance**
1. Load heavy shader pack (SEUS, BSL, Complementary)
2. Set render distance: 32 chunks
3. Measure FPS baseline
4. Set shader render distance: 16 chunks
5. Expected: Noticeable FPS improvement (30-50%)

**Test 6: Multiple Shader Packs**
1. Test with 3-5 different shader packs
2. Expected: Works consistently across all packs

**Test 7: Shadow Consistency**
1. Enable pack with shadows
2. Set shader distance: 8 chunks
3. Expected: Shadows only from inner 8 chunks, distant terrain visible but no shadows

### 7.3 Edge Cases

**Test 8: Chunk Loading**
- Walk to load new chunks
- Expected: New chunks correctly assigned to shader/vanilla based on distance

**Test 9: Teleportation**
- Teleport across world
- Expected: Distance recalculated, correct sections in each category

**Test 10: Dimension Change**
- Travel between Overworld/Nether/End
- Expected: Setting applies consistently in all dimensions

**Test 11: Resource Pack Reload**
- Change shader pack
- Expected: Distance setting persists, works with new pack

---

## Implementation Timeline

### Realistic Estimate

**Phase 1-2:** 2-3 hours (helper functions, state variables)  
**Phase 3:** 1 hour (visibility splitting integration)  
**Phase 4:** 3-4 hours (dual draw list construction)  
**Phase 5:** 4-5 hours (dual rendering pass)  
**Phase 6:** 1 hour (shadow pass integration)  
**Phase 7:** 4-6 hours (testing and debugging)

**Total:** 15-20 hours of focused development + testing

### Prerequisites

✅ macOS development machine  
✅ Xcode installed and configured  
✅ Rust toolchain (cargo, rustc)  
✅ iOS device (iPhone/iPad) for testing  
✅ Multiple shader packs for testing  
✅ Familiarity with Rust, wgpu, and rendering pipelines

---

## Success Criteria

### Must Have ✅

- [ ] Code compiles without errors
- [ ] Unit tests pass
- [ ] Shader sections render with shader effects
- [ ] Vanilla sections render with normal lighting
- [ ] Both shader and vanilla sections visible simultaneously
- [ ] No crashes or GPU errors
- [ ] Setting persists across app restarts
- [ ] Performance improvement measurable (FPS increase)

### Should Have ✅

- [ ] Smooth boundary transition (no popping)
- [ ] Works with multiple shader packs
- [ ] Shadows consistent with distance setting
- [ ] Translucent rendering correct
- [ ] Water rendering correct
- [ ] No visual artifacts

### Nice to Have ⭐

- [ ] Automatic performance-based adjustment
- [ ] Per-pack distance presets
- [ ] Debug visualization of boundary
- [ ] Performance statistics overlay

---

## Risk Mitigation

### If Shader Rendering Breaks

**Symptoms:** Shader sections invisible, corrupted, or crash  
**Diagnosis:** Check draw list indices, instance counts, page grouping  
**Fallback:** Disable splitting, all sections go to shader path (original behavior)

### If Vanilla Rendering Breaks

**Symptoms:** Vanilla sections invisible or corrupted  
**Diagnosis:** Check pipeline binding, draw call parameters  
**Fallback:** Set shader_distance = 0 (Auto), no vanilla path used

### If Performance Regresses

**Symptoms:** FPS lower than before  
**Diagnosis:** Profile CPU/GPU, check draw call count  
**Solution:** Optimize page grouping, reduce list allocations

### If Boundary Has Artifacts

**Symptoms:** Popping, flickering, z-fighting at boundary  
**Diagnosis:** Check distance calculation, section assignment  
**Solution:** Add hysteresis (sections stay in category for N frames)

---

## Deployment Plan

### Pre-Deployment Checklist

- [ ] All tests pass on macOS
- [ ] Builds successfully for iOS
- [ ] Tested on physical iPad with 3+ shader packs
- [ ] Performance improvement confirmed (screenshots/video)
- [ ] No crashes after 30 minutes gameplay
- [ ] Setting UI works correctly
- [ ] Persistence verified (restart test)
- [ ] Code reviewed (if team available)

### Deployment Steps

1. **Merge to feature branch**
   - Branch: `feature/shader-render-distance-pipeline`
   - Commits: Atomic, well-documented
   
2. **Create pull request**
   - Description: Before/after screenshots, performance data
   - Testing notes: Devices tested, shader packs tested
   
3. **Beta testing** (if available)
   - Limited release to testers
   - Gather feedback
   
4. **Merge to main**
   - After approval and testing complete
   
5. **Tag release**
   - Version: v3.1.0 or similar
   - Release notes: Feature description, performance gains

### Post-Deployment

- Monitor crash reports
- Gather user feedback
- Address issues in patch releases
- Document any quirks with specific shader packs

---

## Current Status Summary

**What Exists:**
- ✅ Configuration (`shader_render_distance: u32`)
- ✅ UI slider (Shaders page)
- ✅ Config parsing/serialization
- ✅ Tests for config system
- ❌ Shader expression changes (insufficient)

**What's Missing:**
- 🔧 Section distance calculation
- 🔧 Visibility splitting
- 🔧 Dual draw list construction
- 🔧 Dual rendering pass
- 🔧 Shadow pass integration
- 🧪 iPad testing

**Commits to Review:**
- c06eee1: Initial UI and config
- 1488eea: Expression changes (insufficient)
- 08a7cdb, 0f12ada: Documentation

**Recommendation:**
- **DO NOT MERGE** current feature branch
- Implement Phases 1-7 with proper testing
- Create new branch when ready: `feature/shader-render-distance-pipeline`

---

**Roadmap Version:** 1.0  
**Last Updated:** 2026-12-04 19:47 AST
