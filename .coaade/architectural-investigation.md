# Architectural Investigation: Independent Shader Render Distance

**Investigation Date:** 2026-12-04  
**Branch:** feature/v3.0.0-enhancements  
**Goal:** Implement truly independent shader render distance that limits expensive shader passes while keeping all chunks visible

---

## Executive Summary

**Current Implementation Status:** ❌ INCOMPLETE

The existing implementation (commits c06eee1, 1488eea, 08a7cdb, 0f12ada) only modifies shader *expressions* (`g.renderDistance`), NOT the actual rendering pipeline. All chunks still receive full shader processing regardless of the setting.

**What's Really Needed:** Modify section submission to shader-specific passes based on distance from player, while ensuring normal rendering path handles distant chunks.

---

## Section 1: Current Rendering Architecture

### 1.1 Main Render Function Flow

**File:** `crates/horizon-client-render/src/gfx.rs`

**Entry Point:** `fn render(&mut self, frame: &Frame) -> Result<bool>` (line 7708)

**Key Flow:**
1. **Line 7708-7752:** Main render orchestration
2. **Line 7723:** Calls `self.draw_frame(frame, None, self.output)`
3. **Line 8350-8900:** Section visibility determination and draw list construction

### 1.2 Section Visibility System

**Primary Function:** `self.sections.walk()` (line 8483-8494)

```rust
// Lines 8477-8495
let mut visible = std::mem::take(&mut self.visible);
visible.clear();
crate::spans::time("visibility", || {
    self.sections.walk(
        camera,
        radius,                    // ← render_distance in chunks
        &Frusta(view, mirror),     // ← frustum culling
        |k| !culling || reachable.contains(k),  // ← occlusion culling
        |x, z| { ... },           // ← LOD cutout sections
        gpu_frame,
        &mut visible,              // ← OUTPUT: visible sections
    )
});
```

**Key Variables:**
- `visible`: Vector of `resident::Visible` - sections within render distance and frustum
- `radius`: `(frame.detail_distance / 16.0) as i32` - render distance in chunks
- `camera`: Player position in chunk coordinates

### 1.3 Shadow Distance Limiting (Reference Implementation)

**Lines 8514-8550:** Shadow pass already implements distance-limited section submission

```rust
let mut shadow_visible = std::mem::take(&mut self.shadow_visible);
shadow_visible.clear();
if let Some(v) = &shadow_view {
    let radius = (frame.detail_distance / 16.0) as i32;
    let light = ShadowCull {
        light: shadow_box(v),
        casters: v.view_casters.then(|| shadow_casters(cull_proj, v.light)),
        reach: v.distance,  // ← DISTANCE LIMIT IN BLOCKS
    };
    
    // Within unculled distance: all sections
    if let Some(d) = v.unculled {
        let all = ShadowCull {
            light: Frustum { planes: [glam::Vec4::W; 6] },
            casters: None,
            reach: v.distance,  // ← Key parameter
        };
        let near = radius.min((d / 16.0).ceil() as i32);
        self.sections.visible(
            camera,
            near,       // ← Radius limit
            &all,       // ← Culling with reach parameter
            |_| true,
            |_, _| false,
            &mut shadow_visible,  // ← OUTPUT
        );
    }
    
    // Outside unculled: only sections in light frustum
    self.sections.visible(camera, radius, &light, |_| true, |_, _| false, &mut boxed);
}
```

**Key Insight:** `ShadowCull::reach` (line 76-80 in `gfx/external.rs`) limits sections by distance:

```rust
/// `shadowDistance × shadowDistanceRenderMul`: only what lies within
/// this many blocks of the camera along each axis, a cube around it.
pub reach: Option<f32>,
```

**Distance Check Implementation** (`gfx/external.rs` lines 85-94):

```rust
fn within_reach(&self, min: Vec3, max: Vec3, whole: bool) -> bool {
    let (min, max) = (min - SHADOW_CASTER_MARGIN, max + SHADOW_CASTER_MARGIN);
    self.reach.is_none_or(|d| {
        if whole {
            min.cmpge(Vec3::splat(-d)).all() && max.cmple(Vec3::splat(d)).all()
        } else {
            max.cmpge(Vec3::splat(-d)).all() && min.cmple(Vec3::splat(d)).all()
        }
    })
}
```

---

## Section 2: Shader Pack Rendering Path

### 2.1 Shader Pack Detection

**Lines 8296-8300, 9818:**

```rust
// Line 8296: Determine if pack draws terrain
let pack_terrain = !frame.title
    && self.pack_post.is_some()
    && self.pack_terrain.is_some()
    && !warp_on;

// Line 9818: Actual drawing decision
let pack_draws_terrain = pack_terrain && flat_frame == self.pack_terrain_flat;
```

**Key Variables:**
- `self.pack_post`: `Option<(PackPost, Option<PackTerrain>)>` - Shader pack post-processing
- `self.pack_terrain`: Whether pack has terrain programs
- `pack_draws_terrain`: Boolean - whether THIS frame uses shader pack for terrain

### 2.2 Draw List Construction

**Lines 8700-9100:** Sections are added to draw lists

**Three Main Lists:**
1. **`self.draws`** / **`self.draw_pages`**: Primary solid draws (lines 8731-8893)
2. **`self.translucent_draws`**: Translucent/transparent quads (lines 8977-9016)
3. **`shadow_draws`**: Shadow pass draws (lines 9023-9098)

**Example Section Addition** (line 8731-8752):

```rust
for (i, v) in visible.iter().enumerate() {
    let s = self.sections.get_mut(v.slot);
    // ... mesh data ...
    
    // Add solid faces
    facing_runs_from(&s.sides, eye, mirror_low, v.origin, 0, |first, quads| {
        indices += quads * 6;
        let base = s.solid_base() + first * 4;
        self.draws.push([quads * 6, instances, 0, base, i as u32]);
        self.draw_pages.push((s.page, None));
    });
    
    // Add cutout/transparent
    facing_runs_from(&s.sides, eye, mirror_low, v.origin, 1, |first, quads| {
        // ... similar push to draws
    });
}
```

### 2.3 Actual Drawing Calls

**Lines 10200-10600:** Different paths based on `pack_draws_terrain`

**Vanilla Path** (when `!pack_draws_terrain`):
```rust
// Line 10291-10310: Standard terrain rendering
if !pack_draws_terrain {
    // Set pipelines
    pass.set_pipeline(&self.terrain_pipeline[alpha_mode]);
    // Draw sections
    self.draw_solid_sections(&mut pass, &self.indirect, 0, 0, solid_draws);
}
```

**Shader Pack Path** (when `pack_draws_terrain`):
```rust
// Line 10464-10550: Pack terrain programs
_ if pack_draws_terrain => {
    // Shader pack draws ALL sections in visible list
    if let Some(flat) = &self.flat {
        // Uses flat draw system
        flat.draw(pass, &flat.calls[calls.clone()], vertices);
    }
}
```

---

## Section 3: Critical Problem Identified

### 3.1 All Sections Go to Shader Pack

**Current Behavior:**
- When `pack_draws_terrain` is true, ALL sections in `visible` list are sent to shader pipeline
- NO distance checking happens before shader pass submission
- Shadow pass has distance limiting, but main terrain pass does NOT

**Code Evidence** (lines 10464-10550):
- Shader pack receives entire `visible` list
- No filtering by `shader_render_distance`
- No dual-path rendering (shader + vanilla)

### 3.2 Why Expression Changes Don't Help

**What We Changed:**
- `Frame.render_distance` value passed to shader expressions (line 9185 in `game.rs`)
- Affects fog calculations and Polytone modifiers
- Changes shader *uniforms* but NOT which sections receive shader processing

**What Actually Happens:**
1. User sets `shader_render_distance = 16`
2. Fog expressions see `renderDistance = 16`
3. But shader lighting/shadows/reflections still run on all 32 chunks (or whatever render distance is)
4. Expensive shader work NOT reduced

---

## Section 4: Correct Implementation Strategy

### 4.1 Architectural Approach

**Goal:** Split visible sections into two lists based on distance from player:
1. **Near sections** (within `shader_render_distance`): Full shader pipeline
2. **Far sections** (beyond `shader_render_distance`): Vanilla rendering

**Key Requirements:**
- Both lists drawn in same frame
- Far sections remain fully visible (not culled, not hidden)
- Smooth transition at boundary
- Performance optimized (avoid duplicate work)

### 4.2 Implementation Points

#### Point A: Section List Splitting (SAFEST)

**Location:** After visibility walk, before draw list construction  
**File:** `crates/horizon-client-render/src/gfx.rs`  
**Lines:** 8495-8700

**Pseudocode:**
```rust
// After line 8495: visible list is populated
let mut shader_visible = vec![];
let mut vanilla_visible = vec![];

if pack_draws_terrain && shader_render_distance > 0 {
    let distance_blocks = shader_render_distance as f32 * 16.0;
    
    for v in visible {
        let section_pos = glam::Vec3::new(
            v.key.0 as f32 * 16.0 + 8.0,
            (layout.min_y() + v.key.1 * 16) as f32 + 8.0,
            v.key.2 as f32 * 16.0 + 8.0,
        );
        let camera_pos = glam::Vec3::from(camera);
        let dist = (section_pos - camera_pos).length();
        
        if dist <= distance_blocks {
            shader_visible.push(v);
        } else {
            vanilla_visible.push(v);
        }
    }
} else {
    // No split: all sections go to current path
    shader_visible = visible;
}

// Continue with draw list construction using shader_visible
// Add second pass for vanilla_visible
```

#### Point B: Dual Draw List Construction

**Location:** Lines 8700-9100  
**Current:** Single draw list for all visible sections  
**New:** Two draw lists based on split

**Challenges:**
- Maintain draw call batching
- Handle translucent sorting
- Manage indirect buffers
- Keep page grouping efficient

#### Point C: Dual Rendering Passes

**Location:** Lines 10200-10600  
**Current:** Either shader OR vanilla for all terrain  
**New:** Shader for near, vanilla for far

**Pseudocode:**
```rust
// Shader pass for near sections
if pack_draws_terrain && shader_section_count > 0 {
    // Existing shader path
    flat.draw(pass, &shader_calls, shader_vertices);
}

// Vanilla pass for far sections
if vanilla_section_count > 0 {
    pass.set_pipeline(&self.terrain_pipeline[alpha_mode]);
    self.draw_solid_sections(&mut pass, &self.indirect, 
                            vanilla_base, 0, vanilla_draws);
}
```

### 4.3 Shadow Pass Handling

**Lines 9023-9098:** Shadow pass already has own section list

**Key Decisions:**
1. **Option A:** Shadow pass uses same distance limit as main terrain
   - Consistent behavior
   - Simpler implementation
   
2. **Option B:** Shadow pass uses shader pack's own `shadowDistance` parameter
   - Maintains compatibility with pack expectations
   - More complex (two distance limits)

**Recommendation:** Option A for initial implementation

### 4.4 Translucent/Water/Weather Passes

**Key Passes to Handle:**

| Pass | Location | Shader Specific? | Action |
|------|----------|------------------|--------|
| Solid Opaque | 10291-10310 | Varies | Split per distance |
| Solid Cutout | 10320-10340 | Varies | Split per distance |
| Translucent | 11200-11300 | Varies | Split per distance |
| Water | 10833-10900 | Yes if pack_draws_water | Split if pack has water |
| Weather | 11800-11900 | Yes if pack_draws_weather | Split if pack has weather |
| Hand | 12400-12500 | Yes if pack_draws_hand | No split needed (always near) |

---

## Section 5: Detailed Implementation Plan

### Phase 1: Distance Calculation System

**File:** `crates/horizon-client-render/src/gfx.rs`

**Add Helper Function:**
```rust
/// Calculates distance from camera to section center in blocks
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
```

**Add Distance Filter:**
```rust
/// Splits visible sections based on shader render distance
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
    let mut shader_visible = Vec::new();
    let mut vanilla_visible = Vec::new();
    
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

**Integration Point:** After line 8495

```rust
// Line 8495: visible list populated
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
    (visible, vec![])
};
```

### Phase 2: Modify Draw List Construction

**Lines 8700-9100:** Current single-list construction

**Changes Needed:**
1. Process `shader_visible` into existing draw lists (for shader path)
2. Create separate draw lists for `vanilla_visible`
3. Track boundaries: `shader_solid_draws`, `vanilla_solid_draws`, etc.

**New State Variables:**
```rust
// Add to Renderer struct
vanilla_draws: Vec<[u32; 5]>,
vanilla_draw_pages: Vec<(u32, Option<u32>)>,
vanilla_solid_runs: PageRuns,
vanilla_translucent_draws: Vec<(u64, u32, [u32; 5], (u32, Option<u32>))>,
```

### Phase 3: Dual Rendering Pass

**Lines 10200-10600:** Modify terrain rendering

**Current Structure:**
```rust
if pack_draws_terrain {
    // Shader path
} else {
    // Vanilla path
}
```

**New Structure:**
```rust
// Shader sections (near)
if pack_draws_terrain && shader_section_count > 0 {
    // Existing shader pipeline
    flat.draw(pass, &shader_calls, shader_vertices);
}

// Vanilla sections (far)
if vanilla_section_count > 0 {
    // Standard terrain pipeline
    pass.set_pipeline(&self.terrain_pipeline[alpha_mode]);
    self.draw_solid_sections(&mut pass, &self.indirect,
                            vanilla_base, 0, vanilla_solid_draws);
    // ... cutout, translucent, etc.
}
```

### Phase 4: Shadow Pass Distance

**Lines 9023-9098:** Shadow pass section list

**Modify Shadow Visible Generation:**
```rust
if let Some(v) = &shadow_view {
    let shadow_distance_blocks = self.settings.horizon.shader_render_distance as f32 * 16.0;
    
    let light = ShadowCull {
        light: shadow_box(v),
        casters: v.view_casters.then(|| shadow_casters(cull_proj, v.light)),
        reach: Some(shadow_distance_blocks),  // ← Use shader distance, not v.distance
    };
    
    // Rest of shadow visibility unchanged
}
```

---

## Section 6: Testing Strategy

### 6.1 Unit Tests

**File:** `crates/horizon-client-render/src/gfx.rs` (test module)

**Test 1: Distance Calculation**
```rust
#[test]
fn section_distance_calculation_is_accurate() {
    let camera = glam::Vec3::new(0.0, 64.0, 0.0);
    let min_y = -64;
    
    // Section at origin: should be ~8.9 blocks (diagonal to center)
    let dist = section_distance_to_camera((0, 8, 0), camera, min_y);
    assert!((dist - 11.3).abs() < 1.0);
    
    // Section 16 chunks away: should be ~256 blocks
    let dist = section_distance_to_camera((16, 8, 0), camera, min_y);
    assert!((dist - 256.0).abs() < 10.0);
}
```

**Test 2: Section Splitting**
```rust
#[test]
fn shader_distance_splits_sections_correctly() {
    // Create mock visible sections at various distances
    let visible = create_mock_visible_sections();
    let camera = glam::Vec3::ZERO;
    
    let (shader, vanilla) = split_by_shader_distance(visible, camera, -64, 8);
    
    // Sections within 8 chunks (128 blocks)
    assert_eq!(shader.len(), expected_near_count);
    // Sections beyond 8 chunks
    assert_eq!(vanilla.len(), expected_far_count);
}
```

**Test 3: Distance = 0 (Auto)**
```rust
#[test]
fn shader_distance_zero_uses_all_sections_in_shader_path() {
    let visible = create_mock_visible_sections();
    let (shader, vanilla) = split_by_shader_distance(visible.clone(), camera, -64, 0);
    
    assert_eq!(shader.len(), visible.len());
    assert_eq!(vanilla.len(), 0);
}
```

### 6.2 Integration Tests (Require iPad)

**Test Scenario 1: Visual Boundary**
1. Set world render distance = 16
2. Set shader render distance = 8
3. Enable shader pack with obvious lighting
4. Expected: Inner 8 chunks have shader lighting, outer 8 chunks have vanilla lighting
5. Both regions fully visible

**Test Scenario 2: Movement Transition**
1. Stand at chunk boundary
2. Walk forward slowly
3. Expected: Chunks transition smoothly from vanilla to shader rendering as they enter boundary
4. No popping or flickering

**Test Scenario 3: Performance**
1. Measure FPS with shader distance = render distance (baseline)
2. Measure FPS with shader distance = render distance / 2
3. Expected: Noticeable FPS improvement

**Test Scenario 4: Shadow Pass**
1. Enable shader pack with shadows
2. Set shader distance = 8
3. Expected: Shadows only cast from inner 8 chunks
4. Distant terrain visible but doesn't cast shadows

**Test Scenario 5: Persistence**
1. Set shader distance = 24
2. Restart app
3. Expected: Setting remains 24

---

## Section 7: Implementation Checklist

### Code Changes Required

**Primary File:** `crates/horizon-client-render/src/gfx.rs`

- [ ] Add `section_distance_to_camera()` helper function
- [ ] Add `split_by_shader_distance()` function
- [ ] Add `vanilla_draws` and related state to `Renderer` struct (line ~1100)
- [ ] Modify visibility section (line 8495) to call split function
- [ ] Duplicate draw list construction for vanilla sections (lines 8700-9100)
- [ ] Modify terrain rendering to handle both paths (lines 10200-10600)
- [ ] Update shadow pass to use shader distance (lines 9023-9098)
- [ ] Handle translucent pass splitting (lines 11200-11300)
- [ ] Handle water pass if `pack_draws_water` (lines 10833-10900)
- [ ] Add unit tests for distance calculations and splitting

**Configuration File:** `crates/horizon-client/src/game.rs`

- [ ] ~~Modify Frame.render_distance override~~ (Already done, but insufficient)
- [ ] Pass `shader_render_distance` to renderer if needed

**UI File:** `crates/horizon-client-render/src/graphics_ui.rs`

- [x] Slider control (Already implemented)
- [x] UI integration (Already implemented)

### Verification Steps

- [ ] Code compiles on macOS (requires Rust toolchain)
- [ ] Unit tests pass
- [ ] No crashes during split operation
- [ ] Shader sections render correctly
- [ ] Vanilla sections render correctly
- [ ] Both visible simultaneously
- [ ] No visual artifacts at boundary
- [ ] Performance improvement measurable
- [ ] Setting persists across restarts
- [ ] Works with multiple shader packs

---

## Section 8: Risk Analysis

### High Risk Areas

**1. Draw List Management**
- **Risk:** Incorrect indexing/offsets between shader and vanilla draw lists
- **Impact:** Crashes, corruption, invisible chunks
- **Mitigation:** Extensive bounds checking, separate base indices

**2. Indirect Buffer Sizes**
- **Risk:** Vanilla draws overflow allocated buffers
- **Impact:** GPU errors, crashes
- **Mitigation:** Calculate buffer sizes for both lists, add safety margins

**3. Translucent Sorting**
- **Risk:** Sorting breaks when split across two lists
- **Impact:** Transparency rendering artifacts
- **Mitigation:** Sort each list independently by distance, draw shader list first

**4. Page Grouping**
- **Risk:** Inefficient batching reduces performance
- **Impact:** More draw calls than necessary, slower rendering
- **Mitigation:** Keep page grouping per list, benchmark

### Medium Risk Areas

**5. Shadow Pass Consistency**
- **Risk:** Shadows don't match terrain visibility
- **Impact:** Visual mismatch, shadows from invisible terrain
- **Mitigation:** Use same distance for shadow and main passes

**6. LOD Interaction**
- **Risk:** LOD tiles interact incorrectly with split sections
- **Impact:** Popping, gaps in terrain
- **Mitigation:** LOD system already separate, should be unaffected

### Low Risk Areas

**7. UI/Configuration**
- **Risk:** Already implemented and working
- **Impact:** Minimal
- **Mitigation:** None needed

**8. Expression Changes**
- **Risk:** Already tested, known to work
- **Impact:** None (unchanged)
- **Mitigation:** Keep existing implementation

---

## Section 9: Performance Considerations

### Expected Improvements

**Shader Pack Overhead:** ~60-80% of frame time (expensive packs)

**With shader_distance = 50% of render_distance:**
- Sections receiving shader: 25% of total (area scales quadratically)
- Expected FPS improvement: 30-50% (depends on pack complexity)

**Example:**
- Render distance: 16 chunks (256x256 blocks, ~256 sections loaded)
- Shader distance: 8 chunks
  - Shader sections: ~64 (inner 128x128)
  - Vanilla sections: ~192 (outer ring)
- Shader work reduced: 75%

### CPU Overhead

**New Per-Frame Costs:**
1. Distance calculation: `visible.len() * ~20 ns` = ~5 µs for 256 sections
2. Vec allocation for split: ~1 µs
3. Second draw list construction: ~50 µs (similar to first)
4. Second render pass setup: ~10 µs

**Total:** ~66 µs CPU overhead

**Benefit:** 10-30 ms GPU savings (expensive shader packs)

**Net:** Massive improvement

---

## Section 10: Alternative Approaches (Rejected)

### Approach A: Modify Shader Expressions Only ❌

**What:** Change `g.renderDistance` uniform (current implementation)

**Why Rejected:** Doesn't affect which sections receive shader processing. Expensive shader work still runs on all chunks.

### Approach B: Fog-Based Masking ❌

**What:** Use fog to hide distant shader rendering

**Why Rejected:** Shader still processes hidden chunks. No performance gain.

### Approach C: Dynamic LOD for Shaders ❌

**What:** Reduce shader quality with distance (simpler lighting, no shadows)

**Why Rejected:** Complex to implement, still processes all chunks, shader packs not designed for quality levels.

### Approach D: Modify Section Walk Radius ❌

**What:** Reduce `radius` parameter in `sections.walk()`

**Why Rejected:** Would HIDE distant chunks, violating requirement that world render distance stays unchanged.

### Approach E: Per-Pass Distance Limits ✅ (Chosen)

**What:** Split visible sections into two lists by distance, render near with shader pipeline, far with vanilla

**Why Chosen:**
- Minimal architectural change
- Reuses existing shadow pass distance limiting code
- Both rendering paths already exist
- Preserves all chunk visibility
- Provides real performance benefit

---

## Section 11: Exact Code Locations Reference

### Critical Functions

| Function | File | Lines | Purpose |
|----------|------|-------|---------|
| `render()` | gfx.rs | 7708-7752 | Main entry point |
| `sections.walk()` | gfx.rs | 8483-8494 | Visibility determination |
| Shadow visibility | gfx.rs | 8514-8550 | Shadow distance limiting (reference) |
| Draw list construction | gfx.rs | 8700-9100 | Add sections to draw buffers |
| `pack_draws_terrain` | gfx.rs | 9818 | Shader vs vanilla decision |
| Terrain rendering | gfx.rs | 10200-10600 | Actual drawing calls |
| `ShadowCull::reach` | gfx/external.rs | 76-80 | Distance parameter definition |
| `within_reach()` | gfx/external.rs | 85-94 | Distance check implementation |

### State Variables

| Variable | Type | Location | Purpose |
|----------|------|----------|---------|
| `visible` | `Vec<resident::Visible>` | gfx.rs:8477 | Sections in frustum + render distance |
| `shadow_visible` | `Vec<resident::Visible>` | gfx.rs:8514 | Shadow pass sections (distance limited) |
| `draws` | `Vec<[u32; 5]>` | gfx.rs:~1500 | Indirect draw calls for sections |
| `draw_pages` | `Vec<(u32, Option<u32>)>` | gfx.rs:~1501 | Page keys for draws |
| `pack_draws_terrain` | `bool` | gfx.rs:9818 | Whether shader pack renders terrain |

### Configuration Flow

1. **User changes slider:** `graphics_ui.rs` line 1007
2. **Value stored:** `Graphics.shader_render_distance` (u32, 0-128)
3. **Serialized:** `graphics.rs` line 1215
4. **Loaded:** `graphics.rs` line 1134
5. **Currently passed to expressions:** `game.rs` line 9185 (insufficient)
6. **Needs to reach:** `gfx.rs` line 8495 (for section splitting)

---

## Section 12: Conclusion

### What Was Done (Previous Implementation)

✅ Configuration storage and persistence  
✅ UI slider control  
✅ Parsing and serialization  
✅ Tests for config system  
❌ Shader expression modification (insufficient)  
❌ Rendering pipeline integration (not done)

### What Must Be Done (This Investigation's Findings)

🔧 **High Priority:**
1. Add section distance calculation helper
2. Implement section list splitting by distance
3. Duplicate draw list construction for vanilla sections
4. Modify terrain rendering to handle both shader and vanilla passes
5. Update shadow pass to use shader distance limit

🔧 **Medium Priority:**
6. Handle translucent/water/weather pass splitting
7. Add unit tests for distance calculations
8. Performance profiling and optimization

🧪 **Testing Required:**
9. iPad testing with real shader packs
10. Visual verification of boundary
11. Performance measurements
12. Edge case testing (movement, chunk loading, etc.)

### Recommended Next Steps

**For Implementation:**
1. ✋ **STOP:** Do not proceed with current approach
2. 🔍 **Review:** This architectural investigation
3. 🏗️ **Environment:** Set up macOS + Rust + Xcode development environment
4. 💻 **Implement:** Phase 1-4 from Section 5
5. 🧪 **Test:** Unit tests (macOS) → Build (Xcode) → Device tests (iPad)
6. ✅ **Verify:** Performance gains, visual correctness
7. 🚀 **Deploy:** Only after successful iPad validation

**For Current Branch:**
- **Do NOT merge** `feature/v3.0.0-enhancements`
- **Do NOT tag** or release
- **Do archive** as reference implementation for config/UI only
- **Start fresh** when ready to implement rendering changes

---

## Appendix A: Code References

### Shadow Distance Implementation (Full Reference)

**File:** `crates/horizon-client-render/src/gfx/external.rs`

```rust
Lines 70-124: ShadowCull struct and implementation

pub struct ShadowCull {
    pub light: Frustum,
    pub casters: Option<[Frustum; 2]>,
    pub reach: Option<f32>,  // ← THE KEY PARAMETER
}

impl ShadowCull {
    fn within_reach(&self, min: Vec3, max: Vec3, whole: bool) -> bool {
        let (min, max) = (min - SHADOW_CASTER_MARGIN, max + SHADOW_CASTER_MARGIN);
        self.reach.is_none_or(|d| {
            if whole {
                // Section entirely within cube
                min.cmpge(Vec3::splat(-d)).all() && max.cmple(Vec3::splat(d)).all()
            } else {
                // Section intersects cube
                max.cmpge(Vec3::splat(-d)).all() && min.cmple(Vec3::splat(d)).all()
            }
        })
    }
}

impl Cull for ShadowCull {
    fn intersects(&self, min: Vec3, max: Vec3) -> bool {
        let (grown_min, grown_max) = (min - SHADOW_CASTER_MARGIN, max + SHADOW_CASTER_MARGIN);
        self.within_reach(min, max, false)  // ← Distance check here
            && self.light.intersects(min, max)
            && self.casters.is_none_or(|c| {
                c.iter().all(|f| f.intersects(grown_min, grown_max))
            })
    }
}
```

**Usage:** `gfx.rs` lines 8516-8522

```rust
let light = ShadowCull {
    light: shadow_box(v),
    casters: v.view_casters.then(|| shadow_casters(cull_proj, v.light)),
    reach: v.distance,  // ← shadowDistance × shadowDistanceRenderMul
};

self.sections.visible(camera, radius, &light, ...);
```

---

**Report Completed:** 2026-12-04 19:47 AST  
**Recommendation:** Implement Phase 1-4 with proper build/test environment before proceeding
