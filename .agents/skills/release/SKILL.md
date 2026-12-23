---
name: release
description: >-
  Pre-release verification and versioned mod zip packaging workflow for publishing
  step-sequencer to the Factorio Mod Portal. Use when the user invokes /release or asks
  to package or prepare a release build.
---

# Release Packaging Workflow

## Steps

1. **Run Automated Verification**
   - Run `luacheck .` — must exit `0` with no warnings.
   - Run `busted` — all unit tests must pass.
   - Check `git status` to ensure no unintended untracked/temp files are present.

2. **Verify Mod Metadata & Portal Assets**
   - Inspect `info.json`:
     - `"name": "step-sequencer"`
     - `"version"` matches the target semantic version (`X.Y.Z`)
     - `"factorio_version": "2.1"` and accurate `"dependencies"`
   - Verify `changelog.txt` follows Factorio's strict changelog format (`---------------------------------------------------------------------------------------------------`, `Version: X.Y.Z`, `Date: YYYY-MM-DD`, categories like `Features:` / `Bugfixes:`).
   - Confirm `thumbnail.png` (`144×144 px`), `LICENSE`, and `locale/en/step-sequencer.cfg` are present and up to date.

3. **Confirm Manual Verification Sign-Off**
   - Ensure the Section 6 verification matrix in `docs/spec.md` has been executed for this version:
     - Core functional tests, blueprint/ghost/copy-paste/clone round-trips, save/load & removed-mod signal sanitization.
     - Factorio heavy-mode multiplayer desync check.
     - 500-sequencer UPS benchmark (`< 0.5 ms/tick` in `show-time-usage`).

4. **Build Clean Versioned Zip**
   - Package `dist/step-sequencer_<version>.zip` with top-level folder `step-sequencer_<version>/` containing ONLY runtime mod files (`info.json`, `data.lua`, `data-updates.lua`, `control.lua`, `scripts/`, `prototypes/`, `graphics/`, `locale/`, `thumbnail.png`, `changelog.txt`, `LICENSE`, `README.md`).
   - Exclude dev/source artifacts: `.git/`, `.agents/`, `.vscode/`, `assets/`, `docs/`, `spec/`, `tools/`, `.env*`, `.luacheckrc`, `.busted`, `AGENTS.md`, `dist/`, `*.zip`.
   - Inspect archive contents (`unzip -l dist/step-sequencer_<version>.zip`) to confirm clean layout and verify no dev files leaked in.
