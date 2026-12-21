"""Procedural Blender (bpy) + Pillow asset generator for the Factorio Step Sequencer mod.

Matches locked Concept V4 (assets/reference/concept_step_sequencer.jpg):
- Vanilla-matched compact 1x2 sloped unpainted gunmetal/cast-iron hull with rust/grime
- Independent downward-sloped input legs with deep open center gap & outward-angled Red/Green ceramic prongs
- Rear crossbar output posts with looped Red/Green jumper cables
- Strictly flat horizontal top crown with riveted 7x5 round-bulb cyan LED matrix + dual rusty-steel straps
- Side-protruding C.P. Clare stepping relay (weathered-brass arch, dark phenolic ring, 9 radial copper tabs,
  toothed steel ratchet gear, and brass pawl linkage) jutting out the right flank just under the flat top deck
- 4+4 recessed domed LEDs perched cleanly on the left & right flat top shoulders

Preview only (fast ~35s, does NOT touch graphics/):
    blender --background --python assets/blender/build_sequencer.py -- --preview

Export final game assets into graphics/:
    blender --background --python assets/blender/build_sequencer.py
"""

import math
import os
import sys

import bpy
from mathutils import Euler
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
GRAPHICS_ENTITY_DIR = os.path.join(REPO_ROOT, "graphics", "entity")
GRAPHICS_ICONS_DIR = os.path.join(REPO_ROOT, "graphics", "icons")
TMP_DIR = os.path.join(REPO_ROOT, "assets", "renders", "tmp")
PREVIEW_DIR = os.path.join(REPO_ROOT, "assets", "renders", "preview")
BLEND_PATH = os.path.join(REPO_ROOT, "assets", "blender", "step_sequencer.blend")

FRAME_SIZE = 160
PIXELS_PER_TILE = 64.0  # HR (scale = 0.5 => 32 logical px/tile)
ORTHO_SCALE = FRAME_SIZE / PIXELS_PER_TILE  # 2.5 tiles
# Matches vanilla arithmetic/decider combinator vertical sprite shift (util.by_pixel(0, 6) = +12 HR px)
SPRITE_SHIFT_HR_Y = 12.0
SPRITE_SHIFT_TILES_Y = SPRITE_SHIFT_HR_Y / PIXELS_PER_TILE  # 0.1875 tiles

# Strictly flat horizontal top crown display (centered on double-sloped vanilla-scale hull)
SCREEN_LOCAL_POS = (0.0, 0.0, 0.69)

# 4+4 domed LEDs perched cleanly along the left & right flat top shoulders (clear of screen rim in all 4 dirs)
LED_LOCAL_POSITIONS = [
    (-0.385, 0.32, 0.688),
    (-0.385, 0.11, 0.688),
    (-0.385, -0.10, 0.688),
    (-0.385, -0.31, 0.688),
    (0.385, 0.32, 0.688),
    (0.385, 0.11, 0.688),
    (0.385, -0.10, 0.688),
    (0.385, -0.31, 0.688),
]


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_weathered_metal_material(
    name,
    base_color,
    rust_color=(0.25, 0.068, 0.018),
    dirt_color=(0.14, 0.085, 0.045),
    soot_color=(0.012, 0.011, 0.011),
    edge_color=(0.64, 0.61, 0.57),
    rust_amount=0.52,
    dirt_amount=0.55,
    soot_amount=0.58,
    edge_wear=0.78,
    metallic=0.80,
    roughness=0.46,
    specular=0.28,
    noise_scale=5.2,
    bump_strength=0.34,
    ao_samples=2,
):
    """Wube-grade high-contrast macro-weathered forged metal (calibrated to vanilla luma p05~12, med~62, p95~160):
    1. Macro-scale chipped bare-steel edge wear on beveled corners (readable at 160x160 game resolution!)
    2. Deep black oil/soot stains & crevice grime pooling around vents, bolts, and panel seams
    3. Rich oxidized dark-rust blotches + Voronoi cast-iron pitting
    4. Ground-up Nauvis mud/dust + physically-driven roughness/metallic/specular contrast
    """
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Specular"].default_value = specular

    tex_coord = nt.nodes.new("ShaderNodeTexCoord")
    geom = nt.nodes.new("ShaderNodeNewGeometry")

    # Medium macro forged-iron mottling & pitting (sized so blotches read crisply at 1:1 game pixels!)
    noise_fine = nt.nodes.new("ShaderNodeTexNoise")
    noise_fine.inputs["Scale"].default_value = noise_scale * 1.4
    noise_fine.inputs["Detail"].default_value = 8.0
    noise_fine.inputs["Roughness"].default_value = 0.72

    # Broad macro rust & soot blotch noise (scale ~3.2 so distinct patches show up at 160x160!)
    noise_patch = nt.nodes.new("ShaderNodeTexNoise")
    noise_patch.inputs["Scale"].default_value = noise_scale * 0.62
    noise_patch.inputs["Detail"].default_value = 6.0
    noise_patch.inputs["Roughness"].default_value = 0.68
    noise_patch.inputs["Distortion"].default_value = 0.45

    # Secondary offset noise for dark oil/soot streaks
    noise_soot = nt.nodes.new("ShaderNodeTexNoise")
    noise_soot.inputs["Scale"].default_value = noise_scale * 0.85
    noise_soot.inputs["Detail"].default_value = 5.0
    noise_soot.inputs["Roughness"].default_value = 0.70

    # Macro edge-chip breakup noise (scale ~7.5 so individual silver chips read on straps/corners!)
    noise_chip = nt.nodes.new("ShaderNodeTexNoise")
    noise_chip.inputs["Scale"].default_value = noise_scale * 1.45
    noise_chip.inputs["Detail"].default_value = 6.0
    noise_chip.inputs["Roughness"].default_value = 0.78

    # Crevice ambient occlusion (wider distance so panel joints & under-cable areas get deep Wube shadows)
    ao = nt.nodes.new("ShaderNodeAmbientOcclusion")
    ao.samples = ao_samples
    ao.inputs["Distance"].default_value = 0.36

    crevice = nt.nodes.new("ShaderNodeMath")
    crevice.operation = "SUBTRACT"
    crevice.inputs[0].default_value = 1.0
    crevice.use_clamp = True

    # --- Layer 1: Bold macro rust blotches boosted in crevices ---
    crevice_boost = nt.nodes.new("ShaderNodeMath")
    crevice_boost.operation = "MULTIPLY"
    crevice_boost.inputs[1].default_value = 0.45

    rust_raw = nt.nodes.new("ShaderNodeMath")
    rust_raw.operation = "ADD"

    ramp_rust = nt.nodes.new("ShaderNodeValToRGB")
    ramp_rust.color_ramp.elements[0].position = 0.46
    ramp_rust.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
    ramp_rust.color_ramp.elements[1].position = 0.66
    ramp_rust.color_ramp.elements[1].color = (rust_amount, rust_amount, rust_amount, 1.0)

    mix_rust = nt.nodes.new("ShaderNodeMixRGB")
    mix_rust.blend_type = "MIX"
    mix_rust.inputs["Color1"].default_value = (*base_color, 1.0)
    mix_rust.inputs["Color2"].default_value = (*rust_color, 1.0)

    # --- Layer 2: Deep black oil / scorch / soot patches (crucial for gritty dark Factorio contrast!) ---
    soot_crev = nt.nodes.new("ShaderNodeMath")
    soot_crev.operation = "MULTIPLY"
    soot_crev.inputs[1].default_value = 0.55

    soot_raw = nt.nodes.new("ShaderNodeMath")
    soot_raw.operation = "ADD"

    ramp_soot = nt.nodes.new("ShaderNodeValToRGB")
    ramp_soot.color_ramp.elements[0].position = 0.52
    ramp_soot.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
    ramp_soot.color_ramp.elements[1].position = 0.72
    ramp_soot.color_ramp.elements[1].color = (soot_amount, soot_amount, soot_amount, 1.0)

    mix_soot = nt.nodes.new("ShaderNodeMixRGB")
    mix_soot.blend_type = "MIX"
    mix_soot.inputs["Color2"].default_value = (*soot_color, 1.0)

    # --- Layer 3: Ground-up Nauvis mud / dirt accumulation (strongest near Z < 0.38) ---
    sep_pos = nt.nodes.new("ShaderNodeSeparateXYZ")
    dirt_height = nt.nodes.new("ShaderNodeMapRange")
    dirt_height.clamp = True
    dirt_height.inputs["From Min"].default_value = 0.02
    dirt_height.inputs["From Max"].default_value = 0.40
    dirt_height.inputs["To Min"].default_value = 1.0
    dirt_height.inputs["To Max"].default_value = 0.0

    ramp_dirt_noise = nt.nodes.new("ShaderNodeValToRGB")
    ramp_dirt_noise.color_ramp.elements[0].position = 0.34
    ramp_dirt_noise.color_ramp.elements[0].color = (0.18, 0.18, 0.18, 1.0)
    ramp_dirt_noise.color_ramp.elements[1].position = 0.66
    ramp_dirt_noise.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)

    dirt_mul1 = nt.nodes.new("ShaderNodeMath")
    dirt_mul1.operation = "MULTIPLY"
    dirt_fac = nt.nodes.new("ShaderNodeMath")
    dirt_fac.operation = "MULTIPLY"
    dirt_fac.inputs[1].default_value = dirt_amount

    mix_dirt = nt.nodes.new("ShaderNodeMixRGB")
    mix_dirt.blend_type = "MIX"
    mix_dirt.inputs["Color2"].default_value = (*dirt_color, 1.0)

    # --- Layer 4: High-contrast chipped bare-steel edge wear (Bevel normal dot Geometry normal) ---
    bevel_node = nt.nodes.new("ShaderNodeBevel")
    bevel_node.samples = 4
    bevel_node.inputs["Radius"].default_value = 0.058

    edge_dot = nt.nodes.new("ShaderNodeVectorMath")
    edge_dot.operation = "DOT_PRODUCT"

    edge_range = nt.nodes.new("ShaderNodeMapRange")
    edge_range.clamp = True
    edge_range.inputs["From Min"].default_value = 0.78
    edge_range.inputs["From Max"].default_value = 0.988
    edge_range.inputs["To Min"].default_value = 1.0
    edge_range.inputs["To Max"].default_value = 0.0

    ramp_chip = nt.nodes.new("ShaderNodeValToRGB")
    ramp_chip.color_ramp.elements[0].position = 0.38
    ramp_chip.color_ramp.elements[0].color = (0.08, 0.08, 0.08, 1.0)
    ramp_chip.color_ramp.elements[1].position = 0.58
    ramp_chip.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)

    edge_mul1 = nt.nodes.new("ShaderNodeMath")
    edge_mul1.operation = "MULTIPLY"
    edge_fac = nt.nodes.new("ShaderNodeMath")
    edge_fac.operation = "MULTIPLY"
    edge_fac.inputs[1].default_value = edge_wear
    edge_fac.use_clamp = True

    mix_edge = nt.nodes.new("ShaderNodeMixRGB")
    mix_edge.blend_type = "MIX"
    mix_edge.inputs["Color2"].default_value = (*edge_color, 1.0)

    # --- Layer 5: Forged mottling + deep crushed crevice AO (pushes crevices down to vanilla p05 ~ 12!) ---
    ramp_grime = nt.nodes.new("ShaderNodeValToRGB")
    ramp_grime.color_ramp.elements[0].position = 0.26
    ramp_grime.color_ramp.elements[0].color = (0.30, 0.30, 0.30, 1.0)
    ramp_grime.color_ramp.elements[1].position = 0.74
    ramp_grime.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)

    mix_grime = nt.nodes.new("ShaderNodeMixRGB")
    mix_grime.blend_type = "MULTIPLY"
    mix_grime.inputs["Fac"].default_value = 0.58

    ramp_ao = nt.nodes.new("ShaderNodeValToRGB")
    ramp_ao.color_ramp.elements[0].position = 0.16
    ramp_ao.color_ramp.elements[0].color = (0.02, 0.02, 0.02, 1.0)
    ramp_ao.color_ramp.elements[1].position = 0.92
    ramp_ao.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)

    mix_ao = nt.nodes.new("ShaderNodeMixRGB")
    mix_ao.blend_type = "MULTIPLY"
    mix_ao.inputs["Fac"].default_value = 0.94

    # --- Physically-driven Roughness & Metallic maps ---
    crud_sum1 = nt.nodes.new("ShaderNodeMath")
    crud_sum1.operation = "ADD"
    crud_sum = nt.nodes.new("ShaderNodeMath")
    crud_sum.operation = "ADD"
    crud_sum.use_clamp = True

    rough_map = nt.nodes.new("ShaderNodeMapRange")
    rough_map.clamp = True
    rough_map.inputs["From Min"].default_value = 0.0
    rough_map.inputs["From Max"].default_value = 1.0
    rough_map.inputs["To Min"].default_value = roughness
    rough_map.inputs["To Max"].default_value = 0.92

    edge_polish = nt.nodes.new("ShaderNodeMath")
    edge_polish.operation = "MULTIPLY"
    edge_polish.inputs[1].default_value = 0.22

    rough_final = nt.nodes.new("ShaderNodeMath")
    rough_final.operation = "SUBTRACT"
    rough_final.use_clamp = True

    metal_map = nt.nodes.new("ShaderNodeMapRange")
    metal_map.clamp = True
    metal_map.inputs["From Min"].default_value = 0.0
    metal_map.inputs["From Max"].default_value = 1.0
    metal_map.inputs["To Min"].default_value = metallic
    metal_map.inputs["To Max"].default_value = 0.08

    # Dual-scale heavy forged bump
    bump_mix = nt.nodes.new("ShaderNodeMixRGB")
    bump_mix.blend_type = "MIX"
    bump_mix.inputs["Fac"].default_value = 0.40

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = bump_strength
    bump.inputs["Distance"].default_value = 0.024

    # Wire everything up
    nt.links.new(tex_coord.outputs["Object"], noise_fine.inputs["Vector"])
    nt.links.new(tex_coord.outputs["Object"], noise_patch.inputs["Vector"])
    nt.links.new(tex_coord.outputs["Object"], noise_soot.inputs["Vector"])
    nt.links.new(tex_coord.outputs["Object"], noise_chip.inputs["Vector"])

    nt.links.new(ao.outputs["AO"], crevice.inputs[1])
    nt.links.new(crevice.outputs["Value"], crevice_boost.inputs[0])
    nt.links.new(noise_patch.outputs["Fac"], rust_raw.inputs[0])
    nt.links.new(crevice_boost.outputs["Value"], rust_raw.inputs[1])
    nt.links.new(rust_raw.outputs["Value"], ramp_rust.inputs["Fac"])
    nt.links.new(ramp_rust.outputs["Color"], mix_rust.inputs["Fac"])

    nt.links.new(crevice.outputs["Value"], soot_crev.inputs[0])
    nt.links.new(noise_soot.outputs["Fac"], soot_raw.inputs[0])
    nt.links.new(soot_crev.outputs["Value"], soot_raw.inputs[1])
    nt.links.new(soot_raw.outputs["Value"], ramp_soot.inputs["Fac"])
    nt.links.new(mix_rust.outputs["Color"], mix_soot.inputs["Color1"])
    nt.links.new(ramp_soot.outputs["Color"], mix_soot.inputs["Fac"])

    nt.links.new(geom.outputs["Position"], sep_pos.inputs["Vector"])
    nt.links.new(sep_pos.outputs["Z"], dirt_height.inputs["Value"])
    nt.links.new(noise_patch.outputs["Fac"], ramp_dirt_noise.inputs["Fac"])
    nt.links.new(dirt_height.outputs["Result"], dirt_mul1.inputs[0])
    nt.links.new(ramp_dirt_noise.outputs["Color"], dirt_mul1.inputs[1])
    nt.links.new(dirt_mul1.outputs["Value"], dirt_fac.inputs[0])
    nt.links.new(dirt_fac.outputs["Value"], mix_dirt.inputs["Fac"])
    nt.links.new(mix_soot.outputs["Color"], mix_dirt.inputs["Color1"])

    nt.links.new(geom.outputs["Normal"], edge_dot.inputs[0])
    nt.links.new(bevel_node.outputs["Normal"], edge_dot.inputs[1])
    nt.links.new(edge_dot.outputs["Value"], edge_range.inputs["Value"])
    nt.links.new(noise_chip.outputs["Fac"], ramp_chip.inputs["Fac"])
    nt.links.new(edge_range.outputs["Result"], edge_mul1.inputs[0])
    nt.links.new(ramp_chip.outputs["Color"], edge_mul1.inputs[1])
    nt.links.new(edge_mul1.outputs["Value"], edge_fac.inputs[0])
    nt.links.new(edge_fac.outputs["Value"], mix_edge.inputs["Fac"])
    nt.links.new(mix_dirt.outputs["Color"], mix_edge.inputs["Color1"])

    nt.links.new(noise_fine.outputs["Fac"], ramp_grime.inputs["Fac"])
    nt.links.new(mix_edge.outputs["Color"], mix_grime.inputs["Color1"])
    nt.links.new(ramp_grime.outputs["Color"], mix_grime.inputs["Color2"])

    nt.links.new(ao.outputs["AO"], ramp_ao.inputs["Fac"])
    nt.links.new(mix_grime.outputs["Color"], mix_ao.inputs["Color1"])
    nt.links.new(ramp_ao.outputs["Color"], mix_ao.inputs["Color2"])
    nt.links.new(mix_ao.outputs["Color"], bsdf.inputs["Base Color"])

    nt.links.new(ramp_rust.outputs["Color"], crud_sum1.inputs[0])
    nt.links.new(dirt_fac.outputs["Value"], crud_sum1.inputs[1])
    nt.links.new(crud_sum1.outputs["Value"], crud_sum.inputs[0])
    nt.links.new(ramp_soot.outputs["Color"], crud_sum.inputs[1])
    nt.links.new(crud_sum.outputs["Value"], rough_map.inputs["Value"])
    nt.links.new(edge_fac.outputs["Value"], edge_polish.inputs[0])
    nt.links.new(rough_map.outputs["Result"], rough_final.inputs[0])
    nt.links.new(edge_polish.outputs["Value"], rough_final.inputs[1])
    nt.links.new(rough_final.outputs["Value"], bsdf.inputs["Roughness"])

    nt.links.new(crud_sum.outputs["Value"], metal_map.inputs["Value"])
    nt.links.new(metal_map.outputs["Result"], bsdf.inputs["Metallic"])

    nt.links.new(noise_fine.outputs["Fac"], bump_mix.inputs["Color1"])
    nt.links.new(noise_chip.outputs["Fac"], bump_mix.inputs["Color2"])
    nt.links.new(bump_mix.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def make_weathered_insulator_material(
    name,
    base_color,
    dirt_color=(0.025, 0.018, 0.014),
    roughness=0.46,
    specular=0.22,
    dirt_strength=0.58,
    bump_strength=0.12,
    ao_samples=2,
):
    """Dark, gritty, oil-streaked rubber cable jacket or ribbed ceramic insulator (matching vanilla cables!)."""
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Metallic"].default_value = 0.02
    bsdf.inputs["Specular"].default_value = specular
    bsdf.inputs["Roughness"].default_value = roughness

    tex_coord = nt.nodes.new("ShaderNodeTexCoord")
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 7.5
    noise.inputs["Detail"].default_value = 6.0
    noise.inputs["Roughness"].default_value = 0.70

    ao = nt.nodes.new("ShaderNodeAmbientOcclusion")
    ao.samples = ao_samples
    ao.inputs["Distance"].default_value = 0.26

    ramp_dirt = nt.nodes.new("ShaderNodeValToRGB")
    ramp_dirt.color_ramp.elements[0].position = 0.36
    ramp_dirt.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
    ramp_dirt.color_ramp.elements[1].position = 0.68
    ramp_dirt.color_ramp.elements[1].color = (dirt_strength, dirt_strength, dirt_strength, 1.0)

    mix_dirt = nt.nodes.new("ShaderNodeMixRGB")
    mix_dirt.blend_type = "MIX"
    mix_dirt.inputs["Color1"].default_value = (*base_color, 1.0)
    mix_dirt.inputs["Color2"].default_value = (*dirt_color, 1.0)

    ramp_ao = nt.nodes.new("ShaderNodeValToRGB")
    ramp_ao.color_ramp.elements[0].position = 0.16
    ramp_ao.color_ramp.elements[0].color = (0.03, 0.03, 0.03, 1.0)
    ramp_ao.color_ramp.elements[1].position = 0.90
    ramp_ao.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)

    mix_ao = nt.nodes.new("ShaderNodeMixRGB")
    mix_ao.blend_type = "MULTIPLY"
    mix_ao.inputs["Fac"].default_value = 0.90

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = bump_strength
    bump.inputs["Distance"].default_value = 0.015

    nt.links.new(tex_coord.outputs["Object"], noise.inputs["Vector"])
    nt.links.new(noise.outputs["Fac"], ramp_dirt.inputs["Fac"])
    nt.links.new(ramp_dirt.outputs["Color"], mix_dirt.inputs["Fac"])
    nt.links.new(ao.outputs["AO"], ramp_ao.inputs["Fac"])
    nt.links.new(mix_dirt.outputs["Color"], mix_ao.inputs["Color1"])
    nt.links.new(ramp_ao.outputs["Color"], mix_ao.inputs["Color2"])
    nt.links.new(mix_ao.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def make_solid_material(name, base_color, metallic=0.08, roughness=0.38, specular=0.50):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*base_color, 1.0)
    bsdf.inputs["Metallic"].default_value = metallic
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Specular"].default_value = specular
    return mat


def make_emissive_material(name, color, strength=4.6):
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1.0)
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return mat


def add_box(parent, name, size, location, mat, bevel=0.016, rotation=(0, 0, 0)):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=location, rotation=rotation)
    obj = bpy.context.active_object
    obj.name = name
    obj.scale = size
    bpy.ops.object.transform_apply(scale=True)
    if bevel > 0:
        mod = obj.modifiers.new(name="Bevel", type="BEVEL")
        mod.width = bevel
        mod.segments = 2
    obj.data.materials.append(mat)
    obj.parent = parent
    return obj


def add_sloped_leg(parent, name, x_center, y_front, y_back, width, z_front, z_back, mat, bevel=0.016):
    hw = width * 0.5
    verts = [
        (x_center - hw, y_front, 0.0),
        (x_center + hw, y_front, 0.0),
        (x_center + hw, y_back, 0.0),
        (x_center - hw, y_back, 0.0),
        (x_center - hw, y_front, z_front),
        (x_center + hw, y_front, z_front),
        (x_center + hw, y_back, z_back),
        (x_center - hw, y_back, z_back),
    ]
    faces = [
        (0, 3, 2, 1),
        (4, 5, 6, 7),
        (0, 1, 5, 4),
        (2, 3, 7, 6),
        (0, 4, 7, 3),
        (1, 2, 6, 5),
    ]
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    if bevel > 0:
        mod = obj.modifiers.new(name="Bevel", type="BEVEL")
        mod.width = bevel
        mod.segments = 2
    obj.data.materials.append(mat)
    obj.parent = parent
    return obj


def add_sloped_hull(
    parent, name, bot_w, top_w, y_bot_front, y_bot_back, y_top_front, y_top_back, z_bot, z_top, mat, bevel=0.022
):
    """Armored hull tier with independent front and rear downslopes (matching vanilla combinators)."""
    bw = bot_w * 0.5
    tw = top_w * 0.5
    verts = [
        (-bw, y_bot_front, z_bot),
        (bw, y_bot_front, z_bot),
        (bw, y_bot_back, z_bot),
        (-bw, y_bot_back, z_bot),
        (-tw, y_top_front, z_top),
        (tw, y_top_front, z_top),
        (tw, y_top_back, z_top),
        (-tw, y_top_back, z_top),
    ]
    faces = [
        (0, 3, 2, 1),
        (4, 5, 6, 7),
        (0, 1, 5, 4),
        (2, 3, 7, 6),
        (0, 4, 7, 3),
        (1, 2, 6, 5),
    ]
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    if bevel > 0:
        mod = obj.modifiers.new(name="Bevel", type="BEVEL")
        mod.width = bevel
        mod.segments = 2
    obj.data.materials.append(mat)
    obj.parent = parent
    return obj


def add_cylinder(parent, name, radius, depth, location, mat, vertices=20, rotation=(0, 0, 0)):
    bpy.ops.mesh.primitive_cylinder_add(
        vertices=vertices, radius=radius, depth=depth, location=location, rotation=rotation
    )
    obj = bpy.context.active_object
    obj.name = name
    obj.data.materials.append(mat)
    obj.parent = parent
    return obj


def add_sphere(parent, name, radius, location, mat, segments=10, rings=6):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=segments, ring_count=rings, radius=radius, location=location)
    obj = bpy.context.active_object
    obj.name = name
    obj.data.materials.append(mat)
    obj.parent = parent
    return obj


def add_cable(parent, name, points, radius, mat):
    curve_data = bpy.data.curves.new(name=name, type="CURVE")
    curve_data.dimensions = "3D"
    curve_data.bevel_depth = radius
    curve_data.bevel_resolution = 4
    spline = curve_data.splines.new("NURBS")
    spline.points.add(len(points) - 1)
    for i, (x, y, z) in enumerate(points):
        spline.points[i].co = (x, y, z, 1.0)
    spline.use_endpoint_u = True
    spline.order_u = min(4, len(points))
    curve_obj = bpy.data.objects.new(name, curve_data)
    bpy.context.scene.collection.objects.link(curve_obj)
    curve_obj.data.materials.append(mat)
    curve_obj.parent = parent
    return curve_obj


def add_corrugated_brass_hose(parent, name, points, radius, mat_brass, mat_iron, num_ribs=10):
    """Flexible ribbed brass conduit hose with dark-iron end sockets (matching Selector/Arithmetic hoses)."""
    add_cable(parent, name, points, radius, mat_brass)
    # Place iron mounting flanges at both ends
    for end_idx, pt in ((0, points[0]), (1, points[-1])):
        add_cylinder(
            parent, f"{name}_Socket_{end_idx}", radius=radius * 1.45, depth=0.055,
            location=pt, mat=mat_iron, vertices=12, rotation=(0.0, math.pi / 2.0, 0.0),
        )
    # Sample quadratic curve roughly along 3-point control arc for corrugated ribs
    p0, p1, p2 = points[0], points[1], points[2]
    for i in range(1, num_ribs):
        t = i / num_ribs
        mt = 1.0 - t
        px = mt * mt * p0[0] + 2 * mt * t * p1[0] + t * t * p2[0]
        py = mt * mt * p0[1] + 2 * mt * t * p1[1] + t * t * p2[1]
        pz = mt * mt * p0[2] + 2 * mt * t * p1[2] + t * t * p2[2]
        # Tangent vector for rib orientation
        tx = 2 * mt * (p1[0] - p0[0]) + 2 * t * (p2[0] - p1[0])
        ty = 2 * mt * (p1[1] - p0[1]) + 2 * t * (p2[1] - p1[1])
        tz = 2 * mt * (p1[2] - p0[2]) + 2 * t * (p2[2] - p1[2])
        yaw = math.atan2(ty, tx)
        horiz = math.hypot(tx, ty)
        pitch = math.atan2(tz, horiz)
        add_cylinder(
            parent, f"{name}_Rib_{i}", radius=radius * 1.24, depth=0.022,
            location=(px, py, pz), mat=mat_brass, vertices=12,
            rotation=(0.0, math.pi / 2.0 - pitch, yaw),
        )


def add_ceramic_terminal_post(parent, name_prefix, loc, ring_mat, mat_iron, mat_ceramic, mat_steel, rot_xyz=(0, 0, 0)):
    post_root = bpy.data.objects.new(f"{name_prefix}_Root", None)
    bpy.context.scene.collection.objects.link(post_root)
    post_root.location = loc
    post_root.rotation_euler = Euler(rot_xyz, "XYZ")
    post_root.parent = parent

    add_cylinder(post_root, f"{name_prefix}_Base", 0.088, 0.068, (0, 0, 0.034), mat_iron, vertices=16)
    add_cylinder(post_root, f"{name_prefix}_RingBot", 0.094, 0.040, (0, 0, 0.080), ring_mat, vertices=16)
    for r_idx, rz in enumerate((0.122, 0.168, 0.214)):
        add_cylinder(post_root, f"{name_prefix}_Rib_{r_idx}", 0.076, 0.028, (0, 0, rz), mat_ceramic, vertices=16)
        add_cylinder(post_root, f"{name_prefix}_Neck_{r_idx}", 0.052, 0.024, (0, 0, rz + 0.022), mat_ceramic, vertices=16)
    add_cylinder(post_root, f"{name_prefix}_RingTop", 0.072, 0.040, (0, 0, 0.260), ring_mat, vertices=16)
    add_cylinder(post_root, f"{name_prefix}_Tip", 0.034, 0.062, (0, 0, 0.304), mat_steel, vertices=14)
    return post_root


def build_stepping_relay_side(parent, mat_iron, mat_steel, mat_brass, mat_copper, mat_phenolic):
    """Stage 2: Side-protruding C.P. Clare stepping relay jutting out the +X flank under the flat top deck."""
    relay = bpy.data.objects.new("SteppingRelaySide", None)
    bpy.context.scene.collection.objects.link(relay)
    # Mounted cleanly on the +X side flank, centered at Y=0.02, Z=0.31 (right under the flat top crown!)
    relay.location = (0.48, 0.02, 0.31)
    relay.scale = (1.18, 1.24, 1.24)
    relay.parent = parent

    # Circular dark-iron mounting flange bolted to the flank
    add_cylinder(
        relay, "RelayMountFlange", radius=0.19, depth=0.05, location=(-0.01, 0.0, 0.0),
        mat=mat_iron, vertices=24, rotation=(0.0, math.pi / 2.0, 0.0),
    )

    # Dark blue-black phenolic semicircle insulator ring + weathered-brass semicircular arch
    num_arc_segs = 11
    for i in range(num_arc_segs):
        t = i / (num_arc_segs - 1)
        ang = math.radians(-15.0 + t * 210.0)  # Upper semicircle from front (-Y) over top (+Z) to rear (+Y)
        cy = math.cos(ang) * 0.195
        cz = math.sin(ang) * 0.195
        # Phenolic insulator segment
        add_box(
            relay, f"PhenolicArc_{i}", (0.042, 0.068, 0.042), (0.022, cy, cz),
            mat_phenolic, bevel=0.004, rotation=(ang, 0.0, 0.0),
        )
        # Weathered-brass arch segment sitting proud outside the phenolic ring
        by = math.cos(ang) * 0.190
        bz = math.sin(ang) * 0.190
        add_box(
            relay, f"BrassArch_{i}", (0.036, 0.065, 0.045), (0.048, by, bz),
            mat_brass, bevel=0.005, rotation=(ang, 0.0, 0.0),
        )

    # 9 bold radiating copper contact tabs fanning outward from the semicircular arch
    num_tabs = 9
    for i in range(num_tabs):
        t = i / (num_tabs - 1)
        ang = math.radians(-5.0 + t * 190.0)
        ty = math.cos(ang) * 0.245
        tz = math.sin(ang) * 0.245
        add_box(
            relay, f"CopperTab_{i}", (0.028, 0.095, 0.030), (0.034, ty, tz),
            mat_copper, bevel=0.004, rotation=(ang, 0.0, 0.0),
        )

    # Large toothed steel ratchet wheel protruding cleanly at the center
    add_cylinder(
        relay, "RatchetCore", radius=0.125, depth=0.055, location=(0.055, 0.0, 0.0),
        mat=mat_steel, vertices=24, rotation=(0.0, math.pi / 2.0, 0.0),
    )
    num_teeth = 12
    for t in range(num_teeth):
        ang = t * (2.0 * math.pi / num_teeth)
        gy = math.cos(ang) * 0.132
        gz = math.sin(ang) * 0.132
        add_box(
            relay, f"RatchetTooth_{t}", (0.048, 0.034, 0.034), (0.055, gy, gz),
            mat_steel, bevel=0.004, rotation=(ang, 0.0, 0.0),
        )
    # Brass central axle hub & nut
    add_cylinder(
        relay, "RatchetHub", radius=0.055, depth=0.085, location=(0.072, 0.0, 0.0),
        mat=mat_brass, vertices=16, rotation=(0.0, math.pi / 2.0, 0.0),
    )

    # Weathered-brass pawl / wiper linkage arm under the ratchet gear
    add_box(
        relay, "PawlArm", (0.032, 0.22, 0.042), (0.088, -0.09, -0.06),
        mat_brass, bevel=0.006, rotation=(math.radians(30.0), 0.0, 0.0),
    )
    add_cylinder(
        relay, "PawlPivot", radius=0.038, depth=0.065, location=(0.082, -0.18, -0.11),
        mat=mat_steel, vertices=14, rotation=(0.0, math.pi / 2.0, 0.0),
    )

    return relay


def add_beveled_screen_frame(parent, name, outer_w, outer_l, crest_w, crest_l, inner_w, inner_l, z_bot, z_crest, z_floor, mat, bevel=0.008):
    """True 3D double-chamfered Wube screen bezel:
    - Outer 45-deg chamfered skirt (catches bright top-left highlight & dark bottom-right shadow)
    - Flat top rim crest
    - Inner 45-deg beveled cavity walls sloping down into the pitch-black bulb floor (casts dark top-left inner shadow
      and catches crisp secondary bottom-right bevel glint — matching vanilla Arithmetic/Decider/Selector 1:1!)
    """
    ow, ol = outer_w * 0.5, outer_l * 0.5
    cw, cl = crest_w * 0.5, crest_l * 0.5
    ciw, cil = (crest_w - 0.056) * 0.5, (crest_l - 0.062) * 0.5
    iw, il = inner_w * 0.5, inner_l * 0.5

    # Ring 0 (outer base), Ring 1 (outer top crest), Ring 2 (inner top crest), Ring 3 (inner cavity floor)
    verts = [
        # 0..3: outer base
        (-ow, -ol, z_bot), (ow, -ol, z_bot), (ow, ol, z_bot), (-ow, ol, z_bot),
        # 4..7: outer top crest
        (-cw, -cl, z_crest), (cw, -cl, z_crest), (cw, cl, z_crest), (-cw, cl, z_crest),
        # 8..11: inner top crest
        (-ciw, -cil, z_crest), (ciw, -cil, z_crest), (ciw, cil, z_crest), (-ciw, cil, z_crest),
        # 12..15: inner sloped bevel base at cavity floor
        (-iw, -il, z_floor), (iw, -il, z_floor), (iw, il, z_floor), (-iw, il, z_floor),
    ]
    faces = []
    for k in range(4):
        kn = (k + 1) % 4
        # Outer chamfer slope
        faces.append((k, kn, 4 + kn, 4 + k))
        # Flat top crest ring
        faces.append((4 + k, 4 + kn, 8 + kn, 8 + k))
        # Inner 45-deg bevel wall sloping down into dark screen cavity
        faces.append((8 + k, 8 + kn, 12 + kn, 12 + k))
        # Underside closure
        faces.append((12 + k, 12 + kn, kn, k))

    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(verts, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    if bevel > 0:
        mod = obj.modifiers.new(name="Bevel", type="BEVEL")
        mod.width = bevel
        mod.segments = 2
    obj.data.materials.append(mat)
    obj.parent = parent
    return obj


def build_display_assembly(parent, mat_bezel, mat_cavity, mat_bulb_off, include_icon_glyph=False):
    """1:1 Wube 30x22 HR px 7x5 recessed dot-matrix display:
    - Double-chamfered outer & inner 45-deg beveled steel bezel with 4 dark recessed corner screw holes
    - Zero-specular pitch-black (luma ~4) recessed egg-crate waffle grid
    - 35 glossy dark smoked-glass bulbs (pitch-black shadow side + single crisp upper-left specular pinpoint)
    """
    disp_root = bpy.data.objects.new("DisplayAssembly", None)
    bpy.context.scene.collection.objects.link(disp_root)
    disp_root.location = SCREEN_LOCAL_POS
    disp_root.parent = parent

    # Zero-glare pitch-black cavity floor
    add_box(disp_root, "DisplayBackplate", (0.48, 0.50, 0.024), (0.0, 0.0, 0.008), mat_cavity, bevel=0.0)

    # True double-beveled outer & inner 45-deg sloped steel frame (matches vanilla combinators 1:1!)
    add_beveled_screen_frame(
        disp_root, "DisplayBeveledFrame",
        outer_w=0.63, outer_l=0.65,
        crest_w=0.57, crest_l=0.59,
        inner_w=0.455, inner_l=0.475,
        z_bot=-0.014, z_crest=0.064, z_floor=0.014,
        mat=mat_bezel, bevel=0.007,
    )

    # Four dark recessed corner screw sockets + tiny steel pin heads (matching vanilla's dark corner rivets!)
    for rx in (-0.254, 0.254):
        for ry in (-0.264, 0.264):
            add_cylinder(disp_root, f"RivetSocket_{rx}_{ry}", 0.020, 0.020, (rx, ry, 0.060), mat_cavity, vertices=10)
            add_cylinder(disp_root, f"RivetPin_{rx}_{ry}", 0.011, 0.024, (rx, ry, 0.062), mat_bezel, vertices=8)

    # Pitch-black egg-crate / waffle divider ribs separating every bulb cell so shadows hit true luma ~3-4!
    for c_div in range(6):
        dx = -0.15625 + c_div * 0.0625
        add_box(disp_root, f"GridV_{c_div}", (0.013, 0.46, 0.022), (dx, 0.0, 0.020), mat_cavity, bevel=0.0)
    for r_div in range(4):
        dy = 0.1326 - r_div * 0.0884
        add_box(disp_root, f"GridH_{r_div}", (0.45, 0.016, 0.022), (0.0, dy, 0.020), mat_cavity, bevel=0.0)

    staircase_cells = {
        (0, 4), (1, 4),
        (1, 3), (2, 3),
        (2, 2), (3, 2),
        (3, 1), (4, 1),
        (4, 0), (5, 0), (6, 0),
    }
    mat_bulb_lit = (
        make_emissive_material("IconBulbCyan", (0.18, 0.92, 1.0), strength=5.0)
        if include_icon_glyph
        else None
    )

    # 7x5 dark smoked-glass bulbs seated proud enough to catch a crisp 1-2 px upper-left sun glint (luma p90 ~ 70!)
    for row in range(5):
        for col in range(7):
            bx = -0.1875 + col * 0.0625
            by = 0.1768 - row * 0.0884
            lit = include_icon_glyph and ((col, row) in staircase_cells)
            bmat = mat_bulb_lit if lit else mat_bulb_off
            add_sphere(disp_root, f"Bulb_{col}_{row}", radius=0.024, location=(bx, by, 0.028), mat=bmat, segments=14, rings=10)

    return disp_root


def build_sequencer_rig(include_icon_glyph=False, fast_ao=True):
    """Full Step Sequencer rig: Stage 1 Base Shell + Stage 2 Side Stepping Relay + Stage 3 4+4 Shoulder LEDs."""
    root = bpy.data.objects.new("StepSequencerRoot", None)
    bpy.context.scene.collection.objects.link(root)

    ao_samples = 2 if fast_ao else 8

    mat_iron = make_weathered_metal_material(
        "CastIron", (0.036, 0.034, 0.033), rust_color=(0.22, 0.058, 0.015),
        rust_amount=0.52, dirt_amount=0.60, soot_amount=0.68, edge_wear=0.74,
        metallic=0.76, roughness=0.56, specular=0.24, bump_strength=0.38, ao_samples=ao_samples,
    )
    mat_gunmetal = make_weathered_metal_material(
        "Gunmetal", (0.062, 0.059, 0.056), rust_color=(0.24, 0.065, 0.018),
        rust_amount=0.56, dirt_amount=0.54, soot_amount=0.62, edge_wear=0.86,
        metallic=0.82, roughness=0.46, specular=0.26, bump_strength=0.36, ao_samples=ao_samples,
    )
    mat_steel = make_weathered_metal_material(
        "SteelStrap", (0.24, 0.22, 0.20), rust_color=(0.26, 0.075, 0.022),
        rust_amount=0.50, dirt_amount=0.42, soot_amount=0.50, edge_wear=0.90,
        metallic=0.88, roughness=0.38, specular=0.36, bump_strength=0.24, ao_samples=ao_samples,
    )
    mat_bezel = make_weathered_metal_material(
        "ScreenBezelSteel", (0.50, 0.48, 0.45), rust_color=(0.26, 0.085, 0.028),
        edge_color=(0.84, 0.82, 0.78),
        rust_amount=0.28, dirt_amount=0.20, soot_amount=0.34, edge_wear=0.92,
        metallic=0.88, roughness=0.32, specular=0.46, bump_strength=0.18, ao_samples=ao_samples,
    )
    # Zero-specular pitch-black recessed screen & vent cavity (never reflects ambient sky -> true luma ~3-4!)
    mat_cavity = make_solid_material("ScreenCavityBlack", (0.002, 0.002, 0.003), metallic=0.0, roughness=0.96, specular=0.0)
    mat_brass = make_weathered_metal_material(
        "WeatheredBrass", (0.66, 0.46, 0.14), rust_amount=0.28, dirt_amount=0.34, soot_amount=0.40, edge_wear=0.56,
        metallic=0.90, roughness=0.34, specular=0.42, bump_strength=0.18, ao_samples=ao_samples,
    )
    mat_copper = make_weathered_metal_material(
        "CopperTab", (0.72, 0.28, 0.10), rust_amount=0.26, dirt_amount=0.28, soot_amount=0.36, edge_wear=0.50,
        metallic=0.90, roughness=0.32, specular=0.42, bump_strength=0.16, ao_samples=ao_samples,
    )
    mat_phenolic = make_solid_material("PhenolicArc", (0.022, 0.038, 0.075), metallic=0.08, roughness=0.50, specular=0.18)
    mat_ceramic = make_weathered_insulator_material(
        "WhiteCeramic", (0.70, 0.68, 0.63), dirt_color=(0.08, 0.06, 0.045),
        roughness=0.36, specular=0.26, dirt_strength=0.50, bump_strength=0.08, ao_samples=ao_samples,
    )
    mat_red = make_weathered_insulator_material(
        "WireRed", (0.35, 0.018, 0.012), dirt_color=(0.022, 0.005, 0.004),
        roughness=0.48, specular=0.18, dirt_strength=0.64, bump_strength=0.14, ao_samples=ao_samples,
    )
    mat_green = make_weathered_insulator_material(
        "WireGreen", (0.015, 0.20, 0.022), dirt_color=(0.005, 0.020, 0.006),
        roughness=0.48, specular=0.18, dirt_strength=0.64, bump_strength=0.14, ao_samples=ao_samples,
    )
    # Dark smoked-glass off-bulb tuned to match vanilla screen interior (min~4, med~30, p90~72!)
    mat_bulb_off = make_solid_material("BulbOff", (0.030, 0.033, 0.038), metallic=0.18, roughness=0.24, specular=0.92)
    mat_led_off = make_solid_material("LedDomeOff", (0.055, 0.045, 0.032), metallic=0.08, roughness=0.16, specular=0.55)

    # 1. Vanilla-calibrated independent downward-sloped input legs (South end: Y in [-0.88, -0.40])
    # Meets the front hull downslope smoothly at Z=0.38 while leaving a crisp open central U-channel!
    add_sloped_leg(
        root, "InputLegLeft", x_center=-0.295, y_front=-0.88, y_back=-0.40,
        width=0.33, z_front=0.17, z_back=0.38, mat=mat_gunmetal, bevel=0.018,
    )
    add_sloped_leg(
        root, "InputLegRight", x_center=0.295, y_front=-0.88, y_back=-0.40,
        width=0.33, z_front=0.17, z_back=0.38, mat=mat_gunmetal, bevel=0.018,
    )
    # Bolted front foot flanges + twin brass/copper coolant pipes bridging the central leg bay
    for sx in (-0.295, 0.295):
        add_box(root, f"LegToeFlange_{sx}", (0.35, 0.08, 0.060), (sx, -0.87, 0.030), mat_iron, bevel=0.008)
        for bx in (-0.11, 0.11):
            add_cylinder(root, f"ToeBolt_{sx}_{bx}", 0.019, 0.026, (sx + bx, -0.87, 0.068), mat_steel, vertices=6)
    add_box(root, "LegCrossBrace", (0.30, 0.22, 0.18), (0.0, -0.46, 0.09), mat_iron, bevel=0.012)
    for pz in (0.14, 0.21):
        add_cylinder(
            root, f"LegBayPipe_{pz}", radius=0.022, depth=0.34, location=(0.0, -0.56, pz),
            mat=mat_copper, vertices=12, rotation=(0.0, math.pi / 2.0, 0.0),
        )
    add_box(root, "LegBayPipeClamp", (0.06, 0.06, 0.12), (0.0, -0.56, 0.175), mat_iron, bevel=0.005)

    # 2. Full vanilla-scale double-sloped armored main hull (1.0 x 1.68 tile visual envelope!)
    # Lower chassis: solid vertical base spanning from behind the leg gap (-0.50) back to the rear prong deck (+0.74)
    add_sloped_hull(
        root, "LowerHull",
        bot_w=0.98, top_w=0.94,
        y_bot_front=-0.50, y_bot_back=0.74,
        y_top_front=-0.54, y_top_back=0.74,
        z_bot=0.0, z_top=0.36, mat=mat_iron, bevel=0.020,
    )
    # Upper double-sloped glacis: flat horizontal top crown (Y in [-0.42, +0.44], extending clearly past screen on
    # both sides!) with pronounced front downslope leading into the legs (-0.42 -> -0.66) AND pronounced rear
    # downslope leading down to the rear output prongs (+0.44 -> +0.74)!
    add_sloped_hull(
        root, "UpperHull",
        bot_w=0.94, top_w=0.90,
        y_bot_front=-0.66, y_bot_back=0.74,
        y_top_front=-0.42, y_top_back=0.44,
        z_bot=0.32, z_top=0.68, mat=mat_gunmetal, bevel=0.026,
    )

    # Two signature Wube vertical weathered-steel straps running over the flat crown and down BOTH front & rear slopes
    for sx in (-0.21, 0.21):
        strap = add_sloped_hull(
            root, f"SteelStrap_{sx}",
            bot_w=0.082, top_w=0.082,
            y_bot_front=-0.67, y_bot_back=0.75,
            y_top_front=-0.43, y_top_back=0.45,
            z_bot=0.31, z_top=0.692, mat=mat_steel, bevel=0.008,
        )
        strap.location.x = sx
        for ry, rz in ((-0.49, 0.62), (-0.59, 0.46), (0.52, 0.62), (0.65, 0.46)):
            add_cylinder(root, f"StrapBolt_{sx}_{ry}", 0.019, 0.028, (sx, ry, rz), mat_iron, vertices=6)

    # Rear downslope recessed louvered vent grate + corner rivets + circular gauge cap & lower exhaust pipe
    add_box(root, "RearVentPlate", (0.36, 0.25, 0.048), (0.0, 0.60, 0.50), mat_bezel, bevel=0.008, rotation=(-0.86, 0.0, 0.0))
    add_box(root, "RearVentRecess", (0.29, 0.18, 0.040), (0.0, 0.61, 0.506), mat_cavity, bevel=0.002, rotation=(-0.86, 0.0, 0.0))
    for vx in (-0.10, -0.05, 0.0, 0.05, 0.10):
        add_box(root, f"RearSlit_{vx}", (0.020, 0.16, 0.046), (vx, 0.615, 0.510), mat_steel, bevel=0.002, rotation=(-0.86, 0.0, 0.0))
    # Rear lower pressure/oil cap + horizontal rear manifold pipe under crossbar
    add_cylinder(root, "RearAccessCap", 0.068, 0.045, (-0.13, 0.72, 0.24), mat_steel, vertices=14, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_cylinder(root, "RearAccessCapCenter", 0.036, 0.056, (-0.13, 0.725, 0.24), mat_iron, vertices=12, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_cable(root, "RearLowerPipe", [(-0.34, 0.70, 0.12), (-0.20, 0.78, 0.11), (0.20, 0.78, 0.11), (0.34, 0.70, 0.12)], 0.028, mat_steel)
    for px in (-0.16, 0.16):
        add_box(root, f"RearPipeClamp_{px}", (0.045, 0.06, 0.07), (px, 0.76, 0.115), mat_iron, bevel=0.004)

    # Front downslope bolted louver vent grate (between straps, matching vanilla Selector/Arithmetic detail!)
    add_box(root, "FrontPlateFrame", (0.31, 0.20, 0.044), (0.0, -0.535, 0.505), mat_bezel, bevel=0.007, rotation=(0.98, 0.0, 0.0))
    add_box(root, "FrontPlateRecess", (0.25, 0.14, 0.038), (0.0, -0.545, 0.510), mat_cavity, bevel=0.002, rotation=(0.98, 0.0, 0.0))
    for fx in (-0.09, -0.045, 0.0, 0.045, 0.09):
        add_box(root, f"FrontSlitBar_{fx}", (0.017, 0.13, 0.046), (fx, -0.548, 0.512), mat_steel, bevel=0.002, rotation=(0.98, 0.0, 0.0))

    # Dark-iron horizontal armor belt seam + leg cheek armor plates & rivets
    add_box(root, "HullWaistSeam", (0.97, 1.24, 0.032), (0.0, 0.11, 0.335), mat_iron, bevel=0.004)
    for sx in (-0.46, 0.46):
        add_box(root, f"LegCheekPlate_{sx}", (0.025, 0.30, 0.12), (sx, -0.64, 0.14), mat_iron, bevel=0.005)
        for ry in (-0.74, -0.54):
            add_cylinder(root, f"LegCheekBolt_{sx}_{ry}", 0.018, 0.034, (sx, ry, 0.14), mat_steel, vertices=6, rotation=(0.0, math.pi / 2.0, 0.0))

    # Left (-X) Flank Mechanical Plumbing: radiator grate, heavy steel manifold pipe w/ collars, and upper access hatch
    add_box(root, "LeftRadiatorFrame", (0.042, 0.44, 0.16), (-0.485, 0.04, 0.14), mat_steel, bevel=0.006)
    add_box(root, "LeftRadiatorRecess", (0.036, 0.37, 0.105), (-0.495, 0.04, 0.14), mat_cavity, bevel=0.002)
    for ry in (-0.12, -0.06, 0.0, 0.06, 0.12, 0.18):
        add_box(root, f"LeftRadFin_{ry}", (0.044, 0.018, 0.10), (-0.498, ry, 0.14), mat_steel, bevel=0.002)
    add_cable(root, "LeftSkirtPipe", [(-0.46, -0.46, 0.08), (-0.54, -0.34, 0.08), (-0.54, 0.46, 0.08), (-0.46, 0.58, 0.08)], 0.028, mat_steel)
    for py in (-0.28, 0.08, 0.40):
        add_cylinder(root, f"LeftPipeCollar_{py}", 0.038, 0.032, (-0.535, py, 0.08), mat_iron, vertices=12, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_box(root, "LeftAccessHatch", (0.036, 0.28, 0.16), (-0.468, 0.02, 0.44), mat_steel, bevel=0.006)

    # Right (+X) Flank Flanking Details around Stepping Relay: lower manifold pipe, brass solenoid actuator, corner vents
    add_cable(root, "RightSkirtPipe", [(0.45, -0.46, 0.075), (0.525, -0.34, 0.075), (0.525, 0.48, 0.075), (0.45, 0.60, 0.075)], 0.026, mat_steel)
    for py in (-0.30, 0.42):
        add_cylinder(root, f"RightPipeCollar_{py}", 0.036, 0.030, (0.52, py, 0.075), mat_iron, vertices=12, rotation=(math.pi / 2.0, 0.0, 0.0))
    # Compact brass solenoid coil cylinder tucked below the stepping relay pawl pivot (drives the ratchet!)
    add_cylinder(root, "RelaySolenoidCoil", 0.056, 0.15, (0.49, -0.25, 0.155), mat_copper, vertices=16, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_cylinder(root, "RelaySolenoidCapF", 0.064, 0.024, (0.49, -0.33, 0.155), mat_iron, vertices=14, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_cylinder(root, "RelaySolenoidCapB", 0.064, 0.024, (0.49, -0.17, 0.155), mat_iron, vertices=14, rotation=(math.pi / 2.0, 0.0, 0.0))
    # Compact side vent grate behind the stepping relay on the +X rear flank
    add_box(root, "RightRearVentFrame", (0.040, 0.18, 0.15), (0.482, 0.53, 0.22), mat_steel, bevel=0.005)
    add_box(root, "RightRearVentRecess", (0.036, 0.13, 0.10), (0.490, 0.53, 0.22), mat_cavity, bevel=0.002)
    for rz in (0.19, 0.22, 0.25):
        add_box(root, f"RightRearSlit_{rz}", (0.044, 0.125, 0.015), (0.492, 0.53, rz), mat_steel, bevel=0.002)

    # 3. Vanilla-calibrated Ceramic Red/Green Terminal Prongs (aligned with inherited arithmetic-combinator wire points!)
    add_ceramic_terminal_post(
        root, "InRed", (-0.295, -0.71, 0.24), mat_red, mat_iron, mat_ceramic, mat_steel,
        rot_xyz=(math.radians(20.0), math.radians(-10.0), 0.0),
    )
    add_ceramic_terminal_post(
        root, "InGreen", (0.295, -0.71, 0.24), mat_green, mat_iron, mat_ceramic, mat_steel,
        rot_xyz=(math.radians(20.0), math.radians(10.0), 0.0),
    )
    add_ceramic_terminal_post(
        root, "OutRed", (-0.285, 0.69, 0.23), mat_red, mat_iron, mat_ceramic, mat_steel,
        rot_xyz=(math.radians(-14.0), math.radians(-7.0), 0.0),
    )
    add_ceramic_terminal_post(
        root, "OutGreen", (0.285, 0.69, 0.23), mat_green, mat_iron, mat_ceramic, mat_steel,
        rot_xyz=(math.radians(-14.0), math.radians(7.0), 0.0),
    )
    add_box(root, "OutputCrossbar", (0.62, 0.050, 0.050), (0.0, 0.73, 0.43), mat_steel, bevel=0.008)

    # 4. Wube-Style Scattered Multi-Strand Red/Green Wiring Harness + Corrugated Brass Conduit & Clamps
    # Cable entry ferrules (glands) on front glacis (surface: y = -0.66 + (z-0.32)*0.667) and flanks
    for gx, gy, gz, rot in (
        (-0.14, -0.62, 0.38, (0.98, 0.0, 0.0)),
        (0.14, -0.62, 0.38, (0.98, 0.0, 0.0)),
        (-0.06, -0.63, 0.365, (0.98, 0.0, 0.0)),
        (0.06, -0.63, 0.365, (0.98, 0.0, 0.0)),
        (0.47, -0.37, 0.30, (0.0, math.pi / 2.0, 0.0)),
        (0.47, 0.39, 0.43, (0.0, math.pi / 2.0, 0.0)),
        (-0.47, -0.14, 0.44, (0.0, math.pi / 2.0, 0.0)),
    ):
        add_cylinder(root, f"CableGland_{gx}_{gy}_{gz}", 0.036, 0.048, (gx, gy, gz), mat_iron, vertices=10, rotation=rot)

    # Front-left double red harness (sweeping cleanly OUTSIDE the front glacis into the front junction glands!)
    add_cable(
        root, "CableInRed_A",
        [(-0.31, -0.68, 0.31), (-0.49, -0.66, 0.38), (-0.46, -0.60, 0.47), (-0.30, -0.62, 0.45), (-0.14, -0.63, 0.38)],
        0.033, mat_red,
    )
    add_cable(
        root, "CableInRed_B",
        [(-0.26, -0.69, 0.29), (-0.20, -0.73, 0.35), (-0.12, -0.70, 0.39), (-0.06, -0.64, 0.365)],
        0.024, mat_red,
    )
    # Front-right double green harness (sweeping cleanly OUTSIDE the front glacis!)
    add_cable(
        root, "CableInGreen_A",
        [(0.31, -0.68, 0.31), (0.49, -0.66, 0.37), (0.46, -0.60, 0.46), (0.30, -0.62, 0.44), (0.14, -0.63, 0.38)],
        0.033, mat_green,
    )
    add_cable(
        root, "CableInGreen_B",
        [(0.26, -0.69, 0.29), (0.20, -0.73, 0.35), (0.12, -0.70, 0.39), (0.06, -0.64, 0.365)],
        0.024, mat_green,
    )
    # Front-right lower green loop curving cleanly around leg cheek into socket in front of stepping relay
    add_cable(
        root, "CableSideGreenFront",
        [(0.34, -0.70, 0.27), (0.51, -0.66, 0.24), (0.54, -0.49, 0.28), (0.47, -0.37, 0.30)],
        0.027, mat_green,
    )
    # Rear-right green loops arcing cleanly OUTSIDE the rear-right shoulder, BEHIND stepping relay
    add_cable(
        root, "CableOutGreen_A",
        [(0.285, 0.67, 0.32), (0.49, 0.64, 0.43), (0.55, 0.50, 0.48), (0.53, 0.41, 0.44), (0.46, 0.39, 0.43)],
        0.031, mat_green,
    )
    add_cable(
        root, "CableOutGreen_B",
        [(0.26, 0.68, 0.29), (0.38, 0.77, 0.25), (0.52, 0.66, 0.23), (0.47, 0.48, 0.22)],
        0.023, mat_green,
    )
    # Rear-left bold red loops arching cleanly OUTSIDE the -X flank (classic Arithmetic/Decider silhouette!)
    add_cable(
        root, "CableOutRed_A",
        [(-0.285, 0.67, 0.32), (-0.50, 0.58, 0.52), (-0.55, 0.32, 0.61), (-0.52, 0.04, 0.52), (-0.46, -0.14, 0.44)],
        0.033, mat_red,
    )
    add_cable(
        root, "CableOutRed_B",
        [(-0.26, 0.67, 0.30), (-0.48, 0.62, 0.38), (-0.54, 0.40, 0.37), (-0.47, 0.20, 0.34)],
        0.024, mat_red,
    )
    # Rear crossbar bridge jumpers behind the rear vent deck
    add_cable(
        root, "CableRearRed",
        [(-0.26, 0.67, 0.31), (-0.17, 0.75, 0.37), (-0.06, 0.71, 0.39), (-0.08, 0.61, 0.40)],
        0.022, mat_red,
    )
    add_cable(
        root, "CableRearGreen",
        [(0.26, 0.67, 0.31), (0.17, 0.75, 0.36), (0.06, 0.71, 0.38), (0.08, 0.61, 0.40)],
        0.022, mat_green,
    )
    # Corrugated ribbed brass conduit snaking along the left (-X) flank with iron end sockets
    add_corrugated_brass_hose(
        root, "BrassConduitHose",
        [(-0.46, 0.34, 0.22), (-0.58, 0.00, 0.25), (-0.46, -0.34, 0.22)],
        0.040, mat_brass, mat_iron, num_ribs=10,
    )
    # Steel cable-clamp collars pinning the side harnesses cleanly to the hull
    for cx, cy, cz in ((-0.52, 0.30, 0.56), (-0.44, -0.60, 0.43), (0.44, -0.60, 0.42), (0.52, 0.50, 0.46)):
        add_box(root, f"CableClamp_{cx}_{cy}", (0.055, 0.042, 0.055), (cx, cy, cz), mat_steel, bevel=0.004)

    # 5. Stage 2: Side-Protruding C.P. Clare Stepping Relay on +X flank just under the flat top deck!
    build_stepping_relay_side(root, mat_iron, mat_steel, mat_brass, mat_copper, mat_phenolic)

    # 6. Stage 3: 4+4 Top-Shoulder Domed Indicator LEDs mounted on bolted steel indicator bars!
    for sx in (-0.385, 0.385):
        add_box(root, f"LedBarPlate_{sx}", (0.105, 0.74, 0.022), (sx, 0.005, 0.680), mat_iron, bevel=0.005)
    mat_icon_led = make_emissive_material("IconLedGreen", (0.15, 1.0, 0.32), strength=5.0) if include_icon_glyph else None
    for idx, (lx, ly, lz) in enumerate(LED_LOCAL_POSITIONS):
        add_cylinder(root, f"LedBezel_{idx}", 0.044, 0.032, (lx, ly, lz - 0.004), mat_steel, vertices=14)
        lens_mat = mat_icon_led if (include_icon_glyph and idx == 0) else mat_led_off
        add_sphere(root, f"LedDome_{idx}", 0.031, (lx, ly, lz + 0.014), lens_mat)

    # 7. Centered Flat Horizontal Wube 7x5 Recessed LED Bulb Matrix Display
    disp = build_display_assembly(root, mat_bezel, mat_cavity, mat_bulb_off, include_icon_glyph=include_icon_glyph)
    return root, disp


def setup_scene_camera_and_lights(
    ortho_scale=ORTHO_SCALE, res_x=FRAME_SIZE, res_y=FRAME_SIZE, square_tiles=True, samples=24
):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = False
    scene.cycles.sample_clamp_direct = 6.0
    scene.cycles.sample_clamp_indirect = 2.5
    scene.cycles.max_bounces = 3
    scene.cycles.diffuse_bounces = 2
    scene.cycles.glossy_bounces = 1
    scene.render.film_transparent = True
    scene.render.resolution_x = res_x
    scene.render.resolution_y = res_y
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGBA"
    scene.render.pixel_aspect_x = 1.0
    scene.render.pixel_aspect_y = 1.0

    scene.view_settings.view_transform = "Standard"
    scene.view_settings.look = "None"
    scene.view_settings.exposure = 0.15

    # Low, moody dark-neutral ambient world (eliminates milky grey shadow floor so crevices & screen cavity hit luma ~4-14!)
    world = bpy.data.worlds.new("FactorioWorld")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.065, 0.062, 0.058, 1.0)
        bg.inputs["Strength"].default_value = 0.45

    # True overhead-upper-left directional Wube key sun (avoiding flat front-flash so right flanks, under-cables,
    # and lower slopes drop into deep dramatic Wube shadows: p05~12, p25~36, med~62, p95~152!)
    sun_data = bpy.data.lights.new(name="KeySun", type="SUN")
    sun_data.energy = 6.8
    sun_data.color = (1.0, 0.96, 0.90)
    sun_data.angle = math.radians(4.2)
    sun_obj = bpy.data.objects.new(name="KeySun", object_data=sun_data)
    scene.collection.objects.link(sun_obj)
    sun_obj.rotation_euler = Euler((math.radians(2.0), math.radians(-44.0), math.radians(8.0)), "XYZ")

    # Restrained warm fill bounce (keeps shadows readable at luma ~15-35 without washing out contrast!)
    fill_data = bpy.data.lights.new(name="FillLight", type="SUN")
    fill_data.energy = 0.28
    fill_data.color = (0.96, 0.92, 0.86)
    fill_data.cycles.cast_shadow = False
    fill_obj = bpy.data.objects.new(name="FillLight", object_data=fill_data)
    scene.collection.objects.link(fill_obj)
    fill_obj.rotation_euler = Euler((math.radians(48.0), math.radians(38.0), 0.0), "XYZ")

    cam_data = bpy.data.cameras.new(name="OrthoCam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = ortho_scale
    cam_obj = bpy.data.objects.new(name="OrthoCam", object_data=cam_data)
    scene.collection.objects.link(cam_obj)
    dist = 10.0
    cam_obj.location = (0.0, -dist, dist)
    cam_obj.rotation_euler = Euler((math.radians(45.0), 0.0, 0.0), "XYZ")
    scene.camera = cam_obj
    return cam_obj


def set_orientation(root, disp, rot_z):
    root.rotation_euler = Euler((0.0, 0.0, rot_z), "XYZ")
    disp.rotation_euler = Euler((0.0, 0.0, -rot_z), "XYZ")


def normalize_shadow_image(img):
    rgba = img.convert("RGBA")
    px = rgba.load()
    w, h = rgba.size
    for y in range(h):
        for x in range(w):
            _, _, _, a = px[x, y]
            if a > 22:
                px[x, y] = (0, 0, 0, min(255, int(a * 2.4)))
            else:
                px[x, y] = (0, 0, 0, 0)
    return rgba


# Crisp 3x5 dot-matrix digit font (two digits + 1 col gap = EXACTLY Wube's 7x5 combinator bulb grid!)
DIGIT_3X5 = {
    "0": ["111", "101", "101", "101", "111"],
    "1": ["010", "110", "010", "010", "111"],
    "2": ["111", "001", "111", "100", "111"],
    "3": ["111", "001", "111", "001", "111"],
    "4": ["101", "101", "111", "001", "001"],
    "5": ["111", "100", "111", "001", "111"],
    "6": ["111", "100", "111", "101", "111"],
    "7": ["111", "001", "001", "010", "010"],
    "8": ["111", "101", "111", "101", "111"],
    "9": ["111", "101", "111", "001", "111"],
}

STAIRCASE_7X5 = [
    "0000111",
    "0001100",
    "0011000",
    "0110000",
    "1100000",
]


def draw_7x5_bulb_frame(grid_rows, core_rgb, halo_rgb):
    fw, fh = 30, 22
    glow = Image.new("RGBA", (fw, fh), (0, 0, 0, 0))
    bulbs = Image.new("RGBA", (fw, fh), (0, 0, 0, 0))
    dg = ImageDraw.Draw(glow)
    db = ImageDraw.Draw(bulbs)

    for row in range(5):
        row_str = grid_rows[row]
        for col in range(7):
            if row_str[col] == "1":
                cx = 1 + col * 4 + 1.5
                cy = 1 + row * 4 + 1.5
                dg.ellipse((cx - 2.3, cy - 2.3, cx + 2.3, cy + 2.3), fill=(*halo_rgb, 185))
                db.ellipse((cx - 1.4, cy - 1.4, cx + 1.4, cy + 1.4), fill=(*core_rgb, 255))
                db.point((int(cx), int(cy)), fill=(255, 255, 255, 255))

    glow = glow.filter(ImageFilter.GaussianBlur(radius=1.0))
    return Image.alpha_composite(glow, bulbs)


def generate_screen_atlas(out_path):
    fw, fh = 30, 22
    atlas = Image.new("RGBA", (fw * 33, fh), (0, 0, 0, 0))
    atlas.paste(draw_7x5_bulb_frame(STAIRCASE_7X5, core_rgb=(175, 240, 255), halo_rgb=(45, 190, 220)), (0, 0))
    for step in range(1, 33):
        text = f"{step:02d}"
        d_left, d_right = DIGIT_3X5[text[0]], DIGIT_3X5[text[1]]
        grid = [d_left[r] + "0" + d_right[r] for r in range(5)]
        atlas.paste(draw_7x5_bulb_frame(grid, core_rgb=(190, 248, 255), halo_rgb=(35, 215, 255)), (step * fw, 0))
    atlas.save(out_path)


def generate_led_sprite(out_path):
    size = 12
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    cx = (size - 1) / 2.0
    cy = (size - 1) / 2.0
    pixels = img.load()
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - cx, y - cy) / (size / 2.0)
            if d < 1.0:
                alpha = 255 if d < 0.38 else int(255 * ((1.0 - d) / 0.62) ** 1.7)
                pixels[x, y] = (255, 255, 255, max(0, min(255, alpha)))
    img.save(out_path)


def render_4way_sheets(entity_out, shadow_out, samples=64, fast_ao=False):
    os.makedirs(TMP_DIR, exist_ok=True)
    clear_scene()
    root, disp = build_sequencer_rig(include_icon_glyph=False, fast_ao=fast_ao)
    setup_scene_camera_and_lights(ortho_scale=ORTHO_SCALE, res_x=FRAME_SIZE, res_y=FRAME_SIZE, square_tiles=True, samples=samples)

    rotations = [("N", 0.0), ("E", -math.pi / 2.0), ("S", math.pi), ("W", math.pi / 2.0)]

    sheet = Image.new("RGBA", (FRAME_SIZE * 4, FRAME_SIZE), (0, 0, 0, 0))
    for idx, (label, rot_z) in enumerate(rotations):
        set_orientation(root, disp, rot_z)
        out_path = os.path.join(TMP_DIR, f"entity_{label}.png")
        bpy.context.scene.render.filepath = out_path
        bpy.ops.render.render(write_still=True)
        sheet.paste(Image.open(out_path).convert("RGBA"), (idx * FRAME_SIZE, 0))
    sheet.save(entity_out)

    bpy.ops.mesh.primitive_plane_add(size=10.0, location=(0.0, 0.0, 0.0))
    ground = bpy.context.active_object
    ground.name = "ShadowCatcher"
    ground.is_shadow_catcher = True
    for obj in bpy.context.scene.objects:
        if obj.type in ("MESH", "CURVE") and obj != ground:
            obj.visible_camera = False

    shadow_sheet = Image.new("RGBA", (FRAME_SIZE * 4, FRAME_SIZE), (0, 0, 0, 0))
    for idx, (label, rot_z) in enumerate(rotations):
        set_orientation(root, disp, rot_z)
        out_path = os.path.join(TMP_DIR, f"shadow_{label}.png")
        bpy.context.scene.render.filepath = out_path
        bpy.ops.render.render(write_still=True)
        shadow_sheet.paste(normalize_shadow_image(Image.open(out_path)), (idx * FRAME_SIZE, 0))
    shadow_sheet.save(shadow_out)


def render_inventory_icon(icon_out, icon_64_preview_out=None, samples=64, fast_ao=False):
    """Bold East-facing 4-mipmap inventory/crafting icon matching vanilla combinator icons."""
    os.makedirs(TMP_DIR, exist_ok=True)
    clear_scene()
    root, disp = build_sequencer_rig(include_icon_glyph=True, fast_ao=fast_ao)
    set_orientation(root, disp, -math.pi / 2.0)
    cam = setup_scene_camera_and_lights(ortho_scale=2.05, res_x=256, res_y=256, square_tiles=False, samples=samples)
    cam.location = (0.02, -10.0, 10.38)

    raw_path = os.path.join(TMP_DIR, "icon_256.png")
    bpy.context.scene.render.filepath = raw_path
    bpy.ops.render.render(write_still=True)

    base = Image.open(raw_path).convert("RGBA")
    if icon_64_preview_out:
        base.resize((64, 64), Image.LANCZOS).save(icon_64_preview_out)

    strip = Image.new("RGBA", (64 + 32 + 16 + 8, 64), (0, 0, 0, 0))
    x_cur = 0
    for sz in (64, 32, 16, 8):
        strip.paste(base.resize((sz, sz), Image.LANCZOS), (x_cur, 0))
        x_cur += sz
    strip.save(icon_out)


def print_projected_offsets():
    rotations = [
        ("north", 0.0),
        ("east", -math.pi / 2.0),
        ("south", math.pi),
        ("west", math.pi / 2.0),
    ]
    print("=== PROJECTED FACTORIO TILE OFFSETS (with sprite shift_y = +0.1875 tiles / util.by_pixel(0, 6)) ===")
    inv_sqrt2 = 1.0 / math.sqrt(2.0)
    for name, rot_z in rotations:
        c, s = math.cos(rot_z), math.sin(rot_z)

        def proj(pt):
            x, y, z = pt
            rx = x * c - y * s
            ry = x * s + y * c
            return (round(rx, 4), round((-ry - z) * inv_sqrt2 + SPRITE_SHIFT_TILES_Y, 4))

        scr = proj((SCREEN_LOCAL_POS[0], SCREEN_LOCAL_POS[1], SCREEN_LOCAL_POS[2] + 0.034))
        leds = [proj((p[0], p[1], p[2] + 0.014)) for p in LED_LOCAL_POSITIONS]
        print(f"DIR {name}: screen={scr} leds={leds}")


def render_previews():
    """Fast Stage 2+3 preview (~40s, does NOT touch graphics/)."""
    os.makedirs(PREVIEW_DIR, exist_ok=True)

    render_4way_sheets(
        os.path.join(PREVIEW_DIR, "stage23_entity_sheet.png"),
        os.path.join(PREVIEW_DIR, "stage23_shadow_sheet.png"),
        samples=24,
        fast_ao=True,
    )
    render_inventory_icon(
        os.path.join(PREVIEW_DIR, "stage23_icon_mipstrip.png"),
        icon_64_preview_out=os.path.join(PREVIEW_DIR, "stage23_icon_64.png"),
        samples=24,
        fast_ao=True,
    )

    clear_scene()
    root, disp = build_sequencer_rig(include_icon_glyph=True, fast_ao=True)
    cam = setup_scene_camera_and_lights(ortho_scale=ORTHO_SCALE, res_x=384, res_y=384, square_tiles=True, samples=24)
    bpy.ops.wm.save_as_mainfile(filepath=BLEND_PATH)

    for label, rot_z in (("north", 0.0), ("east", -math.pi / 2.0), ("south", math.pi), ("west", math.pi / 2.0)):
        set_orientation(root, disp, rot_z)
        bpy.context.scene.render.filepath = os.path.join(PREVIEW_DIR, f"stage23_ortho_{label}_384.png")
        bpy.ops.render.render(write_still=True)

    # 3/4 hero close-up showing the side-protruding stepping relay & 4+4 shoulder LEDs
    root.rotation_euler = Euler((0.0, 0.0, math.radians(-35.0)), "XYZ")
    disp.rotation_euler = Euler((0.0, 0.0, 0.0), "XYZ")
    cam.data.ortho_scale = 2.25
    cam.location = (0.02, -10.0, 10.32)
    bpy.context.scene.render.pixel_aspect_y = 1.0
    bpy.context.scene.render.filepath = os.path.join(PREVIEW_DIR, "stage23_hero_384.png")
    bpy.ops.render.render(write_still=True)

    print_projected_offsets()
    print("STAGE23_PREVIEW_COMPLETE")


def main():
    argv = sys.argv
    extra_args = argv[argv.index("--") + 1:] if "--" in argv else []
    if "--preview" in extra_args:
        render_previews()
        return

    os.makedirs(GRAPHICS_ENTITY_DIR, exist_ok=True)
    os.makedirs(GRAPHICS_ICONS_DIR, exist_ok=True)
    render_4way_sheets(
        os.path.join(GRAPHICS_ENTITY_DIR, "step-sequencer.png"),
        os.path.join(GRAPHICS_ENTITY_DIR, "step-sequencer-shadow.png"),
        samples=64,
        fast_ao=False,
    )
    render_inventory_icon(
        os.path.join(GRAPHICS_ICONS_DIR, "step-sequencer.png"),
        samples=64,
        fast_ao=False,
    )
    generate_led_sprite(os.path.join(GRAPHICS_ENTITY_DIR, "step-sequencer-led.png"))
    generate_screen_atlas(os.path.join(GRAPHICS_ENTITY_DIR, "step-sequencer-screen.png"))
    print_projected_offsets()
    print("EXPORT_COMPLETE")


if __name__ == "__main__":
    main()
