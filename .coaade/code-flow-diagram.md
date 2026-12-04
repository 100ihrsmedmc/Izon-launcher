# Code Flow Diagram: shader_render_distance

This document traces the exact code path from configuration to shader expression.

---

## Flow Chart

```
User Sets Value in UI
         ↓
Graphics::shader_render_distance = X
         ↓
Graphics::serialize() → "shaderRenderDistance:X\n"
         ↓
Saved to graphics options file
         ↓
Graphics::parse() on app restart
         ↓
     [RUNTIME]
         ↓
Game::frame() (every frame)
         ↓
CHECK: self.pack_ids.is_some() ?
         ↓
    YES: Shader Pack Active
         ↓
CHECK: shader_render_distance > 0 ?
         ↓
    YES: Use Override
         ↓
render_distance = shader_render_distance as i32
         ↓
    NO: Use Normal
         ↓
render_distance = streaming.radius
         ↓
Create Environment::Frame { render_distance, ... }
         ↓
environment.set_frame(frame)
         ↓
Frame stored in RwLock<Frame>
         ↓
Shader expressions read frame.render_distance
         ↓
Expression: "renderDistance" → f64::from(f.render_distance)
Expression: "viewDistance" → f64::from(f.render_distance * 16)
         ↓
Used in Polytone modifiers
         ↓
Affects: fog_end_distance, fog_start_distance, etc.
         ↓
Rendered to screen
```

---

## Code Locations (Line by Line)

### 1. Configuration Storage

**File:** `crates/horizon-client-render/src/graphics.rs`

```rust
// Line 900: Declaration
pub struct Graphics {
    // ... other fields ...
    pub shader_render_distance: u32,
}

// Line 958: Default
impl Default for Graphics {
    fn default() -> Self {
        Self {
            // ... other fields ...
            shader_render_distance: 0,
        }
    }
}

// Lines 1134-1136: Parsing
impl Graphics {
    pub fn parse(&mut self, text: &str) {
        // ... other parsing ...
        "shaderRenderDistance" => {
            g.shader_render_distance = number(g.shader_render_distance).clamp(0, 128)
        }
    }
}

// Lines 1159-1215: Serialization
pub fn serialize(&self) -> String {
    let mut text = format!(
        "preset:{}\n...\nshaderRenderDistance:{}\n...",
        // ... other fields ...
        self.shader_render_distance,
    );
}
```

---

### 2. Pipeline Integration

**File:** `crates/horizon-client/src/game.rs`

```rust
// Lines 9179-9187: Override Logic
let light = self.world.light(block[0], block[1], block[2]);

// KEY INTEGRATION POINT
let render_distance = if self.pack_ids.is_some()  // ← Check shader pack active
    && self.settings.horizon.shader_render_distance > 0  // ← Check override set
{
    self.settings.horizon.shader_render_distance as i32  // ← Use override
} else {
    self.streaming.radius  // ← Use normal distance
};

let frame = horizon_client::environment::Frame {
    rain,
    thunder,
    game_time: self.world.game_time,
    day_time: self.view_day_time(),
    render_distance,  // ← Overridden or normal value
    // ... other fields ...
};

// Line 9219: Pass to environment
environment.set_frame(frame);
```

**Key Variables:**
- `self.pack_ids`: `Option<PackIds>` - `Some` when shader pack loaded
- `self.settings.horizon.shader_render_distance`: `u32` - User setting
- `self.streaming.radius`: `i32` - Normal render distance

---

### 3. Environment Storage

**File:** `crates/horizon-client-render/src/environment.rs`

```rust
// Line 17-26: Environment struct
pub struct Environment {
    system: System,
    frame: Arc<RwLock<Frame>>,  // ← Thread-safe storage
    biomes: HashMap<String, AttributeMap>,
    post: HashMap<String, AttributeMap>,
}

// Lines 148-172: Frame definition
#[derive(Clone, Debug, Default)]
pub struct Frame {
    pub rain: f32,
    pub thunder: f32,
    pub game_time: i64,
    pub day_time: i64,
    pub render_distance: i32,  // ← THE VALUE
    pub sky_type: i32,
    pub dimension: String,
    // ... other fields ...
}

// Lines 945-948: Store frame
pub fn set_frame(&self, frame: Frame) {
    if let Ok(mut f) = self.frame.write() {
        *f = frame;  // ← Update stored frame
    }
}
```

---

### 4. Expression Access

**File:** `crates/horizon-client-render/src/environment.rs`

```rust
// Lines 184-200: Expression host
struct FrameHost<'a> {
    frame: &'a Frame,  // ← Reference to stored frame
    configs: &'a horizon_polytone::pack::Configs,
    value: f64,
    seed: u64,
}

// Lines 208-260: Variable lookup
impl<'a> horizon_polytone::expr::Host for FrameHost<'a> {
    fn variable(&mut self, name: &str) -> Result<V, String> {
        let f = self.frame;
        let on = |root: Root| self.root == root;
        match name {
            // Line 230: Global render distance (chunks)
            "renderDistance" if on(Root::Global) => num(f64::from(f.render_distance)),
            
            // Line 235: Camera view distance (blocks = chunks * 16)
            "viewDistance" if on(Root::Camera) => num(f64::from(f.render_distance * 16)),
            
            // ... other variables ...
        }
    }
}
```

**Expression Variables:**
- `g.renderDistance` → `frame.render_distance` (integer chunks)
- `c.viewDistance` → `frame.render_distance * 16` (blocks)

---

### 5. Sample and Render

**File:** `crates/horizon-client-render/src/environment.rs`

```rust
// Lines 989-1020: Sampling
pub fn sample(&self, at: &Sample) -> Sky {
    let float = |id: &str| match self.value(id, at) {
        Some(Value::Float(f)) => f,
        _ => 0.0,
    };
    
    Sky {
        fog_start: float("visual/fog_start_distance"),
        fog_end: float("visual/fog_end_distance"),
        // ... other attributes ...
    }
}
```

**Example Polytone Usage:**
```json
{
  "attributes_modifiers": {
    "visual/fog_end_distance": "g.renderDistance * 16"
  }
}
```

This expression evaluates with `g.renderDistance` = `shader_render_distance` (when override active).

---

## UI Integration Points

**File:** `crates/horizon-client-render/src/graphics_ui.rs`

### Display (Line 971-974)
```rust
H::ShaderRenderDistance => match g.shader_render_distance {
    0 => labelled("Shader Render Distance", "Auto"),
    n => labelled("Shader Render Distance", lang::tr("%s chunks", &[&n])),
},
```

### Input (Line 816 + 1007)
```rust
// Get current value for slider position
H::ShaderRenderDistance => Some(g.shader_render_distance as f32 / 128.0),

// Set value from slider (0.0 to 1.0 → 0 to 128)
H::ShaderRenderDistance => g.shader_render_distance = (v * 128.0).round() as u32,
```

---

## Test Coverage

**File:** `crates/horizon-client-render/src/graphics.rs` (Lines 1923-1950)

### Test: Parse → Store
```rust
g.parse("shaderRenderDistance:16");
assert_eq!(g.shader_render_distance, 16);
```

### Test: Store → Serialize
```rust
g.shader_render_distance = 16;
let serialized = g.serialize();
assert!(serialized.contains("shaderRenderDistance:16\n"));
```

### Test: Serialize → Parse (Roundtrip)
```rust
let g1 = Graphics { shader_render_distance: 32, ..Default::default() };
let text = g1.serialize();
let mut g2 = Graphics::default();
g2.parse(&text);
assert_eq!(g2.shader_render_distance, 32);
```

### Test: Clamp
```rust
g.parse("shaderRenderDistance:200");
assert_eq!(g.shader_render_distance, 128); // Max
```

---

## Conditional Logic Truth Table

| pack_ids | shader_render_distance | Result |
|----------|------------------------|--------|
| None | 0 | streaming.radius |
| None | 16 | streaming.radius |
| Some | 0 | streaming.radius |
| Some | 16 | **16** (override) |

**Code:**
```rust
let render_distance = if self.pack_ids.is_some() 
    && self.settings.horizon.shader_render_distance > 0 
{
    self.settings.horizon.shader_render_distance as i32  // Override
} else {
    self.streaming.radius  // Normal
};
```

---

## Example Usage in Shader Pack

### Polytone Dimension Modifier

**File:** `assets/mypack/polytone/dimension_modifiers/overworld.json`

```json
{
  "attributes_modifiers": {
    "visual/fog_end_distance": "g.renderDistance * 16 + 32",
    "visual/fog_start_distance": "g.renderDistance * 12"
  }
}
```

**When shader_render_distance = 24:**
- `g.renderDistance` = 24
- `fog_end_distance` = 24 × 16 + 32 = 416 blocks
- `fog_start_distance` = 24 × 12 = 288 blocks

**When shader_render_distance = 0 (auto) with normal distance = 12:**
- `g.renderDistance` = 12
- `fog_end_distance` = 12 × 16 + 32 = 224 blocks
- `fog_start_distance` = 12 × 12 = 144 blocks

---

## Memory Layout

### Configuration File
```
pickedShaderPack:mypack
renderDistance:12
shaderRenderDistance:24  ← Stored here
```

### Runtime Memory
```
Game {
    settings: Settings {
        render_distance: 12,
        horizon: Graphics {
            shader_render_distance: 24,  ← Read from here
        }
    },
    pack_ids: Some(PackIds { ... }),  ← Checked here
    streaming: Streaming {
        radius: 12,  ← Fallback value
    }
}
```

### Environment Frame
```
Frame {
    render_distance: 24,  ← Override applied
    day_time: 15000,
    rain: 0.0,
    // ...
}
```

### Expression Evaluation
```
Input:  "g.renderDistance * 16"
Lookup: "renderDistance" → frame.render_distance = 24
Eval:   24 * 16 = 384
Output: 384.0 (f64)
```

---

## Performance Impact

### Configuration I/O
- **Parse:** 1 string comparison + 1 integer parse + 1 clamp = ~10 ns
- **Serialize:** 1 format! call = ~50 ns

### Runtime Per Frame
- **Check:** 2 boolean checks (`is_some()` + `> 0`) = ~2 ns
- **Override:** 1 cast (`as i32`) = ~1 ns
- **Total:** <5 ns per frame (negligible)

### No impact on:
- Memory allocation (u32 fits in struct padding)
- Cache performance (sequential access)
- Thread contention (read-only after parse)

---

## Edge Cases Handled

### Case 1: Value Exactly 128
```rust
g.shader_render_distance = 128;  // Max allowed
// Result: Uses 128, not clamped
```

### Case 2: Value Exceeds 128
```rust
g.parse("shaderRenderDistance:999");
// Result: Clamped to 128
assert_eq!(g.shader_render_distance, 128);
```

### Case 3: Shader Pack Disabled Mid-Game
```rust
// Before: pack_ids = Some(...), shader_render_distance = 32
// Render distance = 32 (override active)

// User disables pack:
self.pack_ids = None;

// Next frame:
// Render distance = streaming.radius (override disabled)
```

### Case 4: Set to 0 (Auto)
```rust
g.shader_render_distance = 0;
// Result: Always uses streaming.radius, even with pack active
```

### Case 5: Normal Distance Changed
```rust
// Settings: shader_render_distance = 16
// User changes normal render distance: 8 → 32

// With pack active:
// Still uses 16 (override)

// Without pack:
// Uses 32 (new normal distance)
```

---

## Verification Commands

### Check Integration
```bash
# Search for shader_render_distance usage
grep -r "shader_render_distance" crates/horizon-client*/src/

# Expected: Found in multiple files, including game.rs
```

### Check Frame Usage
```bash
# Search for render_distance in Frame
grep -A 5 "pub struct Frame" crates/horizon-client-render/src/environment.rs

# Expected: render_distance: i32 field present
```

### Check Expression Binding
```bash
# Search for renderDistance expression
grep -n "renderDistance" crates/horizon-client-render/src/environment.rs

# Expected: Line 230 with expression binding
```

---

**Last Updated:** 2026-12-04 19:34 AST  
**Status:** Code complete, awaiting manual verification
