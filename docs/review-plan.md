# Code Review, Hardening & Simplification Plan (`step-sequencer` v1)

This document defines the multi-model, double-blind final-pass workflow agreed upon before Milestone 7 (release packaging) and Milestone 8 (Factorio Mod Portal launch).

## 1. Locked v1 Decisions
- **Target platform:** Factorio **2.1** / Space Age (`base >= 2.1`, `? space-age`).
- **Linear progression only:** Remove leftover `next_step` references from `docs/spec.md` and `docs/architecture.md` (can be added later as an optional schema field if ever needed).
- **Step label max length:** **`32` characters** (update `scripts/lib/config.lua`, `scripts/gui.lua`, and `spec/config_spec.lua` to match `docs/spec.md`).
- **Default scan interval:** Keep `1t` (`60 Hz`), adding a short feedback-loop settling note in the Scan tooltip.
- **Council configuration:** Double-blind (`--blind` on by default, shuffled `Reviewer A / B / C`, reveal key stored separately in `.key.json` and never opened before synthesis) at maximum thinking effort (`--effort max`):
  - OpenAI API: `gpt-6.3-astra`
  - Anthropic Claude Code CLI: `claude-opus-5-6` (`--effort max`)
  - Gemini Neon (`Extra High`) via isolated subagent (`--extra-review`)

---

## 2. Goal & Acceptance Rubric

**Goal:** Achieve **minimum essential complexity at zero UPS, correctness, or readability cost** — *not* raw line-count code golf.

### Accept a Proposal Only If It Passes All 5 Checks
1. **Structural Value:** Deletes dead code, consolidates real duplication, removes a redundant branch/state field, or measurably improves the benchmark.
2. **Invariant-Preserving:** Zero unintended changes to observable behavior, `storage` layout, blueprint `tags.step_sequencer`, Factorio 2.1 API contracts, tick priority order, or multiplayer determinism.
3. **UPS-Neutral or Faster:** Zero new table, closure, or string allocations on any path reached from `on_tick`.
4. **Debuggable Lua 5.2:** Preserves clear line-level stack traces and self-evident control flow.
5. **Proportional:** Complexity reduction justifies the diff churn (skip cosmetic micro-rewrites).

### Automatic Rejection Rules
Reject any proposal that:
- Packs multiple statements onto one line solely to save LOC.
- Uses `cond and x or y` where `x` can evaluate to `false` or `nil`.
- Removes defensive checks in `scripts/lib/config.lua`, the explicit 4-stage priority chain in `scripts/lib/evaluator.lua`, `last_emitted_step` dirty guards, cached file-local `defines.*` upvalues, or the zero-allocation `active_entity` signal reader in `scripts/runtime.lua`.
- Compresses projected coordinate tables (`LED_OFFSETS` / `SCREEN_OFFSETS`) or introduces fragile positional widget walks.
- Violates v1 scope guardrails in `AGENTS.md`.

---

## 3. Council Artifact Format & Merge Rule

**Never ask reviewers for full-file rewrites or raw unified diffs.** Each blinded reviewer emits up to **12 atomic, independently cherry-pickable proposals**:

```markdown
### [P1] <Short title>
- **Category:** `CRITICAL | CORRECTNESS | PERF | DEDUP | CLARITY | DEAD_CODE`
- **Location:** `path/to/file.lua:L120-L158` (`function_name`)
- **Before:** exact current snippet
- **After:** exact replacement snippet
- **Benefit:** dead code | duplication (list call sites) | branch/state removed | benchmark
- **Risk / Verification:** invariant touched and test/gate that validates it
```

- **Stage 1:** All 3 reviewers receive identical line-numbered source files + `AGENTS.md` + `docs/architecture.md` and submit independent `[P#]` ledgers.
- **Stage 2 (Blind Peer Critique):** All reviewers receive the same line-numbered source files + anonymized Stage 1 ledgers (`Reviewer A / B / C`) and tag every proposal `[KEEP]`, `[CHALLENGE]`, or `[DROP]`, plus note any missed issues.
- **Stage 3 (Chairman Synthesis & Merge Rule):**
  - **Auto-Accept:** `>= 2/3` reviewers tag `[KEEP]`, zero unresolved `[CHALLENGE]` naming a broken invariant, and full rubric compliance.
  - **Benchmark / Human Tie-Break:** Contested `[PERF]` or structural proposals require a measured benchmark gain or explicit owner sign-off.
  - **One Implementer:** A single coding pass applies the accepted proposals cleanly and runs all required gates. If two accepted proposals overlap, pick one whole (never merge an unreviewed hybrid).
- **Convergence:** Maximum **1 council round per batch** (run a 2nd round only if a correctness bug is uncovered or an automated gate fails).

---

## 4. Phased Execution Plan

### Step 0 — Pre-Flight, Tooling & Doc Sync
1. **Commit Pass 2 baseline:** Stage and commit the verified Pass 2 lifecycle/power/Aquilo/special-signal changes (`info.json`, `data-updates.lua`, `control.lua`, `scripts/*`, `spec/*`) so `git` has a clean rollback checkpoint.
2. **Enforce 32-char label limit:** Set `MAX_LABEL_LENGTH = 32` in `scripts/lib/config.lua`, verify `scripts/gui.lua` and `spec/config_spec.lua`, and re-run `luacheck . && busted`.
3. **Sync docs:** Update `AGENTS.md`, `docs/spec.md`, and `docs/architecture.md` to reflect Factorio `2.1`, removal of `next_step`, `32`-char labels, `data-updates.lua` / Aquilo `frozen` + brownout/disconnected power contract, and exact red/green tech unlock.
4. **Upgrade `tools/council.py`:**
   - Prefix attached file contents with exact line numbers (`1: ...`).
   - Raise the file-size cap to fit `scripts/gui.lua` (`>= 80,000` chars) and fail loudly instead of silently truncating; support optional `file:start-end` slicing.
   - Include the line-numbered batch source in **Stage 2** as well as Stage 1 so peer critiques verify citations against real code.
   - Pass `reasoning_effort` for OpenAI API (`gpt-6.3-astra`).

### Step 1 — Pass 3: GUI Correctness, Multi-Viewer Sync & Tests
Fix behavioral GUI bugs *before* running the simplification pass:
- Safe time-field editing (draft value, commit valid `>= 1` on `on_gui_confirmed` / unit change / close; never fire on empty `""` or intermediate keystrokes).
- Reset `elapsed_ticks = 0` when changing the active step's trigger mode.
- Keep newly added Global Reset conditions inactive until a signal is chosen (don't default straight to active `signal-A > 0`).
- Refresh all open viewers of the same sequencer on non-structural edits (multiplayer sync).
- Replace `flow.clear()` rebuilds in `refresh_connection_side` with in-place tooltip updates (only rebuild when network IDs change) and check replacing `get_circuit_network` with `LuaWireConnector.network_id` where supported in 2.1.
- Preserve scroll position (`scroll_to_element`) after structural row rebuilds, handle clicking ghost sequencers cleanly, and move remaining hardcoded English GUI strings into `locale/en/step-sequencer.cfg`.
- Add `spec/gui_spec.lua` covering all GUI mutation/validation handlers and multi-viewer sync.
- Run **G1 + G2** and commit.

### Step 2 — Pass 4: Benchmark-Driven UPS Optimization
1. Run a repeatable **500-sequencer `1t` baseline** in headless Factorio 2.1.28 across 3 workloads (all-Hold, all-Circuit-waiting, all-Transitioning; warm-up excluded), recording `scriptUpdate` distribution (`avg`, `p50`, `p95`, `max`) and determinism checksum.
2. Test targeted optimizations individually and keep **only** those whose gain exceeds run-to-run noise with identical checksums:
   - Precomputed `SCREEN_SPRITES[0..32]` lookup table.
   - Single reused file-local `PARAMS` table in `runtime.sync_output` (fully rewriting every field including `output_signal = nil`).
   - Cached LED/screen target & color dirty checks in `scripts/led.lua` (never reading `.color`/`.target` back from C++).
   - Simple early return for halted/empty sequencers with no `reset_condition`.
3. Lock the post-Pass 4 `scriptUpdate` timing + determinism checksum as the **non-regression floor** and commit.

### Step 3 — Bottom-Up Simplification Pass (4 Dependency Batches)
Run the blinded 3-model council (`--blind --effort max`) sequentially in dependency order:

| Batch | Files | LOC | Commit Granularity | Required Gates |
|---|---|---:|---|---|
| **B1: Data & Prototypes** | `data.lua`, `data-updates.lua`, `prototypes/step-sequencer.lua` | 174 | 1 commit / batch | G1 + G2 |
| **B2: Pure Core Libs** | `scripts/lib/{time_format,buckets,evaluator,config}.lua` | 647 | 1 commit / batch | G1 + G3 |
| **B3: Runtime & Visuals** | `control.lua`, `scripts/led.lua`, `scripts/runtime.lua` | 821 | **1 commit per tick-path change** | G1 + G2 + G3 |
| **B4: GUI (`scripts/gui.lua`)** | Full file shown; edits scoped per slice (1. Shared helpers -> 2. View/builders -> 3. Refresh/dialogs -> 4. Handlers) | 1,670 | 1 commit / slice | G1 + G2 (+ in-client check) |

### Step 4 — Pass 5: Asset Technical Fixes & Final Release Gate
1. Fix the clipped West shadow in `assets/blender/build_sequencer.py` -> re-export `graphics/entity/step-sequencer-shadow.png`.
2. Render and wire a dedicated `256×256` technology icon (`graphics/technology/step-sequencer.png`).
3. Run final verification across the entire diff (`G1`–`G4`), including save/load with GUI open, heavy-mode check, and running the headless functional suite against the packaged release zip before Milestone 7/8.

---

## 5. Automated Verification Gates

| Gate | Command / Check | Pass Criterion |
|---|---|---|
| **G1: Static & Unit** | `luacheck . && busted && git diff --check` | `0` warnings/errors, `100%` passing |
| **G2: Headless Functional** | `python3 tools/engine_tests/run.py` on Factorio 2.1.28 (lifecycle, blueprints, paste, death/upgrade, power/brownout/Aquilo, flip/rotate, special signals) | Exit `0`, `0` prototype warnings |
| **G3: UPS & Determinism** | Factorio 2.1.28 `--benchmark` (500 sequencers @ `1t`, `--benchmark-consistency`, `--benchmark-verbose scriptUpdate`) | Matches or beats Pass 4 floor within noise band; identical checksum |
| **G4: Release Sanity** | Save/load with open GUI + heavy-mode check + headless run against packaged zip | Zero desyncs, zero missing files |
