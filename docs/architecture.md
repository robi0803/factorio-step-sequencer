# Step Sequencer — Architecture & Technical Invariants

This document defines the runtime architecture, data schemas, performance invariants, and asset pipeline specifications for `step-sequencer` (Factorio 2.1, base game + optional Space Age).

## 1. Prototype & I/O Architecture

- **Entity Shell:** Cloned from `data.raw["arithmetic-combinator"]["arithmetic-combinator"]`, named `"step-sequencer"`.
  - Retains isolated 4-terminal I/O (`combinator_input_red`, `combinator_input_green`, `combinator_output_red`, `combinator_output_green`), 1×2 footprint, 4-way rotation, and `1 kW` electric energy usage.
  - `data-updates.lua` (ordered after optional `? space-age`) copies `heating_energy` from `arithmetic-combinator` so `step-sequencer` freezes identically on Aquilo when Space Age is enabled.
- **Direct Shell Output (v1):**
  - No hidden child entities.
  - On step/output change, update `LuaArithmeticCombinatorControlBehavior.parameters` to evaluate `0 + current_step -> output_signal` (or clear `output_signal` when `current_step == 0`).
  - Guard all writes with `entry.last_emitted_step` (plus explicit flush when `output_signal` is edited) so steady-state ticks never allocate parameter tables or call control-behavior setters.
- **Future Upgrade Path (v2+):** If wire-selective output or per-step multi-signal outputs are added later, leave the shell as a no-op and pair it with a hidden indestructible `constant-combinator` linked via `defines.wire_origin.script`.

## 2. Data Schemas

### 2.1 Blueprintable Config (`config` / `tags.step_sequencer`)

Optional fields (`label`, `trigger`, `reset_condition`) are omitted when `nil` to keep blueprint strings compact.

```lua
---@class SequencerConfig
---@field schema_version integer            -- Currently 1
---@field output_signal SignalID|nil        -- Default: { type = "virtual", name = "signal-S" }
---@field end_behavior "loop"|"halt"        -- Default: "loop"
---@field scan_interval integer             -- Allowed: 1, 5, 15, 30, 60 (default 1)
---@field reset_condition CircuitCondition|nil
---@field steps StepDef[]                   -- 0..32 entries

---@class StepDef
---@field label string|nil                  -- Max 32 chars
---@field trigger StepTrigger|nil           -- nil = indefinite hold

---@class StepTrigger
---@field mode "circuit"|"time"
---@field condition CircuitCondition|nil    -- Present when mode == "circuit"
---@field duration_ticks integer|nil        -- 1..2147483647 (int32 max); present when mode == "time"

---@class CircuitCondition
---@field left_signal SignalID              -- Quality-aware Factorio 2.0 SignalID
---@field left_wire "both"|"red"|"green"
---@field comparator "="|"!="|">"|">="|"<"|"<="
---@field right_type "constant"|"signal"
---@field right_constant integer|nil        -- Signed 32-bit int when right_type == "constant"
---@field right_signal SignalID|nil         -- Present when right_type == "signal"
---@field right_wire "both"|"red"|"green"|nil
```

### 2.2 Persistent Runtime State (`storage`)

```lua
storage = {
  sequencers = {
    [unit_number] = {
      entity = LuaEntity,                                -- Cached reference
      control = LuaArithmeticCombinatorControlBehavior,  -- Cached reference
      config = SequencerConfig,
      current_step = 0,                                  -- 0..#steps (persisted, non-blueprint)
      elapsed_ticks = 0,                                 -- >= 0 (persisted, non-blueprint)
      last_emitted_step = nil,                           -- Dirty-flag cache
      led_render_id = nil,                               -- LuaRenderObject / render ID for 8-LED overlay
    }
  },
  buckets = {
    -- Per-interval deterministic buckets keyed by scan_interval -> slot (0..scan_interval-1) -> unit_number[]
  },
  open_guis = {
    [player_index] = {
      unit_number = integer,
      frame = LuaGuiElement,
      -- Cached widget refs for in-place caption/LED updates without rebuilds
    }
  }
}
```

## 3. Tick Evaluation Priority Chain

On each active scan tick for a sequencer, execute strictly in order:

1. **Validity & Power/Freeze Guard:**
   - If `not entity.valid`, remove entry and return.
   - Evaluate shared `runtime.is_entity_powered(entity)`: returns `false` on `no_power`, Aquilo `frozen`, or disconnected `low_power` (`status == low_power and not entity.is_connected_to_electric_network()`), freezing `elapsed_ticks` and turning LED/screen overlays dark. Connected brownouts return `true`.
   - If `#steps == 0`, enforce `current_step = 0`, clear output if dirty, and return.
2. **Priority 1 — Global Reset (`reset_condition`):**
   - Evaluated regardless of `current_step` (including when `0` / halted).
   - If true: set `current_step = 1`, `elapsed_ticks = 0`, sync output/LED if changed, and **return immediately** (while held true, stays at Step `1` with `elapsed_ticks = 0`).
3. **Priority 2 — Halted Check:**
   - If `current_step == 0`, return immediately.
4. **Priority 3 — Active Step Trigger (`steps[current_step].trigger`):**
   - **`"circuit"`:** Read left/right signals via zero-allocation `entity.get_signal(...)`. If condition is true -> advance linearly (`current_step + 1` or `end_behavior`), set `elapsed_ticks = 0`, sync output/LED. Else -> `elapsed_ticks = elapsed_ticks + scan_interval`.
   - **`"time"`:** `elapsed_ticks = elapsed_ticks + scan_interval`. If `elapsed_ticks >= duration_ticks` -> advance linearly, set `elapsed_ticks = 0`, sync output/LED.
   - **`nil` (Hold):** `elapsed_ticks = elapsed_ticks + scan_interval`, no transition.

**Invariant:** At most one transition occurs per scan tick. No cascading across steps within a tick.

## 4. Performance & UPS Invariants

- **Zero-Allocation Signal Reads:** Always use `entity.get_signal(signal, wire_a, wire_b)` with cached `defines.wire_connector_id` upvalues (`combinator_input_red`, `combinator_input_green`). Pass both connectors in one call for `"both"` wire mode. Never call `get_signals()` inside `on_tick`.
- **Interval Bucketing:** Partition active sequencers by `scan_interval` (`1`, `5`, `15`, `30`, `60`) into `k` sub-buckets indexed by `slot = unit_number % scan_interval`. On tick `t`, iterate only slot `(-t) % k` (equivalently `(t + unit_number) % scan_interval == 0`) so per-tick work scales with `sum(count_k / k)`.
- **Early Exits:** Unpowered, empty (`N == 0`), and halted (`current_step == 0` with no `reset_condition`) sequencers exit before signal reads. Timed steps skip circuit reads unless `reset_condition` is set.
- **Zero-Cost Closed GUI:** Check `next(storage.open_guis)` first; throttle open-GUI telemetry updates to every 5–10 ticks and mutate only LED sprites, row highlight styles, and elapsed-time captions.
- **LED Rendering:** Update `rendering.draw_sprite` only on step transitions, power-state transitions, or destruction—zero per-tick rendering cost in steady state.

## 5. Lifecycle, Blueprints, Copy-Paste & Migrations

- **Registration & Cleanup:**
  - Build/Revive events: `on_built_entity`, `on_robot_built_entity`, `on_space_platform_built_entity`, `script_raised_built`, `script_raised_revive`. Fast-replace quality upgrades recover `config`, `current_step`, and `elapsed_ticks` via `storage.pos_index` when the replaced entity at the same `(surface, force, position)` is invalidated before `on_built`.
  - Destruction & Undo/Redo events: `script.register_on_object_destroyed(entity)` (guaranteed catch-all) plus `on_player_mined_entity`, `on_robot_mined_entity`, `on_space_platform_mined_entity`, `on_marked_for_deconstruction`, `on_entity_died` (stashes serialized config for `on_post_entity_died` filtered by `type = "arithmetic-combinator"`), `script_raised_destroy`, and `on_undo_applied` / `on_redo_applied` (tags `player.undo_redo_stack` on removal and restores ghost tags / forces `sync_output` on paste undo). On destroy: remove from `storage.sequencers`, `storage.pos_index`, and interval buckets, destroy LED/screen render objects, and close any open GUI targeting that `unit_number`. Open GUIs are also closed on `on_configuration_changed`, `on_player_left_game`, `on_player_died`, and `on_player_removed`.
  - Rotation & Flip: `on_player_rotated_entity` and `on_player_flipped_entity` resync LED/screen offsets immediately.
- **Blueprints (`on_player_setup_blueprint` & `on_blueprint_settings_pasted`):**
  - `on_player_setup_blueprint` validates `LuaRecord` via `rec.valid and rec.type == "blueprint" and rec.valid_for_write`, skips unbuilt `entity-ghost` entries so their existing `tags.step_sequencer` are preserved verbatim, and serializes live configs (excluding runtime fields).
  - `on_blueprint_settings_pasted` applies `event.tags.step_sequencer` through unified `runtime.apply_config` (or force-restores live output if no tags are present).
- **Bidirectional Settings Copy-Paste (`on_pre_entity_settings_pasted` & `on_entity_settings_pasted`):**
  - When source is `step-sequencer` (live or ghost) and destination is a non-sequencer combinator (e.g., vanilla arithmetic combinator), snapshot the target's `parameters` and `combinator_description` in `on_pre_entity_settings_pasted` and restore them in `on_entity_settings_pasted` so internal `0 + N -> S` shell parameters never leak.
  - When source is `step-sequencer` (live or ghost) and destination is `step-sequencer`, apply via unified `runtime.apply_config`. When source is another `arithmetic-combinator` type, force `sync_output(dst_entry, true)` to immediately restore sequencer output.
  - When destination is a `step-sequencer` ghost, update `destination.tags` directly.
- **Cloning (`on_entity_cloned`):** Deep-copy both `config` and runtime state (`current_step`, `elapsed_ticks`), register the new `unit_number`, and sync output/LED.
- **Schema Migration & Sanitization (`migrate_and_sanitize_config(cfg, is_valid_signal)`):**
  - Single defensive function invoked from both `on_configuration_changed` and blueprint/paste deserialization.
  - Upgrades older `schema_version` payloads to `1`, clamps `scan_interval` and `duration_ticks` (`1..2147483647`), UTF-8-safely truncates `label` to 32 chars, caps steps at `32` (deterministically handling sparse arrays), and strips invalid or special virtual `SignalID`s (`signal-each`, `signal-anything`, `signal-everything`, or removed-mod signals) without crashing.

## 6. Module Layout & Pure-Lua Test Boundary

Keep pure logic decoupled from Factorio runtime globals so `busted` can test it directly without launching Factorio:

```text
scripts/
  lib/
    config.lua          -- Default config, deep copy, migrate_and_sanitize_config, step reorder/delete remapping
    evaluator.lua       -- Pure step-machine evaluation (priority chain, trigger eval, transitions)
    buckets.lua         -- Deterministic interval bucket management (add/remove/move/slot iteration)
  runtime.lua           -- Factorio storage wiring, on_tick loop, entity lifecycle, blueprints, copy-paste
  gui.lua               -- Custom GUI creation, instant-apply handlers, throttled live refresh
  led.lua               -- 8-LED 4-color-banked rendering.draw_sprite helper
spec/
  *_spec.lua            -- busted unit test suites targeting scripts/lib/
```

## 7. Blender Asset Pipeline Specifications

- **Script:** `assets/blender/build_sequencer.py` executed via `blender --background --python assets/blender/build_sequencer.py` (pass `-- --preview` for fast inspection renders without modifying `graphics/`).
- **Reference Art:** `assets/reference/concept_step_sequencer.jpg`.
- **Camera & Lighting:** Orthographic camera pitched at 45° (`pixel_aspect_y = 1/sqrt(2)` for square 64×64 HR tiles), upper-left directional sun casting a single right-hand shadow + shadowless cool ambient fill, Blender `Standard` color management, Cycles CPU transparent film.
- **Parametric Alignment:** Vanilla-matched compact 1×2 sloped gunmetal hull, independent downward-sloped input legs with outward-angled ceramic Red/Green prongs, rear output crossbar, flat horizontal `7×5` bulb display bezel, side-protruding C.P. Clare stepping-relay gear, and 4+4 top-shoulder domed LEDs.
- **Exported Assets (under `graphics/`):**
  - `graphics/entity/step-sequencer.png` — 4-direction HR entity sprite sheet (`N/E/S/W`, `160×160 px` per frame, `scale = 0.5`).
  - `graphics/entity/step-sequencer-shadow.png` — 4-direction single-direction shadow-catcher sheet (`N/E/S/W`, `192×192 px` per frame, `scale = 0.5`, `draw_as_shadow = true`).
  - `graphics/icons/step-sequencer.png` — Bold East-facing `64×64` 4-mipmap strip (`120×64 px`, `icon_size = 64`, `icon_mipmaps = 4`) showing the glowing cyan `7×5` step-staircase glyph.
  - `graphics/technology/step-sequencer.png` — Dedicated `256×256 px` technology icon (`icon_size = 256`).
  - `graphics/entity/step-sequencer-led.png` — `12×12 px` white radial LED glow sprite tinted at runtime via `rendering.draw_sprite` across the 4+4 shoulder LEDs (Green `1–8`, Blue `9–16`, Amber `17–24`, White `25–32`).
  - `graphics/entity/step-sequencer-screen.png` — Crisp Pillow-generated `7×5` round-bulb dot-matrix atlas (`33` frames × `30×22 px`: `0` = dim step-staircase glyph when disabled, `01`–`32` = glowing cyan 2-digit readout when active; hidden on `no_power`), updated via `LuaRenderObject` (`.sprite`, `.color`, `.target`) only on step/power/rotation changes.
