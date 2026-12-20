---
name: bugfix
description: >-
  Reproduction-first bugfix workflow for the Factorio Step Sequencer mod. Use when the
  user invokes /bugfix or reports a defect, crash, desync, GUI glitch, or blueprint/paste bug.
---

# Bugfix Workflow

## Steps

1. **Reproduce & Pinpoint Root Cause**
   - Gather exact symptoms, stack trace, or reproduction steps.
   - Check `docs/architecture.md` invariants most likely implicated (tick priority chain, `no_power` freeze, `next_step` remapping, blueprint ghost tag preservation, removed-mod signal sanitization, `storage` cleanup, or multiplayer determinism).

2. **Add a Failing Regression Test**
   - Whenever the bug touches logic in `scripts/lib/` (or logic that can be extracted into `scripts/lib/`), add a failing `busted` regression test in `spec/` first.
   - Run `busted` to verify the test reproduces the failure.

3. **Apply Minimal Fix**
   - Fix the root cause cleanly without breaking Factorio 2.0 API rules (`storage`, zero-allocation `get_signal`, dirty-flag `control.parameters`, in-place GUI refresh).
   - Check for multiplayer determinism pitfalls (no `pairs()`-order-dependent side effects, no stale unvalidated `LuaEntity`/`LuaGuiElement` handles, no desyncing local caches).

4. **Verify**
   - Run `luacheck .` and `busted` — both must pass cleanly.
   - Update `docs/spec.md` or `docs/architecture.md` if the fix clarifies an invariant or edge case.
   - Summarize root cause, fix, regression test added, and any manual verification steps in Factorio (`ModTest.zip` or heavy-mode desync check).
