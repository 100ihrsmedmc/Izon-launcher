# Review: shader_render_distance Feature

**Branch:** `feature/v3.0.0-enhancements`  
**Commit:** `c06eee13d372b18baade59510d9d207f6f6b6dbf`  
**Date:** 2026-12-04  

## Changes Made

### 1. Graphics Configuration (`crates/horizon-client-render/src/graphics.rs`)

**Added:**
- `shader_render_distance: u32` field to `Graphics` struct (line 900)
- Default value: `0` (line 958)
- Parsing: `shaderRenderDistance` from options file, clamped to 0-128 (line 1134-1136)
- Serialization: outputs `shaderRenderDistance:{}` (line 1160, 1215)

**Purpose:** Allows independent render distance control when shader packs are active. Value of 0 uses normal render_distance.

### 2. App Icon (`ios/Horizon/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`)

Updated iOS app icon to new IZON design (1024x1024 PNG, converted from JPEG source).

## Critical Integration Issues Found

### ❌ Issue 1: No Connection to Rendering Pipeline

**Problem:** The `shader_render_distance` field is **only stored and serialized**. It is **NOT connected** to the actual rendering pipeline.

**Evidence:**
1. The field is never read anywhere except during parsing
2. No code passes this value to shaders or the renderer
3. The `Environment::Frame` struct (which passes data to shaders) uses `render_distance: i32` from settings, not `shader_render_distance`
4. No conditional logic checks if a shader pack is active to switch distances

**Search Results:**
```
$ grep -r "shader_render_distance" crates/
# Only finds: definition, default, parsing, serialization
# Does NOT find: any usage in renderer, environment, or shader code
```

**What needs to happen:**
- When a shader pack is active AND `shader_render_distance > 0`, the renderer should use `shader_render_distance` instead of `render_distance`
- This likely needs to be in `crates/horizon-client/src/game/render_settings.rs` or wherever `Environment::Frame` is created
- The value should be passed to the environment system which forwards it to shaders via expressions

### ❌ Issue 2: No UI Control

**Problem:** There is no slider or UI control to set this value.

**Evidence:**
1. `crates/horizon-client-render/src/graphics_ui.rs` - No entry for `ShaderRenderDistance` in the `H` enum
2. The Shaders page settings don't include this option
3. Users cannot change this value from the in-game UI

**What needs to happen:**
- Add `ShaderRenderDistance` to the `H` enum in `graphics_ui.rs`
- Add a slider widget in the Shaders page (Page::Shaders)
- Should only be visible/enabled when a shader pack is active
- Range: 0-128, with 0 displaying as "Auto" or "Use Normal Distance"

### ❌ Issue 3: No Tests

**Problem:** No tests for the new functionality.

**What needs to happen:**
- Add test for parsing `shaderRenderDistance` from options (parse `shaderRenderDistance:16`, verify it's 16)
- Add test for serialization roundtrip
- Add test for clamping (verify 200 becomes 128, -5 becomes 0)
- Add test that when `shader_render_distance = 0`, normal distance is used
- Add integration test that shader pack + non-zero value uses override

### ✅ Issue 4: Configuration Format - OK

The configuration parsing and serialization appear correct:
- Proper field name `shaderRenderDistance` matches Java convention
- Clamping to 0-128 is appropriate
- Default of 0 (use normal distance) is sensible

### ✅ Issue 5: App Icon - OK

The icon was successfully:
- Downloaded from MediaFire
- Converted from JPEG to PNG
- Resized to 1024x1024
- Placed in correct location for iOS builds

## GitHub Actions Build Status

**Workflow:** `.github/workflows/ios.yml`

**Configuration:**
- Triggered by: `workflow_dispatch` (manual), push to `ios-port` branch, or `ios-v*` tags
- Runner: `macos-26`
- Timeout: 240 minutes
- Tests: LocalAccount, MicrosoftAuth, MinecraftFiles
- Builds: Rust game library → Xcode project → unsigned IPA

**Current Branch:** `feature/v3.0.0-enhancements`

**Issue:** This branch is NOT `ios-port`, so the workflow will NOT trigger automatically on push.

**Can trigger manually:** ✅ YES
- Go to Actions → iOS → Run workflow
- Select branch: `feature/v3.0.0-enhancements`
- Leave release field empty (this is not a release)

However, the build WILL succeed for the iOS app icon change, but the `shader_render_distance` Rust code change won't be tested by the iOS build because:
1. The iOS build compiles the game library but doesn't run graphics tests
2. This feature needs in-game testing with an actual shader pack active

## Recommendations

### Must Fix Before Declaring Complete:

1. **Connect to Rendering Pipeline** (HIGH PRIORITY)
   - Find where `Environment::Frame` is created with `render_distance`
   - Add conditional: if shader pack active && `shader_render_distance > 0`, use `shader_render_distance`
   - Likely in `game/render_settings.rs` or wherever environment frames are built

2. **Add UI Control** (HIGH PRIORITY)
   - Add to `graphics_ui.rs` enum and settings page
   - Slider: 0-128, label "Shader Render Distance", description "Independent render distance for shader packs (0 = auto)"
   - Only show when shader pack is selected

3. **Add Tests** (MEDIUM PRIORITY)
   - Config parse/serialize tests
   - Clamping tests
   - Integration test for distance switching

4. **Documentation** (LOW PRIORITY)
   - Add comment explaining when this overrides normal distance
   - Update any shader pack documentation

### For iOS Build:

The iOS workflow CAN be triggered manually, but:
- It will build successfully (icon change works)
- The shader distance feature won't be validated (requires in-game testing)
- Consider waiting until the feature is fully integrated before building

## Next Steps

1. ⚠️ **DO NOT merge or release yet** - feature is incomplete
2. Fix the rendering pipeline integration first
3. Add UI control
4. Add tests
5. Test manually with actual shader pack in-game
6. Then trigger iOS build for final validation
