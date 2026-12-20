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
     - Unpainted dark gunmetal chassis (~`0.92 × 1.45` tiles), brushed-brass cam drum, copper leaf-spring contacts, toothed ratchet wheel, 8 recessed LED slots.

2. **Run Headless Blender Render**
   ```bash
   blender --background --python assets/blender/build_sequencer.py
   ```
   - Inspect stderr/stdout for any `bpy` or Pillow errors.

3. **Verify Exported Assets**
   - Confirm all expected outputs exist under `graphics/` with valid dimensions and alpha channels:
     - 4-direction HR entity sprite sheet (`N/E/S/W`, ~`144×124 px` per frame, `scale = 0.5`).
     - 4-direction ground shadow sheet (`draw_as_shadow = true`).
     - `64×64 px` item/recipe icon (with mipmaps).
     - `~8×8 px` white LED glow overlay sprite.
   - Visually inspect rendered PNGs using `read_file` to verify contrast, crispness, and alignment.

4. **Check Prototype Alignment**
   - Verify frame dimensions, `shift`, and `scale` in `data.lua` / prototype definitions match the exported sheets.
   - Remind the user to inspect the entity in-game next to vanilla Arithmetic and Decider combinators for scale, wire-post attachment, and 8-LED placement.
