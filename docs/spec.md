# Step Sequencer — Functional Specification (v1)

Target Platform: **Factorio 2.1** (base game + optional Space Age)  
Mod Name: `step-sequencer`

## 1. Overview & Design Philosophy

The **Step Sequencer** mod introduces a single hardware-inspired circuit entity—an electromechanical **drum sequencer / stepping relay** combinator—that manages ordered multi-stage factory processes over standard Red and Green circuit wires.

- **Single Focused Entity:** One 1×2 combinator entity that fits naturally alongside vanilla Arithmetic, Decider, and Selector combinators.
- **Index-Only Output:** Emits only the active 1-based step index (`1..N`) on a configurable output signal (default `signal-S`). Downstream vanilla Decider Combinators map step indices to machine controls or multi-signal outputs.
- **Physical Wiring Aesthetic:** No code editors, assembly VMs, or multi-clause boolean builders inside the sequencer. Complex `AND`/`OR` rules belong in upstream vanilla 2.0 Decider Combinators.

### v1 Non-Goals (Deferred to v2+)
- No companion entities (Sample-and-Hold Latch, Edge/Pulse Conditioner, Preset Selector).
- No per-step custom multi-signal outputs ("cam outputs") or wire-selective (Red-only / Green-only) output.
- No scripting, assembly, or addressable memory.
- No per-step watchdog timeout columns or `Signal Inactivity` triggers.
- No interrupt return stack for Global Reset (Global Reset always snaps to Step `1`).

## 2. Entity, Recipe & Progression

- **Base Prototype:** Cloned from `arithmetic-combinator` (1×2 tile footprint, 4-way rotation, alt-mode directional arrows, native hover tooltips, isolated 4-terminal Red/Green input and output connectors).
- **Physical Properties:** Stack size `50`, health `150`, `1 kW` active electric energy consumption, minable back into the Step Sequencer item.
- **Tech Tree:** Unlocked via a dedicated red+green science technology (`100` Automation + Logistic science) with **Circuit network** + **Advanced circuit** prerequisites.
- **Crafting Recipe:** `2 Advanced circuits + 2 Decider combinators + 5 Copper cables`.

## 3. Functional Behavior

### 3.1 Signals & Lifecycle
- **Output Signal (`output_signal`):** Quality-aware `SignalID`, defaulting to `signal-S`. Emitted equally to both output terminals (`combinator_output_red` and `combinator_output_green`).
- **Active Step Index (`current_step`):** Integer `1..N`. When the step table is empty (`N == 0`) or halted, `current_step = 0` and no output signal is emitted.
- **Step Table (`steps[1..N]`):** Up to `32` ordered steps. Each step has:
  - `label` *(optional, max 32 chars)*: Cosmetic stage name (e.g., `"Load"`, `"Purge"`).
  - `trigger` *(optional; `nil` = Hold)*:
    - **`"circuit"`:** Single comparison `[left_wire] [left_signal] [comparator] [right_constant | right_wire + right_signal]`, supporting `"both"`, `"red"`, and `"green"` wire filters, comparators `=`, `!=`, `>`, `>=`, `<`, `<=`, and quality-aware signals.
    - **`"time"`:** Real-world duration (ticks/seconds/minutes via structured value + unit dropdown), stored as `duration_ticks >= 1` (`60 ticks = 1s`). Advances once `elapsed_ticks >= duration_ticks`.
    - **`nil` (Hold):** Holds indefinitely until Global Reset fires (or manual advance).
- **Linear Progression & End-of-Sequence Behavior (`end_behavior`):** Steps always advance linearly (`i -> i + 1`) unless Global Reset snaps back to Step `1`. When step `N` completes:
  - `"loop"` *(default)*: Wraps from step `N` to Step `1` and resets `elapsed_ticks = 0`.
  - `"halt"` *(UI label: **Disabled**)*: Transitions to `current_step = 0` (output cleared) until Global Reset restarts at Step `1`.
- **Global Reset (`reset_condition`):** Optional single circuit condition. Overrides normal progression (including from halted state `0`), sets `current_step = 1` (or `0` if `N == 0`), resets `elapsed_ticks = 0`, and holds at Step `1` while continuously true.

### 3.2 Timing Guarantees
- **Power & Freeze Guard:** When `no_power`, Aquilo `frozen`, or disconnected from any electric network (residual-energy `low_power`), evaluation is skipped, `elapsed_ticks` freezes, and LEDs/screen go dark. Mild brownouts (still connected to an active electric network) continue operating.
- **At Most One Transition Per Scan Tick:** Never cascades across multiple steps in a single tick. Every step stays observable for at least one scan interval.
- **1-Tick Output Latency:** Output changes written during tick `t` are observed by downstream combinators on tick `t + 1` (matching vanilla combinators).
- **Single-Step Loop:** A 1-step sequence in `"loop"` mode resets `elapsed_ticks = 0` on trigger without changing the output signal.
- **Scan Interval (`scan_interval`):** Configurable polling rate (`1t / 60 Hz` default; presets `1t`, `5t`, `15t`, `30t`, `60t / 1 Hz`). Higher intervals reduce megabase UPS cost with the trade-off that input pulses shorter than `scan_interval` may be missed and timers resolve on scan boundaries.

## 4. GUI Specification

- **Interception:** Opening a `step-sequencer` intercepts `on_gui_opened`, closes the default arithmetic GUI, and opens a native Factorio 2.0 `frame` assigned to `player.opened` (`E`, `Esc`, click-outside close naturally).
- **Instant-Apply:** Every edit applies immediately with no Save/Apply button.
- **Circuit Connection Subheader (top):** Full-bleed `subheader_frame` matching vanilla Arithmetic Combinator (`Input: Connected to: <red_id> (i) <green_id> (i)` on the left, `Output: Connected to: <red_id> (i) <green_id> (i)` on the right, using native `"utility/info"` icons with live network signal tooltips).
- **Status, Telemetry & Scan Strip:** Live status LED (`Working`, `No power`, `Disabled`), active step & elapsed timer, and compact `Scan` interval dropdown (`1t`, `5t`, `15t`, `30t`, `60t`).
- **Steps Section (middle):**
  - Header bar: `Steps` | `Auto-loop` (`Off`/`On` switch), Manual Reset & Manual Advance buttons, and Global Reset inline condition strip.
  - Scrollable 32-step table + `+ Add step` footer button (disabled at 32): Active LED & index (`#1`..`#N`), Label `textfield` (max 32 chars), Advance Trigger (`Hold` | `Circuit` | `Time`), and row controls (`▲`, `▼`, Delete).
  - Circuit strips use vertically stacked, uncolored `R`/`G` wire checkboxes and a unified right-hand slot that opens a Signal / Constant picker (with constant input at the bottom).
- **Output Section (bottom, stacked vertically below Steps):** Output signal `choose-elem-button` (quality-aware, default `signal-S`).
- **Live Telemetry:** Refreshes status LED, active-row indicator, elapsed timer, signal-slot badges, and connected network IDs every 6 ticks (with full circuit tooltip signal contents throttled to every 60 ticks and immediately on open/topology change) without rebuilding editable step widgets.

## 5. Visuals, `7×5` Pixel Display & 4+4 Shoulder LEDs

- **Hardware Aesthetic (Concept Reference: `assets/reference/concept_step_sequencer.jpg`):** Matches vanilla Factorio 2.0/2.1 combinator proportions and silhouette using unpainted weathered dark gunmetal / forged cast iron with rusty edge wear and dual vertical weathered-steel straps:
  - **Flat Top `7×5` Dot-Matrix Display:** Centered horizontally on the flat top crown inside a riveted steel bezel (stays horizontal across all 4 rotations, matching vanilla combinators).
  - **Side-Protruding C.P. Clare Stepping Relay:** Mounted prominently on the side flank just beneath the flat top deck — weathered-brass semicircular arch, dark phenolic ring, bold radial copper contact tabs, large toothed steel ratchet gear, and brass pawl/wiper linkage.
  - **Vanilla-Matched Terminals:** Two independent downward-sloped input legs with deep open center gap and outward-angled white-ceramic Red/Green prongs + looped jumper cables; rear crossbar linking the two taller output ceramic prongs.
- **Pixel Display Behavior (`7×5` Round-Bulb Matrix):**
  - **Inventory/crafting icon, ghosts, & Disabled (`current_step == 0`):** Displays the cyan **step-staircase** bulb glyph (dim/muted when disabled in-world).
  - **Active & powered (`1..32`):** Displays the live glowing cyan **2-digit pixel readout (`01`–`32`)** (`3×5` digits on the `7×5` grid).
  - **Unpowered (`no_power`):** Screen goes dark.
- **4+4 Shoulder LED Color-Banked Strip:** Four recessed domed LEDs along each flat upper shoulder flanking the display (8 total), illuminated sequentially via a single tinted `rendering.draw_sprite` overlay updated only on step/power/rotation changes (all dark when disabled or `no_power`):
  - Steps `1–8`: Green (`1–4` left, `5–8` right)
  - Steps `9–16`: Blue (`9–12` left, `13–16` right)
  - Steps `17–24`: Amber (`17–20` left, `21–24` right)
  - Steps `25–32`: White (`25–28` left, `29–32` right)

## 6. Verification & Acceptance Criteria

- **Functional Matrix:**
  - `Loop` (`1 -> 2 -> 3 -> 1`) and `Halt` (`3 -> 0` output cleared, restarted by `reset_condition`).
  - `"circuit"` triggers across Red, Green, Both wires, constant vs. signal-vs-signal, and Space Age quality signals.
  - `"time"` triggers advancing accurately at configured duration; `nil` holding indefinitely until reset.
  - Strict linear progression with no multi-step single-tick cascades; 1-tick output propagation; disconnected/`no_power`/Aquilo `frozen` freeze (while mild brownouts keep running); `current_step` tracking on reorder/delete.
  - Global Reset priority over active steps and halted state, holding Step `1` while true.
  - Special virtual signals (`signal-each`, `signal-anything`, `signal-everything`) rejected safely across sanitizer, runtime, and GUI.
- **Persistence & Multiplayer:**
  - Blueprints (live, unbuilt ghosts, and stamped over existing live sequencers via `on_blueprint_settings_pasted`) isolated by value, starting fresh at Step `1` (or `0` if empty), surviving robot/space-platform revival, death ghosts (`on_post_entity_died`), quality fast-replace upgrades, Shift-Right/Left copy-paste (including safe recovery after pasting from a vanilla arithmetic combinator), `Ctrl+Z`/`Ctrl+Y` undo/redo, `script_raised_teleported` (e.g., Even Pickier Dollies), and `on_entity_cloned`.
  - **Undo & Redo:** Undoing a settings paste, or a blueprint placed over a sequencer, puts the previous program back starting at Step `1`; redo reapplies the one it replaced. Undoing a removal brings the sequencer back with its program (as a ghost, except in the map editor). Undoing a deconstruction mark leaves a running sequence untouched. All of this also works in the map editor, including while it is paused.
  - **Undo on Ghosts (v1 limitation):** Undoing a blueprint placed over an unbuilt sequencer ghost keeps the new program.
  - **Blueprint Parameterization (v1 limitation):** Factorio's blueprint parameter substitution cannot see signals stored inside custom `tags.step_sequencer`; stamping parameterized blueprints works cleanly without errors, while sequencer signals remain literal.
  - Save/load preserves `current_step` and `elapsed_ticks`; removed modded signals sanitized safely without crashing.
  - Factorio heavy-mode desync check passes.
- **Performance:** 500 active sequencers (mix of `1t` and `15t–60t`) run `< 0.5 ms/tick` in `show-time-usage` with no GC spikes. Marking 8,000 entities and 100 sequencers for deconstruction at once keeps script time below 250 ms.
