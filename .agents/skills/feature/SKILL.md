---
name: feature
description: >-
  Spec-anchored TDD workflow for implementing a new feature or milestone item in the
  Factorio Step Sequencer mod. Use when the user invokes /feature or asks to implement
  a milestone task, runtime capability, GUI widget, or prototype addition.
---

# Feature Implementation Workflow

## Steps

1. **Anchor on the Spec & Architecture**
   - Read the relevant sections of `docs/spec.md` and `docs/architecture.md`.
   - Confirm the feature stays within v1 scope guardrails (single `step-sequencer` entity, index-only output, 2-mode trigger, max 32 steps, no hidden child entities).

2. **Design & Isolate Pure Logic**
   - Place Factorio-independent logic (config migration/sanitization, step evaluation, row remapping, interval bucketing) under `scripts/lib/` with zero Factorio engine globals.
   - Keep Factorio 2.0 API wiring (`storage`, `entity.get_signal`, `defines.wire_connector_id.*`, GUI widgets, `rendering.draw_sprite`) in `scripts/` and `control.lua`.

3. **Write Unit Tests First (TDD)**
   - Add or update `spec/*_spec.lua` covering happy paths, edge cases (empty step table, `no_power`, global reset priority, max 1 transition per tick, row delete/reorder remapping), and invalid-signal sanitization.
   - Run `busted` to confirm the new specs fail before implementation.

4. **Implement & Enforce Invariants**
   - Implement the feature with minimal, targeted edits.
   - Check UPS/determinism invariants: cached `entity`/`control`, dirty-flag `last_emitted_step` writes, no `get_signals()` on `on_tick`, deterministic `unit_number % scan_interval` bucketing, and `script.register_on_object_destroyed(entity)` on every created/revived/cloned entity.

5. **Verify**
   - Run `luacheck .` and confirm zero warnings/errors.
   - Run `busted` and confirm all unit tests pass.
   - If behavior, schemas, or invariants changed, make targeted updates to `docs/spec.md` and/or `docs/architecture.md`.
   - List any manual in-game checks needed in `ModTest.zip` (placement, wires, GUI, blueprints, `show-time-usage`).
