# Critical Audit Findings - Shader Render Distance Implementation

**Audit Date:** 2026-12-04 20:45  
**Commit:** ab9df0e  
**Status:** ❌ CRITICAL BUGS FOUND - DO NOT BUILD

---

## 🚨 CRITICAL BUG #1: Instance Buffer Overflow

**Location:** `crates/horizon-client-render/src/gfx.rs` line 9201

**Problem:**
```rust
// Line 8712 - AFTER split, so visible is now shader_visible
let listed = visible.len() + visible_lods.len();

// Line 8713 - Instance buffer sized for:
let instances = listed + shadow_visible.len();
// = shader_visible.len() + visible_lods.len() + shadow_visible.len()

// Line 9201 - Vanilla sections start at:
let vanilla_base = listed + self.shader_visible_cache.len();
// = shader_visible.len() + visible_lods.len() + shader_visible.len()
// = 2 * shader_visible.len() + visible_lods.len()

// Vanilla section instance IDs range from:
// vanilla_base to vanilla_base + vanilla_visible.len() - 1

// Maximum instance ID used:
// 2 * shader_visible.len() + visible_lods.len() + vanilla_visible.len() - 1
// = shader_visible.len() + visible_lods.len() + OLD_visible.len() - 1

// But buffer sized for:
// shader_visible.len() + visible_lods.len() + shadow_visible.len()

// OVERFLOW if: OLD_visible.len() > shadow_visible.len()
// This is VERY LIKELY since shadow visible is usually smaller
```

**Example:**
- World render distance: 16 chunks → 400 sections visible
- Shader render distance: 8 chunks → 200 sections in shader range
- shader_visible = 200, vanilla_visible = 200
- Shadow visible = 150 (shadows are more limited)
- listed = 200 + 50 (LODs) = 250
- Instance buffer sized for: 250 + 150 = 400
- Vanilla base: 250 + 200 = 450
- Max vanilla instance: 450 + 200 - 1 = 649
- **Buffer overflow: 649 > 400** ❌

**Impact:** 
- Out-of-bounds memory access
- GPU crash or corruption
- Undefined behavior

---

## 🚨 CRITICAL BUG #2: Incorrect Instance ID Calculation

**Location:** Line 9201

**Problem:**
The `listed` variable is calculated AFTER the split using the NEW (smaller) visible list, but vanilla sections are ADDITIONAL to the original visible list. The instance IDs don't align with the origins uploaded.

**Root Cause:**
The split should happen AFTER `listed` is calculated, or vanilla_base should be calculated differently.

---

## 🚨 CRITICAL BUG #3: Origins Upload Mismatch

**Location:** Lines 8726-8780

**Problem:**
Origins are uploaded for shader sections at indices 0..shader_visible.len()-1, but vanilla sections expect origins at indices starting from vanilla_base. The origins for vanilla sections are NEVER uploaded!

**Code Flow:**
```rust
// Line 8726-8780: Origins uploaded
for (i, v) in visible.iter().enumerate() {
    // visible is shader_visible here
    // Origins uploaded at indices 0..shader_visible.len()-1
}

// Lines 9201-9239: Vanilla draw list built
for (i, v) in vanilla_visible.iter().enumerate() {
    let instance = (vanilla_base + i) as u32;
    // References origin at index vanilla_base + i
    // But no origin was uploaded there!
}
```

**Impact:**
- Vanilla sections will read garbage origin data
- Sections rendered at wrong positions
- Visual corruption

---

## 🚨 CRITICAL BUG #4: Indirect Buffer Size

**Location:** Line 11452

**Problem:**
```rust
let vanilla_offset = (solid_draws + translucent_draws) as usize * std::mem::size_of::<[u32; 5]>();
```

The indirect buffer was sized for the original visible list's draws. Adding vanilla draws might exceed the buffer size.

**Need to verify:** Indirect buffer sizing logic

---

## ✅ What Works Correctly

1. **Split Logic:** `split_by_shader_distance()` correctly divides sections
2. **Auto Mode:** shader_distance=0 preserves original behavior
3. **Shadow Distance:** Correctly limits shadow reach
4. **Translucent Sorting:** Vanilla translucent correctly sorted back-to-front
5. **No Double Rendering:** Sections not rendered twice
6. **World Render Distance:** Chunk loading unchanged

---

## 🔧 Required Fixes

### Fix #1: Move Split BEFORE `listed` Calculation

```rust
// BEFORE split (around line 8562)
let old_visible_len = visible.len();

// Split happens (lines 8569-8589)
// ...

// AFTER visible_lods population (around line 8712)
let listed = old_visible_len + visible_lods.len();
let instances = listed + shadow_visible.len() + vanilla_visible_cache.len();
```

### Fix #2: Upload Vanilla Origins

After line 8780, add:
```rust
// Upload vanilla section origins
for (i, v) in self.vanilla_visible_cache.iter().enumerate() {
    let instance = vanilla_base + i;
    self.origins.push(v.origin);
}
```

### Fix #3: Verify Indirect Buffer Size

Check that indirect buffer can hold:
- Shader solid draws
- Shader translucent draws  
- Vanilla solid draws
- Vanilla translucent draws

---

## Other Issues Found

### Minor: Code Duplication
Lines 9196-9247 duplicate draw list construction logic. Could be refactored.

### Minor: Unused Variable
Line 9247: `vanilla_solid_draws` is calculated but never used.

### Minor: Performance
Line 8585-8586: Cloning visible lists twice. Could use references instead.

---

## Test Status

**Cannot Run:**
- ❌ No Cargo available (cannot compile)
- ❌ No unit tests runnable
- ❌ No integration tests runnable

**What Would Be Tested:**
- Instance buffer sizing logic
- Origin uploads for vanilla sections
- Indirect buffer sizing
- Visual correctness with actual shader pack

---

## Recommendation

**DO NOT BUILD** until critical bugs are fixed.

**Required Steps:**
1. Fix instance buffer overflow (Fix #1)
2. Fix origins upload (Fix #2)
3. Verify indirect buffer size (Fix #3)
4. Re-audit fixed code
5. THEN build on GitHub Actions

**Estimated Fix Time:** 30-45 minutes

---

## Risk Assessment

**Current State:**
- **Critical bugs:** 3-4 confirmed
- **Build likelihood:** Might compile but will crash
- **Device test outcome:** GPU crash or visual corruption
- **Data loss risk:** None (read-only rendering)

**After Fixes:**
- **Build likelihood:** High
- **Functionality:** Should work as designed
- **Performance:** As estimated (~50% reduction at 8/16 chunks)

---

**Auditor:** AI Assistant  
**Next Action:** Fix critical bugs before any build attempt
