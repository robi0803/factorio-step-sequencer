# AGENTS.md — Factorio Step Sequencer Mod

Factorio 2.1 (base game + optional Space Age) mod (`step-sequencer`) adding a single hardware-inspired **Step Sequencer** combinator (1×2 `arithmetic-combinator` shell) that tracks up to 32 ordered stages and emits the active step index on a configurable output signal.

## Spec-Anchored Docs (Read Before Editing)

- [docs/spec.md](docs/spec.md) — User-facing behavior, v1 scope/non-goals, GUI layout, art direction, and verification matrix.
- [docs/architecture.md](docs/architecture.md) — Data schemas, tick evaluation priority chain, UPS/bucketing invariants, blueprint/migration contracts, and Blender pipeline specs.
- Keep both docs updated whenever behavior, schemas, or invariants change; make targeted incremental edits rather than full rewrites.

## Factorio 2.1 API & Architecture Rules

- **Lua 5.2 + Factorio 2.1 only:** Never use Factorio 1.1 APIs.
  - Persistent runtime state lives in `storage` (NOT `global`).
  - Use `defines.wire_connector_id.combinator_input_red` / `combinator_input_green` / `combinator_output_red` / `combinator_output_green` (NOT legacy `defines.wire_type` or `get_circuit_network` on `on_tick`).
  - Read circuit signals via zero-allocation `entity.get_signal(signal_id, wire_a, wire_b)` (passing both input connectors in one call for `"both"` wire mode). Never call `get_signals()` on the `on_tick` hot path.
  - Reject special virtual signals (`signal-each`, `signal-anything`, `signal-everything`, and any `proto.special`) across sanitizer, runtime, and GUI.
- **Direct Shell Output (v1):** No hidden child entities. Emit `output_signal = current_step` via `LuaArithmeticCombinatorControlBehavior` (`0 + current_step -> output_signal`, or clear output when `current_step == 0`). Guard writes with `last_emitted_step` so steady-state ticks are read-only.
- **Strict Per-Tick Priority Chain:**
  1. Validity & power/freeze guard via shared `runtime.is_entity_powered(entity)` (freezes `elapsed_ticks` on `no_power`, Aquilo `frozen`, or `low_power` when no grid delivers energy, as in a blackout or when disconnected; brownouts keep running; `N == 0` -> `current_step = 0`).
  2. Global `reset_condition` (overrides active/halted state -> `current_step = 1`, `elapsed_ticks = 0`, stop for this tick).
  3. Halted check (`current_step == 0` -> return).
  4. Active step trigger (`"circuit"` | `"time"` | `nil` hold) — **at most one transition per scan tick** (never cascade `1 -> 2 -> 3` in one tick).
- **UPS & Determinism:**
  - Cache `entity` and `control` in `storage.sequencers[unit_number]`; cache `defines.*` as file-local upvalues.
  - Stagger non-1t intervals (`5t`, `15t`, `30t`, `60t`) deterministically by `unit_number % scan_interval` in per-interval buckets.
  - Always check `next(storage.open_guis)` before doing GUI refresh work; throttle open-GUI refreshes to every 5–10 ticks and mutate captions/sprites in place without rebuilding widgets.
  - Never rely on unspecified `pairs()` iteration order for observable side effects.
- **Lifecycle & Persistence:**
  - Register every placed/revived/cloned sequencer with `script.register_on_object_destroyed(entity)` alongside mine/died/destroy events.
  - Serialize only `config` (with `schema_version = 1`) into `tags.step_sequencer`; exclude runtime fields (`current_step`, `elapsed_ticks`).
  - In `on_player_setup_blueprint`, skip overwriting tags on unbuilt ghosts.
  - Route both `on_configuration_changed` and blueprint/paste deserialization through `migrate_and_sanitize_config(cfg)`.
- **Pure-Lua Testable Core:** Keep Factorio-independent logic (step transition evaluation, step reorder/delete handling, `migrate_and_sanitize_config`, time formatting) in `scripts/lib/` with zero Factorio engine globals so `busted` runs natively in milliseconds.
- **v1 Scope Guardrails:** Single entity only, index-only output, 2-mode trigger (`circuit` | `time` | `nil`), max 32 steps. Do not add companion entities, per-step multi-signal outputs, or embedded scripting.

## Commands

- **Lint:** `luacheck .`
- **Unit tests:** `busted`
- **Engine tests:** `python3 tools/engine_tests/run.py [group ...]` runs the mod in real headless Factorio (about 11 s; `--mod-zip` tests a packaged zip). Needs a save with a player, `ModTest.zip` by default. Run it for changes to lifecycle, blueprint, paste, undo or tick code.
- **Render sprites (Blender CLI):** `blender --background --python assets/blender/build_sequencer.py`
- **Local Factorio mod symlink:** `~/.factorio/mods/step-sequencer` -> repo root

## Reusable Agent Skills

Project workflow skills live under `.agents/skills/`:
- `feature` — Spec-anchored TDD workflow for implementing a new feature or milestone item.
- `bugfix` — Reproduction-first bugfix workflow with regression test and determinism checks.
- `render-sprites` — Automated Blender CLI sprite/shadow/icon/LED export and verification.
- `release` — Pre-release verification, `info.json`/`changelog.txt` checks, and clean versioned zip packaging.
