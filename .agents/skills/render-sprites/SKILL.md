---
name: render-sprites
description: >-
  Automated Blender CLI sprite, shadow, icon, and LED overlay export workflow for the
  Step Sequencer entity. Use when the user invokes /render-sprites or wants to regenerate
  or verify graphics assets from assets/blender/build_sequencer.py.
---

# Render Sprites Workflow

## Prerequisites

- `blender` CLI accessible on `PATH`.
- Pillow (`PIL`) available to the stitching script (either inside Blender's Python or system `python3`).
- Source script at `assets/blender/build_sequencer.py`.

## Steps

1. **Confirm Render Specs**
   - Verify `assets/blender/build_sequencer.py` matches `docs/architecture.md` Section 7:
     - 45° orthographic camera, upper-left directional sun + cool ambient fill, `Standard` color management (not Filmic).
     - Parametric wire-post alignment matching vanilla `arithmetic-combinator` connectors.
     - Unpainted weathered dark gunmetal chassis matching vanilla 1×2 combinator proportions, flat horizontal `7×5` bulb display bezel with dual steel straps, side-protruding C.P. Clare stepping-relay gear & copper contact arc, outward-angled ceramic Red/Green prongs, and 4+4 top-shoulder domed LEDs.

2. **Run Headless Blender Render**
   ```bash
   # Preview only (fast, does not touch graphics/):
   blender --background --python assets/blender/build_sequencer.py -- --preview

   # Final game export into graphics/:
   blender --background --python assets/blender/build_sequencer.py
   ```
   - Inspect stderr/stdout for any `bpy` or Pillow errors.

3. **Verify Exported Assets**
   - Confirm all expected outputs exist under `graphics/` with valid dimensions and alpha channels:
     - `graphics/entity/step-sequencer.png` — 4-direction HR entity sprite sheet (`N/E/S/W`, `160×160 px` per frame, `scale = 0.5`).
     - `graphics/entity/step-sequencer-shadow.png` — 4-direction single-direction ground shadow sheet (`draw_as_shadow = true`).
     - `graphics/icons/step-sequencer.png` — `64×64` 4-mipmap inventory/crafting/entity icon (`120×64 px`).
     - `graphics/entity/step-sequencer-led.png` — white radial LED glow overlay sprite (`12×12 px`) tinted at runtime across the 4+4 shoulder LEDs.
     - `graphics/entity/step-sequencer-screen.png` — `7×5` round-bulb dot-matrix atlas (`0` = dim step-staircase glyph when disabled, `01`–`32` = glowing cyan 2-digit step readout).
   - Visually inspect rendered PNGs using `read_file` to verify contrast, crispness, and alignment.

4. **Check Prototype Alignment**
   - Verify frame dimensions, `shift`, and `scale` in `data.lua` / prototype definitions match the exported sheets.
   - Remind the user to inspect the entity in-game next to vanilla Arithmetic and Decider combinators for scale, wire-post attachment, and 8-LED placement.
