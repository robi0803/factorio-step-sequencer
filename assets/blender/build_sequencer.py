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
GRAPHICS_TECH_DIR = os.path.join(REPO_ROOT, "graphics", "technology")
TMP_DIR = os.path.join(REPO_ROOT, "assets", "renders", "tmp")
PREVIEW_DIR = os.path.join(REPO_ROOT, "assets", "renders", "preview")
BLEND_PATH = os.path.join(REPO_ROOT, "assets", "blender", "step_sequencer.blend")

FRAME_SIZE = 160
SHADOW_FRAME_SIZE = 192
PIXELS_PER_TILE = 64.0  # HR (scale = 0.5 => 32 logical px/tile)
ORTHO_SCALE = FRAME_SIZE / PIXELS_PER_TILE  # 2.5 tiles
SHADOW_ORTHO_SCALE = SHADOW_FRAME_SIZE / PIXELS_PER_TILE  # 3.0 tiles (gives West shadow clean margin)
# Matches vanilla arithmetic/decider combinator vertical sprite shift (util.by_pixel(0, 6) = +12 HR px)
SPRITE_SHIFT_HR_Y = 12.0
SPRITE_SHIFT_TILES_Y = SPRITE_SHIFT_HR_Y / PIXELS_PER_TILE  # 0.1875 tiles

# Strictly flat horizontal top crown display (centered on compact taller turret, shifted slightly forward like vanilla)
SCREEN_LOCAL_POS = (0.0, -0.04, 0.735)

# 4+4 domed LEDs perched cleanly along the left & right flat top shoulders (clear of rounded screen bezel in all 4 dirs)
LED_LOCAL_POSITIONS = [
    (-0.355, 0.21, 0.733),
    (-0.355, 0.043, 0.733),
    (-0.355, -0.123, 0.733),
    (-0.355, -0.29, 0.733),
    (0.355, 0.21, 0.733),
    (0.355, 0.043, 0.733),
    (0.355, -0.123, 0.733),
    (0.355, -0.29, 0.733),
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
    detail_gain=1.0,
):
    """Forged metal with restrained oxidation, polished edges and localized crevice grime."""
    # Keep broad alloy faces coherent; icon materials shed another 40% of surface detail.
    rust_amount *= 0.52 * detail_gain
    dirt_amount *= 0.56 * detail_gain
    bump_strength *= 0.55 * detail_gain
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Specular"].default_value = specular

    tex_coord = nt.nodes.new("ShaderNodeTexCoord")
    geom = nt.nodes.new("ShaderNodeNewGeometry")

    # Low-octave forged grain: preserve machined planes at gameplay resolution.
    noise_fine = nt.nodes.new("ShaderNodeTexNoise")
    noise_fine.inputs["Scale"].default_value = noise_scale * 1.10
    noise_fine.inputs["Detail"].default_value = 3.0
    noise_fine.inputs["Roughness"].default_value = 0.48

    # Broad oxidation islands rather than granular rust coverage.
    noise_patch = nt.nodes.new("ShaderNodeTexNoise")
    noise_patch.inputs["Scale"].default_value = noise_scale * 0.52
    noise_patch.inputs["Detail"].default_value = 2.5
    noise_patch.inputs["Roughness"].default_value = 0.50
    noise_patch.inputs["Distortion"].default_value = 0.16

    # Let occlusion, rather than fine noise, drive oil accumulation.
    noise_soot = nt.nodes.new("ShaderNodeTexNoise")
    noise_soot.inputs["Scale"].default_value = noise_scale * 0.68
    noise_soot.inputs["Detail"].default_value = 2.5
    noise_soot.inputs["Roughness"].default_value = 0.48

    # Keep readable breaks in otherwise continuous worn edges.
    noise_chip = nt.nodes.new("ShaderNodeTexNoise")
    noise_chip.inputs["Scale"].default_value = noise_scale * 1.30
    noise_chip.inputs["Detail"].default_value = 3.0
    noise_chip.inputs["Roughness"].default_value = 0.55

    # Localize grime to panel joints, fasteners and cable seats.
    ao = nt.nodes.new("ShaderNodeAmbientOcclusion")
    ao.samples = ao_samples
    ao.inputs["Distance"].default_value = 0.18

    crevice = nt.nodes.new("ShaderNodeMath")
    crevice.operation = "SUBTRACT"
    crevice.inputs[0].default_value = 1.0
    crevice.use_clamp = True

    # --- Layer 1: Bold macro rust blotches boosted in crevices ---
    crevice_boost = nt.nodes.new("ShaderNodeMath")
    crevice_boost.operation = "MULTIPLY"
    crevice_boost.inputs[1].default_value = 0.32

    rust_raw = nt.nodes.new("ShaderNodeMath")
    rust_raw.operation = "ADD"

    ramp_rust = nt.nodes.new("ShaderNodeValToRGB")
    ramp_rust.color_ramp.elements[0].position = 0.54
    ramp_rust.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
    ramp_rust.color_ramp.elements[1].position = 0.73
    ramp_rust.color_ramp.elements[1].color = (rust_amount, rust_amount, rust_amount, 1.0)

    mix_rust = nt.nodes.new("ShaderNodeMixRGB")
    mix_rust.blend_type = "MIX"
    mix_rust.inputs["Color1"].default_value = (*base_color, 1.0)
    mix_rust.inputs["Color2"].default_value = (*rust_color, 1.0)

    # --- Layer 2: Deep black oil / scorch / soot patches (crucial for gritty dark Factorio contrast!) ---
    soot_crev = nt.nodes.new("ShaderNodeMath")
    soot_crev.operation = "MULTIPLY"
    soot_crev.inputs[1].default_value = 0.74

    soot_raw = nt.nodes.new("ShaderNodeMath")
    soot_raw.operation = "ADD"

    ramp_soot = nt.nodes.new("ShaderNodeValToRGB")
    ramp_soot.color_ramp.elements[0].position = 0.60
    ramp_soot.color_ramp.elements[0].color = (0.0, 0.0, 0.0, 1.0)
    ramp_soot.color_ramp.elements[1].position = 0.78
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

    # --- Layer 4: Forged mottling BEFORE edge wear so chipped bare-steel edges stay bright (p95 ~ 155!) ---
    ramp_grime = nt.nodes.new("ShaderNodeValToRGB")
    ramp_grime.color_ramp.elements[0].position = 0.28
    ramp_grime.color_ramp.elements[0].color = (0.58, 0.58, 0.58, 1.0)
    ramp_grime.color_ramp.elements[1].position = 0.72
    ramp_grime.color_ramp.elements[1].color = (1.0, 1.0, 1.0, 1.0)

    mix_grime = nt.nodes.new("ShaderNodeMixRGB")
    mix_grime.blend_type = "MULTIPLY"
    mix_grime.inputs["Fac"].default_value = 0.32 * detail_gain

    # --- Layer 5: High-contrast chipped bare-steel edge wear (applied AFTER grime so silver chips pop!) ---
    bevel_node = nt.nodes.new("ShaderNodeBevel")
    bevel_node.samples = 6
    bevel_node.inputs["Radius"].default_value = 0.028

    edge_dot = nt.nodes.new("ShaderNodeVectorMath")
    edge_dot.operation = "DOT_PRODUCT"

    edge_range = nt.nodes.new("ShaderNodeMapRange")
    edge_range.clamp = True
    edge_range.inputs["From Min"].default_value = 0.84
    edge_range.inputs["From Max"].default_value = 0.985
    edge_range.inputs["To Min"].default_value = 1.0
    edge_range.inputs["To Max"].default_value = 0.0

    ramp_chip = nt.nodes.new("ShaderNodeValToRGB")
    ramp_chip.color_ramp.elements[0].position = 0.38
    ramp_chip.color_ramp.elements[0].color = (0.20, 0.20, 0.20, 1.0)
    ramp_chip.color_ramp.elements[1].position = 0.55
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

    # Deep crushed crevice AO (pushes tight crevices down to vanilla p05 ~ 11-14 while leaving exposed ridges bright!)
    ramp_ao = nt.nodes.new("ShaderNodeValToRGB")
    ramp_ao.color_ramp.elements[0].position = 0.16
    ramp_ao.color_ramp.elements[0].color = (0.02, 0.02, 0.02, 1.0)
    ramp_ao.color_ramp.elements[1].position = 0.88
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
    rough_map.inputs["To Max"].default_value = min(0.70, roughness + 0.08)

    # Interpolate toward exposed alloy instead of subtracting a fixed amount.
    # This keeps worn iron bright without turning brass into a mirror.
    rough_final = nt.nodes.new("ShaderNodeMapRange")
    rough_final.clamp = True
    rough_final.inputs["From Min"].default_value = 0.0
    rough_final.inputs["From Max"].default_value = 0.65
    rough_final.inputs["To Max"].default_value = 0.35

    metal_map = nt.nodes.new("ShaderNodeMapRange")
    metal_map.clamp = True
    metal_map.inputs["From Min"].default_value = 0.0
    metal_map.inputs["From Max"].default_value = 1.0
    metal_map.inputs["To Min"].default_value = metallic
    metal_map.inputs["To Max"].default_value = 0.08

    # Shallow forged grain; bevels carry the principal highlight structure.
    bump_mix = nt.nodes.new("ShaderNodeMixRGB")
    bump_mix.blend_type = "MIX"
    bump_mix.inputs["Fac"].default_value = 0.22

    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = bump_strength
    bump.inputs["Distance"].default_value = 0.014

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

    nt.links.new(noise_fine.outputs["Fac"], ramp_grime.inputs["Fac"])
    nt.links.new(mix_dirt.outputs["Color"], mix_grime.inputs["Color1"])
    nt.links.new(ramp_grime.outputs["Color"], mix_grime.inputs["Color2"])

    nt.links.new(geom.outputs["Normal"], edge_dot.inputs[0])
    nt.links.new(bevel_node.outputs["Normal"], edge_dot.inputs[1])
    nt.links.new(edge_dot.outputs["Value"], edge_range.inputs["Value"])
    nt.links.new(noise_chip.outputs["Fac"], ramp_chip.inputs["Fac"])
    nt.links.new(edge_range.outputs["Result"], edge_mul1.inputs[0])
    nt.links.new(ramp_chip.outputs["Color"], edge_mul1.inputs[1])
    nt.links.new(edge_mul1.outputs["Value"], edge_fac.inputs[0])
    nt.links.new(edge_fac.outputs["Value"], mix_edge.inputs["Fac"])
    nt.links.new(mix_grime.outputs["Color"], mix_edge.inputs["Color1"])

    nt.links.new(ao.outputs["AO"], ramp_ao.inputs["Fac"])
    nt.links.new(mix_edge.outputs["Color"], mix_ao.inputs["Color1"])
    nt.links.new(ramp_ao.outputs["Color"], mix_ao.inputs["Color2"])
    nt.links.new(mix_ao.outputs["Color"], bsdf.inputs["Base Color"])

    nt.links.new(ramp_rust.outputs["Color"], crud_sum1.inputs[0])
    nt.links.new(dirt_fac.outputs["Value"], crud_sum1.inputs[1])
    nt.links.new(crud_sum1.outputs["Value"], crud_sum.inputs[0])
    nt.links.new(ramp_soot.outputs["Color"], crud_sum.inputs[1])
    nt.links.new(crud_sum.outputs["Value"], rough_map.inputs["Value"])
    nt.links.new(edge_fac.outputs["Value"], rough_final.inputs["Value"])
    nt.links.new(rough_map.outputs["Result"], rough_final.inputs["To Min"])
    nt.links.new(rough_final.outputs["Result"], bsdf.inputs["Roughness"])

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
    noise.inputs["Scale"].default_value = 6.5
    noise.inputs["Detail"].default_value = 3.0
    noise.inputs["Roughness"].default_value = 0.52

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
    """Ribbed brass conduit with an oxidized core separating the West-facing contacts."""
    mat_core = make_solid_material(f"{name}_OxidizedCore", (0.065, 0.043, 0.021), metallic=0.64, roughness=0.56, specular=0.26)
    add_cable(parent, name, points, radius, mat_core)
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
            parent, f"{name}_Rib_{i}", radius=radius * 1.24, depth=0.030,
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
    # Mounted cleanly on the +X side flank, centered under the taller turret at Y=-0.04, Z=0.32
    relay.location = (0.415, -0.04, 0.32)
    relay.scale = (1.08, 1.16, 1.16)
    relay.parent = parent

    # Local alloy variants preserve the shared weathering and AO networks.
    # Scale the finished linear base color, not the scene lights or the gear size.
    def relay_finish(source, suffix, gain):
        finish = source.copy()
        finish.name = f"{source.name}_{suffix}"
        nt = finish.node_tree
        bsdf = next(node for node in nt.nodes if node.type == 'BSDF_PRINCIPLED')
        color = bsdf.inputs["Base Color"]
        source_socket = color.links[0].from_socket
        tone = nt.nodes.new("ShaderNodeVectorMath")
        tone.operation = "SCALE"
        tone.inputs["Scale"].default_value = gain
        nt.links.new(source_socket, tone.inputs[0])
        nt.links.new(tone.outputs["Vector"], color)
        return finish

    mat_backing = relay_finish(mat_iron, "RelayBacking", 0.82)
    mat_burnished = relay_finish(mat_steel, "BurnishedRelaySteel", 1.13)

    # Darkened flange separates the existing ratchet teeth from the housing.
    add_cylinder(
        relay, "RelayMountFlange", radius=0.19, depth=0.05, location=(-0.01, 0.0, 0.0),
        mat=mat_backing, vertices=24, rotation=(0.0, math.pi / 2.0, 0.0),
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
    # Burnished steel axle and wiper contrast with the warm contact arc.
    add_cylinder(
        relay, "RatchetHub", radius=0.055, depth=0.085, location=(0.072, 0.0, 0.0),
        mat=mat_burnished, vertices=16, rotation=(0.0, math.pi / 2.0, 0.0),
    )

    add_box(
        relay, "PawlArm", (0.032, 0.22, 0.042), (0.088, -0.09, -0.06),
        mat=mat_burnished, bevel=0.006, rotation=(math.radians(30.0), 0.0, 0.0),
    )
    add_cylinder(
        relay, "PawlPivot", radius=0.038, depth=0.065, location=(0.082, -0.18, -0.11),
        mat=mat_steel, vertices=14, rotation=(0.0, math.pi / 2.0, 0.0),
    )

    return relay


def _oct_ring(hw, hl, cut, z):
    """8-vertex rounded/chamfered rectangle ring in counter-clockwise order viewed from +Z."""
    c = min(cut, hw * 0.45, hl * 0.45)
    return [
        (-hw + c, -hl, z),
        (hw - c, -hl, z),
        (hw, -hl + c, z),
        (hw, hl - c, z),
        (hw - c, hl, z),
        (-hw + c, hl, z),
        (-hw, hl - c, z),
        (-hw, -hl + c, z),
    ]


def add_beveled_screen_frame(
    parent, name, outer_w, outer_l, crest_w, crest_l, inner_w, inner_l, z_bot, z_crest, z_floor, mat, bevel=0.007
):
    """True 3D rounded-corner double-chamfered Wube cast screen bezel (8-sided chamfered ring + Bevel modifier):
    - Rounded outer corners matching vanilla CRT-style cast combinator frames
    - Outer 45-deg chamfered skirt (bright top-left highlight & dark bottom-right shadow)
    - Flat top rim crest
    - Inner 45-deg beveled cavity walls sloping down into the pitch-black bulb floor
    """
    r0 = _oct_ring(outer_w * 0.5, outer_l * 0.5, 0.062, z_bot)
    r1 = _oct_ring(crest_w * 0.5, crest_l * 0.5, 0.050, z_crest)
    r2 = _oct_ring((crest_w - 0.058) * 0.5, (crest_l - 0.062) * 0.5, 0.026, z_crest)
    r3 = _oct_ring(inner_w * 0.5, inner_l * 0.5, 0.016, z_floor)

    verts = r0 + r1 + r2 + r3
    n = 8
    faces = []
    for k in range(n):
        kn = (k + 1) % n
        faces.append((k, kn, n + kn, n + k))
        faces.append((n + k, n + kn, 2 * n + kn, 2 * n + k))
        faces.append((2 * n + k, 2 * n + kn, 3 * n + kn, 3 * n + k))
        faces.append((3 * n + k, 3 * n + kn, kn, k))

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
    - Rounded-corner double-chamfered 45-deg beveled cast-steel bezel seated on a dark recessed shadow collar
    - 8 perimeter raised screw/clamp bosses around all 4 sides (matching vanilla's edge screw bumps!)
    - Zero-specular pitch-black (luma ~4) recessed egg-crate waffle grid + 35 glossy dark smoked-glass bulbs
    """
    disp_root = bpy.data.objects.new("DisplayAssembly", None)
    bpy.context.scene.collection.objects.link(disp_root)
    disp_root.location = SCREEN_LOCAL_POS
    disp_root.parent = parent

    # Dark recessed shadow collar around the outside base of the bezel so the screen pops off the hull
    add_box(disp_root, "DisplayShadowCollar", (0.585, 0.605, 0.016), (0.0, 0.0, -0.008), mat_cavity, bevel=0.006)
    # Zero-glare pitch-black cavity floor
    add_box(disp_root, "DisplayBackplate", (0.46, 0.48, 0.024), (0.0, 0.0, 0.008), mat_cavity, bevel=0.0)

    # Rounded-corner double-beveled outer & inner 45-deg sloped steel frame
    add_beveled_screen_frame(
        disp_root, "DisplayBeveledFrame",
        outer_w=0.565, outer_l=0.585,
        crest_w=0.515, crest_l=0.535,
        inner_w=0.438, inner_l=0.458,
        z_bot=-0.010, z_crest=0.062, z_floor=0.014,
        mat=mat_bezel, bevel=0.007,
    )

    # Perimeter raised screw / clamp bosses around ALL 4 sides of the screen bezel (matching 10x vanilla zoom!)
    # Left & right side bosses (2 per side sticking slightly proud of the outer chamfer)
    for sx in (-1.0, 1.0):
        for ly in (-0.135, 0.135):
            bx = sx * 0.272
            add_box(disp_root, f"SideClampBoss_{sx}_{ly}", (0.044, 0.056, 0.052), (bx, ly, 0.026), mat_bezel, bevel=0.006)
            add_cylinder(disp_root, f"SideScrewPit_{sx}_{ly}", 0.013, 0.016, (sx * 0.266, ly, 0.052), mat_cavity, vertices=8)
            add_cylinder(disp_root, f"SideScrewHead_{sx}_{ly}", 0.008, 0.020, (sx * 0.266, ly, 0.054), mat_bezel, vertices=8)

    # Top & bottom edge bosses (2 per side aligned with the vertical steel straps!)
    for sy in (-1.0, 1.0):
        for lx in (-0.185, 0.185):
            by = sy * 0.282
            add_box(disp_root, f"EndClampBoss_{sy}_{lx}", (0.058, 0.044, 0.052), (lx, by, 0.026), mat_bezel, bevel=0.006)
            add_cylinder(disp_root, f"EndScrewPit_{sy}_{lx}", 0.013, 0.016, (lx, sy * 0.274, 0.052), mat_cavity, vertices=8)
            add_cylinder(disp_root, f"EndScrewHead_{sy}_{lx}", 0.008, 0.020, (lx, sy * 0.274, 0.054), mat_bezel, vertices=8)

    # Pitch-black egg-crate / waffle divider ribs separating every bulb cell so shadows hit true luma ~3-4!
    for c_div in range(6):
        dx = -0.15625 + c_div * 0.0625
        add_box(disp_root, f"GridV_{c_div}", (0.013, 0.46, 0.022), (dx, 0.0, 0.020), mat_cavity, bevel=0.0)
    for r_div in range(4):
        dy = 0.1326 - r_div * 0.0884
        add_box(disp_root, f"GridH_{r_div}", (0.45, 0.016, 0.022), (0.0, dy, 0.020), mat_cavity, bevel=0.0)

    # True 90-degree 3-step staircase waveform (tread-riser-tread-riser-tread, never looks like a '/' divide slash!)
    staircase_cells = {
        (0, 4), (1, 4), (2, 4),
        (2, 3),
        (2, 2), (3, 2), (4, 2),
        (4, 1),
        (4, 0), (5, 0), (6, 0),
    }
    mat_bulb_lit = (
        make_emissive_material("IconBulbCyan", (0.02, 0.72, 1.0), strength=2.6)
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
        "CastIron", (0.038, 0.036, 0.034), rust_color=(0.24, 0.060, 0.015),
        edge_color=(0.76, 0.73, 0.68),
        rust_amount=0.56, dirt_amount=0.62, soot_amount=0.72, edge_wear=0.72,
        metallic=0.78, roughness=0.62, specular=0.28, bump_strength=0.38, ao_samples=ao_samples,
    )
    mat_gunmetal = make_weathered_metal_material(
        "Gunmetal", (0.066, 0.063, 0.060), rust_color=(0.26, 0.068, 0.018),
        edge_color=(0.82, 0.79, 0.74),
        rust_amount=0.60, dirt_amount=0.56, soot_amount=0.66, edge_wear=0.84,
        metallic=0.84, roughness=0.44, specular=0.32, bump_strength=0.36, ao_samples=ao_samples,
    )
    mat_steel = make_weathered_metal_material(
        "SteelStrap", (0.28, 0.26, 0.24), rust_color=(0.28, 0.078, 0.022),
        edge_color=(0.88, 0.85, 0.80),
        rust_amount=0.52, dirt_amount=0.42, soot_amount=0.52, edge_wear=0.90,
        metallic=0.88, roughness=0.44, specular=0.42, bump_strength=0.24, ao_samples=ao_samples,
    )
    mat_bezel = make_weathered_metal_material(
        "ScreenBezelSteel", (0.510, 0.490, 0.458), rust_color=(0.26, 0.085, 0.028),
        edge_color=(0.92, 0.90, 0.86),
        rust_amount=0.22, dirt_amount=0.18, soot_amount=0.32, edge_wear=0.82,
        metallic=0.90, roughness=0.44, specular=0.50, bump_strength=0.15, ao_samples=ao_samples,
    )
    # Zero-specular pitch-black recessed screen & vent cavity (never reflects ambient sky -> true luma ~3-4!)
    mat_cavity = make_solid_material("ScreenCavityBlack", (0.0007, 0.0008, 0.0011), metallic=0.0, roughness=0.98, specular=0.0)
    mat_vent_plate = make_solid_material("VentCarrierSteel", (0.145, 0.139, 0.130), metallic=0.78, roughness=0.49, specular=0.36)
    mat_led_seat = make_solid_material("IndicatorSocket", (0.007, 0.008, 0.010), metallic=0.16, roughness=0.58, specular=0.12)
    mat_brass = make_weathered_metal_material(
        "WeatheredBrass", (0.810, 0.5625, 0.169), edge_color=(0.98, 0.86, 0.49),
        rust_amount=0.24, dirt_amount=0.28, soot_amount=0.36, edge_wear=0.64,
        metallic=0.92, roughness=0.34, specular=0.48, bump_strength=0.18, ao_samples=ao_samples,
    )
    mat_copper = make_weathered_metal_material(
        "CopperTab", (0.836, 0.330, 0.110), edge_color=(0.98, 0.66, 0.40),
        rust_amount=0.22, dirt_amount=0.24, soot_amount=0.34, edge_wear=0.58,
        metallic=0.92, roughness=0.35, specular=0.48, bump_strength=0.16, ao_samples=ao_samples,
    )
    mat_phenolic = make_solid_material("PhenolicArc", (0.022, 0.038, 0.075), metallic=0.08, roughness=0.50, specular=0.18)
    mat_ceramic = make_weathered_insulator_material(
        "WhiteCeramic", (0.72, 0.70, 0.64), dirt_color=(0.06, 0.045, 0.035),
        roughness=0.36, specular=0.34, dirt_strength=0.38, bump_strength=0.055, ao_samples=ao_samples,
    )
    mat_red = make_weathered_insulator_material(
        "WireRed", (0.38, 0.018, 0.012), dirt_color=(0.018, 0.004, 0.003),
        roughness=0.38, specular=0.30, dirt_strength=0.68, bump_strength=0.15, ao_samples=ao_samples,
    )
    mat_green = make_weathered_insulator_material(
        "WireGreen", (0.015, 0.22, 0.022), dirt_color=(0.004, 0.016, 0.005),
        roughness=0.38, specular=0.30, dirt_strength=0.68, bump_strength=0.15, ao_samples=ao_samples,
    )
    mat_black_wire = make_weathered_insulator_material(
        "WireBlack", (0.026, 0.026, 0.028), dirt_color=(0.006, 0.005, 0.005),
        roughness=0.40, specular=0.30, dirt_strength=0.50, bump_strength=0.10, ao_samples=ao_samples,
    )
    # Deep smoked glass retains a small glint without competing with the cyan overlay.
    mat_bulb_off = make_solid_material("BulbOff", (0.013, 0.015, 0.019), metallic=0.12, roughness=0.29, specular=0.58)
    mat_led_off = make_solid_material("LedDomeOff", (0.046, 0.038, 0.027), metallic=0.08, roughness=0.20, specular=0.52)

    # 1. Sweet-spot vanilla-proportioned independent downward-sloped input legs (Y in [-0.85, -0.39])
    add_sloped_leg(
        root, "InputLegLeft", x_center=-0.27, y_front=-0.85, y_back=-0.39,
        width=0.29, z_front=0.16, z_back=0.37, mat=mat_gunmetal, bevel=0.018,
    )
    add_sloped_leg(
        root, "InputLegRight", x_center=0.27, y_front=-0.85, y_back=-0.39,
        width=0.29, z_front=0.16, z_back=0.37, mat=mat_gunmetal, bevel=0.018,
    )
    for sx in (-0.27, 0.27):
        add_box(root, f"LegToeFlange_{sx}", (0.31, 0.078, 0.058), (sx, -0.84, 0.029), mat_iron, bevel=0.008)
        for bx in (-0.095, 0.095):
            add_cylinder(root, f"ToeBolt_{sx}_{bx}", 0.017, 0.024, (sx + bx, -0.84, 0.064), mat_steel, vertices=6)
    add_box(root, "LegCrossBrace", (0.28, 0.20, 0.17), (0.0, -0.45, 0.09), mat_iron, bevel=0.012)
    for pz in (0.14, 0.205):
        add_cylinder(
            root, f"LegBayPipe_{pz}", radius=0.021, depth=0.30, location=(0.0, -0.54, pz),
            mat=mat_copper, vertices=12, rotation=(0.0, math.pi / 2.0, 0.0),
        )
    add_box(root, "LegBayPipeClamp", (0.055, 0.055, 0.115), (0.0, -0.54, 0.17), mat_iron, bevel=0.005)

    # 2. Sculpted, pinched Wube combinator chassis calibrated to exact vanilla height (76-79 px E/W) & width (68-70 px N/S):
    # A) Sweet-spot central waist plinth (bot_w=0.90 -> Y_max=+33 px in East/West, matching Arithmetic +33 & Decider +34!)
    add_sloped_hull(
        root, "LowerHull",
        bot_w=0.90, top_w=0.84,
        y_bot_front=-0.48, y_bot_back=0.48,
        y_top_front=-0.54, y_top_back=0.53,
        z_bot=0.0, z_top=0.35, mat=mat_iron, bevel=0.020,
    )
    # B) Narrower stepped rear prong shelf (extended to Y=+0.72 at Z=0 so South height hits ~95 px like Arithmetic/Decider
    #    while keeping cut-away rear corners w=0.64..0.70 so the rear neck stays pinched!)
    add_sloped_hull(
        root, "RearProngShelf",
        bot_w=0.64, top_w=0.70,
        y_bot_front=0.44, y_bot_back=0.72,
        y_top_front=0.46, y_top_back=0.72,
        z_bot=0.0, z_top=0.33, mat=mat_iron, bevel=0.016,
    )
    # C) Taller, compact raised central screen turret (Z_top=0.73 restores East/West vertical stature to ~77 px while
    #    keeping the compact front/rear footprint so it stays sculpted instead of slab-sided!)
    add_sloped_hull(
        root, "UpperHull",
        bot_w=0.84, top_w=0.79,
        y_bot_front=-0.59, y_bot_back=0.50,
        y_top_front=-0.37, y_top_back=0.29,
        z_bot=0.32, z_top=0.73, mat=mat_gunmetal, bevel=0.024,
    )

    # Two signature Wube vertical weathered-steel straps clamping over the turret slopes
    for sx in (-0.185, 0.185):
        strap = add_sloped_hull(
            root, f"SteelStrap_{sx}",
            bot_w=0.076, top_w=0.076,
            y_bot_front=-0.60, y_bot_back=0.51,
            y_top_front=-0.38, y_top_back=0.30,
            z_bot=0.315, z_top=0.740, mat=mat_steel, bevel=0.008,
        )
        strap.location.x = sx
        for ry, rz in ((-0.45, 0.63), (-0.54, 0.46), (0.37, 0.63), (0.46, 0.46)):
            add_cylinder(root, f"StrapBolt_{sx}_{ry}", 0.018, 0.026, (sx, ry, rz), mat_iron, vertices=6)

    # Signature Wube HORIZONTAL steel retaining bars directly under the screen (North & South) with dark shadow grooves!
    for bar_name, by, shadow_y in (("FrontScreenCrossbar", -0.355, -0.375), ("RearScreenCrossbar", 0.275, 0.295)):
        add_box(root, f"{bar_name}_Shadow", (0.55, 0.045, 0.032), (0.0, shadow_y, 0.720), mat_cavity, bevel=0.002)
        add_box(root, bar_name, (0.54, 0.064, 0.048), (0.0, by, 0.738), mat_bezel, bevel=0.008)
        for bx in (-0.235, -0.185, 0.185, 0.235):
            add_cylinder(root, f"{bar_name}_Bolt_{bx}", 0.015, 0.022, (bx, by, 0.764), mat_iron, vertices=6)

    # Separate grille carriers follow the actual UpperHull slopes. Local +Z is
    # outward; the slats sit below the carrier lips and above a black floor.
    for side, cy, run, sign in (("Front", -0.480, 0.22, 1.0), ("Rear", 0.395, 0.21, -1.0)):
        carrier = bpy.data.objects.new(f"{side}GrilleAssembly", None)
        bpy.context.scene.collection.objects.link(carrier)
        carrier.parent = root
        carrier.location = (0.0, cy, 0.525)
        carrier.rotation_euler = Euler((sign * math.atan2(0.41, run), 0.0, 0.0), "XYZ")

        # Four-piece mounting plate fits between the existing vertical straps.
        add_box(carrier, f"{side}VentRecess", (0.278, 0.222, 0.014), (0.0, 0.0, 0.004), mat_cavity, bevel=0.003)
        for s in (-1.0, 1.0):
            add_box(carrier, f"{side}VentPlateEnd_{s}", (0.282, 0.032, 0.036), (0.0, s * 0.098, 0.015), mat_vent_plate, bevel=0.005)
            add_box(carrier, f"{side}VentPlateSide_{s}", (0.028, 0.164, 0.036), (s * 0.127, 0.0, 0.015), mat_vent_plate, bevel=0.004)
        for i in range(-2, 3):
            add_box(carrier, f"{side}SlitBar_{i}", (0.018, 0.154, 0.018), (i * 0.044, 0.0, 0.016), mat_steel, bevel=0.003)

        # Short shoulder joints terminate at the straps, inside the casting outline.
        for sx in (-0.300, 0.300):
            add_box(carrier, f"{side}ShoulderSeam_{sx}", (0.150, 0.040, 0.012), (sx, sign * 0.036, 0.003), mat_cavity, bevel=0.002)
            add_box(carrier, f"{side}ShoulderLip_{sx}", (0.146, 0.023, 0.018), (sx, sign * 0.049, 0.007), mat_vent_plate, bevel=0.004)

    # Rear lower circular gauge cap and tucked exhaust pipe.
    add_cylinder(root, "RearAccessCap", 0.060, 0.042, (-0.11, 0.71, 0.20), mat_steel, vertices=14, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_cylinder(root, "RearAccessCapCenter", 0.032, 0.052, (-0.11, 0.715, 0.20), mat_iron, vertices=12, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_cable(root, "RearLowerPipe", [(-0.29, 0.69, 0.10), (-0.17, 0.76, 0.09), (0.17, 0.76, 0.09), (0.29, 0.69, 0.10)], 0.025, mat_steel)
    for px in (-0.14, 0.14):
        add_box(root, f"RearPipeClamp_{px}", (0.042, 0.055, 0.064), (px, 0.745, 0.095), mat_iron, bevel=0.004)

    # Dark-iron waist seam + leg cheek armor plates & hex bolts
    add_box(root, "HullWaistSeam", (0.86, 1.06, 0.028), (0.0, -0.02, 0.33), mat_iron, bevel=0.004)
    for sx in (-0.415, 0.415):
        add_box(root, f"LegCheekPlate_{sx}", (0.024, 0.28, 0.115), (sx, -0.62, 0.14), mat_iron, bevel=0.005)
        for ry in (-0.72, -0.53):
            add_cylinder(root, f"LegCheekBolt_{sx}_{ry}", 0.017, 0.032, (sx, ry, 0.14), mat_steel, vertices=6, rotation=(0.0, math.pi / 2.0, 0.0))

    # Left (-X) Flank Mechanical Plumbing: radiator grate, tucked manifold pipe w/ collars, access hatch
    add_box(root, "LeftRadiatorFrame", (0.040, 0.40, 0.155), (-0.43, -0.02, 0.145), mat_steel, bevel=0.006)
    add_box(root, "LeftRadiatorRecess", (0.034, 0.34, 0.10), (-0.438, -0.02, 0.145), mat_cavity, bevel=0.002)
    for ry in (-0.15, -0.09, -0.03, 0.03, 0.09, 0.15):
        add_box(root, f"LeftRadFin_{ry}", (0.042, 0.017, 0.095), (-0.442, ry, 0.145), mat_steel, bevel=0.002)
    add_cable(root, "LeftSkirtPipe", [(-0.41, -0.42, 0.075), (-0.48, -0.30, 0.075), (-0.48, 0.36, 0.075), (-0.41, 0.47, 0.075)], 0.026, mat_steel)
    for py in (-0.23, 0.04, 0.30):
        add_cylinder(root, f"LeftPipeCollar_{py}", 0.035, 0.028, (-0.475, py, 0.075), mat_iron, vertices=12, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_box(root, "LeftAccessHatch", (0.034, 0.25, 0.16), (-0.41, -0.04, 0.46), mat_steel, bevel=0.006)

    # Right (+X) Flank Details around Stepping Relay: lower pipe, copper solenoid actuator, rear corner vent
    add_cable(root, "RightSkirtPipe", [(0.41, -0.42, 0.07), (0.47, -0.30, 0.07), (0.47, 0.36, 0.07), (0.41, 0.47, 0.07)], 0.025, mat_steel)
    for py in (-0.25, 0.31):
        add_cylinder(root, f"RightPipeCollar_{py}", 0.033, 0.026, (0.465, py, 0.07), mat_iron, vertices=12, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_cylinder(root, "RelaySolenoidCoil", 0.052, 0.14, (0.43, -0.29, 0.155), mat_copper, vertices=16, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_cylinder(root, "RelaySolenoidCapF", 0.060, 0.022, (0.43, -0.36, 0.155), mat_iron, vertices=14, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_cylinder(root, "RelaySolenoidCapB", 0.060, 0.022, (0.43, -0.22, 0.155), mat_iron, vertices=14, rotation=(math.pi / 2.0, 0.0, 0.0))
    add_box(root, "RightRearVentFrame", (0.038, 0.16, 0.145), (0.42, 0.41, 0.21), mat_steel, bevel=0.005)
    add_box(root, "RightRearVentRecess", (0.034, 0.12, 0.095), (0.428, 0.41, 0.21), mat_cavity, bevel=0.002)
    for rz in (0.18, 0.21, 0.24):
        add_box(root, f"RightRearSlit_{rz}", (0.040, 0.11, 0.014), (0.431, 0.41, rz), mat_steel, bevel=0.002)

    # 3. Vanilla-calibrated Ceramic Red/Green Terminal Prongs (standing out cleanly on the sculpted legs & rear shelf!)
    add_ceramic_terminal_post(
        root, "InRed", (-0.27, -0.69, 0.23), mat_red, mat_iron, mat_ceramic, mat_steel,
        rot_xyz=(math.radians(20.0), math.radians(-10.0), 0.0),
    )
    add_ceramic_terminal_post(
        root, "InGreen", (0.27, -0.69, 0.23), mat_green, mat_iron, mat_ceramic, mat_steel,
        rot_xyz=(math.radians(20.0), math.radians(10.0), 0.0),
    )
    add_ceramic_terminal_post(
        root, "OutRed", (-0.265, 0.66, 0.25), mat_red, mat_iron, mat_ceramic, mat_steel,
        rot_xyz=(math.radians(-14.0), math.radians(-7.0), 0.0),
    )
    add_ceramic_terminal_post(
        root, "OutGreen", (0.265, 0.66, 0.25), mat_green, mat_iron, mat_ceramic, mat_steel,
        rot_xyz=(math.radians(-14.0), math.radians(7.0), 0.0),
    )
    add_box(root, "OutputCrossbar", (0.58, 0.048, 0.048), (0.0, 0.70, 0.44), mat_steel, bevel=0.008)

    # 4. Tight, Gritty Wube-Style Scattered Red/Green/Black Wiring Harness + Tucked Corrugated Brass Conduit
    for gx, gy, gz, rot in (
        (-0.13, -0.58, 0.37, (1.04, 0.0, 0.0)),
        (0.13, -0.58, 0.37, (1.04, 0.0, 0.0)),
        (-0.055, -0.59, 0.355, (1.04, 0.0, 0.0)),
        (0.055, -0.59, 0.355, (1.04, 0.0, 0.0)),
        (0.415, -0.37, 0.29, (0.0, math.pi / 2.0, 0.0)),
        (0.415, 0.34, 0.43, (0.0, math.pi / 2.0, 0.0)),
        (-0.415, -0.18, 0.45, (0.0, math.pi / 2.0, 0.0)),
    ):
        add_cylinder(root, f"CableGland_{gx}_{gy}_{gz}", 0.033, 0.045, (gx, gy, gz), mat_iron, vertices=10, rotation=rot)

    # Front-left double red harness + dark black internal jumper
    add_cable(
        root, "CableInRed_A",
        [(-0.285, -0.66, 0.30), (-0.44, -0.63, 0.38), (-0.41, -0.57, 0.46), (-0.26, -0.58, 0.43), (-0.13, -0.59, 0.37)],
        0.031, mat_red,
    )
    add_cable(
        root, "CableInRed_B",
        [(-0.24, -0.67, 0.28), (-0.18, -0.71, 0.34), (-0.11, -0.66, 0.37), (-0.055, -0.60, 0.355)],
        0.022, mat_red,
    )
    add_cable(
        root, "CableFrontBlackL",
        [(-0.26, -0.65, 0.26), (-0.36, -0.54, 0.34), (-0.23, -0.55, 0.37)],
        0.018, mat_black_wire,
    )
    # Front-right double green harness
    add_cable(
        root, "CableInGreen_A",
        [(0.285, -0.66, 0.30), (0.44, -0.63, 0.37), (0.41, -0.57, 0.45), (0.26, -0.58, 0.42), (0.13, -0.59, 0.37)],
        0.031, mat_green,
    )
    add_cable(
        root, "CableInGreen_B",
        [(0.24, -0.67, 0.28), (0.18, -0.71, 0.34), (0.11, -0.66, 0.37), (0.055, -0.60, 0.355)],
        0.022, mat_green,
    )
    # Front-right lower green loop around leg cheek into socket in front of stepping relay
    add_cable(
        root, "CableSideGreenFront",
        [(0.30, -0.68, 0.26), (0.45, -0.63, 0.23), (0.47, -0.48, 0.27), (0.415, -0.37, 0.29)],
        0.025, mat_green,
    )
    # Rear-right green loops arcing cleanly over the stepped rear shelf BEHIND stepping relay
    add_cable(
        root, "CableOutGreen_A",
        [(0.265, 0.64, 0.33), (0.41, 0.58, 0.44), (0.46, 0.45, 0.49), (0.45, 0.37, 0.44), (0.405, 0.34, 0.43)],
        0.029, mat_green,
    )
    add_cable(
        root, "CableOutGreen_B",
        [(0.24, 0.65, 0.30), (0.33, 0.74, 0.22), (0.44, 0.60, 0.21), (0.41, 0.44, 0.22)],
        0.022, mat_green,
    )
    # Rear-left bold red loops arching over the -X flank (adds vanilla's classic upper cable arch in East/West too!)
    add_cable(
        root, "CableOutRed_A",
        [(-0.265, 0.64, 0.33), (-0.43, 0.53, 0.56), (-0.475, 0.24, 0.67), (-0.45, -0.02, 0.56), (-0.405, -0.18, 0.45)],
        0.032, mat_red,
    )
    add_cable(
        root, "CableOutRed_B",
        [(-0.24, 0.64, 0.31), (-0.40, 0.56, 0.41), (-0.46, 0.33, 0.40), (-0.41, 0.14, 0.38)],
        0.023, mat_red,
    )
    add_cable(
        root, "CableSideBlackL",
        [(-0.25, 0.62, 0.29), (-0.36, 0.50, 0.43), (-0.42, 0.10, 0.47), (-0.40, -0.08, 0.42)],
        0.018, mat_black_wire,
    )
    # Low-hanging rear jumper loops under the rear prongs (grounds South view just like Arithmetic/Decider/Selector!)
    add_cable(
        root, "CableRearRed",
        [(-0.24, 0.65, 0.30), (-0.22, 0.77, 0.14), (-0.08, 0.76, 0.13), (-0.07, 0.69, 0.22)],
        0.023, mat_red,
    )
    add_cable(
        root, "CableRearGreen",
        [(0.24, 0.65, 0.30), (0.22, 0.77, 0.14), (0.08, 0.76, 0.13), (0.07, 0.69, 0.22)],
        0.023, mat_green,
    )
    # Tucked corrugated ribbed brass conduit snaking along the left (-X) flank
    add_corrugated_brass_hose(
        root, "BrassConduitHose",
        [(-0.41, 0.30, 0.23), (-0.505, -0.03, 0.255), (-0.41, -0.34, 0.23)],
        0.037, mat_brass, mat_iron, num_ribs=9,
    )
    # Steel cable-clamp collars pinning the harnesses cleanly to the hull
    for cx, cy, cz in ((-0.455, 0.24, 0.62), (-0.39, -0.56, 0.43), (0.39, -0.56, 0.42), (0.44, 0.45, 0.47)):
        add_box(root, f"CableClamp_{cx}_{cy}", (0.052, 0.040, 0.052), (cx, cy, cz), mat_steel, bevel=0.004)

    # 5. Stage 2: Side-Protruding C.P. Clare Stepping Relay on +X flank just under the flat top deck!
    build_stepping_relay_side(root, mat_iron, mat_steel, mat_brass, mat_copper, mat_phenolic)

    # 6. Stage 3: Sleeker 4+4 Top-Shoulder Domed Indicator LEDs mounted on bolted steel indicator bars!
    for sx in (-0.355, 0.355):
        add_box(root, f"LedBarPlate_{sx}", (0.078, 0.62, 0.020), (sx, -0.04, 0.726), mat_led_seat, bevel=0.004)
    mat_icon_led = make_emissive_material("IconLedGreen", (0.15, 1.0, 0.32), strength=5.0) if include_icon_glyph else None
    for idx, (lx, ly, lz) in enumerate(LED_LOCAL_POSITIONS):
        add_cylinder(root, f"LedBezel_{idx}", 0.036, 0.028, (lx, ly, lz - 0.004), mat_steel, vertices=14)
        # Black insulating seat inside the existing steel rim; lens anchors stay fixed.
        add_cylinder(root, f"LedSocket_{idx}", 0.032, 0.006, (lx, ly, lz + 0.009), mat_led_seat, vertices=16)
        lens_mat = mat_icon_led if (include_icon_glyph and idx == 0) else mat_led_off
        add_sphere(root, f"LedDome_{idx}", 0.025, (lx, ly, lz + 0.012), lens_mat)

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
    sun_data.energy = 7.4
    sun_data.color = (1.0, 0.96, 0.90)
    sun_data.angle = math.radians(4.2)
    sun_obj = bpy.data.objects.new(name="KeySun", object_data=sun_data)
    scene.collection.objects.link(sun_obj)
    sun_obj.rotation_euler = Euler((math.radians(4.0), math.radians(-43.0), math.radians(8.0)), "XYZ")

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
    "0000100",
    "0011100",
    "0010000",
    "1110000",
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


def render_4way_sheets(entity_out, shadow_out, samples=64, fast_ao=False, shadow_only=False):
    os.makedirs(TMP_DIR, exist_ok=True)
    clear_scene()
    root, disp = build_sequencer_rig(include_icon_glyph=False, fast_ao=fast_ao)
    cam = setup_scene_camera_and_lights(
        ortho_scale=ORTHO_SCALE, res_x=FRAME_SIZE, res_y=FRAME_SIZE, square_tiles=True, samples=samples
    )

    rotations = [("N", 0.0), ("E", -math.pi / 2.0), ("S", math.pi), ("W", math.pi / 2.0)]

    if not shadow_only:
        sheet = Image.new("RGBA", (FRAME_SIZE * 4, FRAME_SIZE), (0, 0, 0, 0))
        for idx, (label, rot_z) in enumerate(rotations):
            set_orientation(root, disp, rot_z)
            out_path = os.path.join(TMP_DIR, f"entity_{label}.png")
            bpy.context.scene.render.filepath = out_path
            bpy.ops.render.render(write_still=True)
            sheet.paste(Image.open(out_path).convert("RGBA"), (idx * FRAME_SIZE, 0))
        sheet.save(entity_out)

    # Widen shadow frame to 192x192 (3.0 tiles, centered on exact same entity origin) so West prong
    # shadow tips have clean transparent margin on all sides without altering entity sprite shift.
    cam.data.ortho_scale = SHADOW_ORTHO_SCALE
    bpy.context.scene.render.resolution_x = SHADOW_FRAME_SIZE
    bpy.context.scene.render.resolution_y = SHADOW_FRAME_SIZE

    bpy.ops.mesh.primitive_plane_add(size=10.0, location=(0.0, 0.0, 0.0))
    ground = bpy.context.active_object
    ground.name = "ShadowCatcher"
    ground.is_shadow_catcher = True
    for obj in bpy.context.scene.objects:
        if obj.type in ("MESH", "CURVE") and obj != ground:
            obj.visible_camera = False

    shadow_sheet = Image.new("RGBA", (SHADOW_FRAME_SIZE * 4, SHADOW_FRAME_SIZE), (0, 0, 0, 0))
    for idx, (label, rot_z) in enumerate(rotations):
        set_orientation(root, disp, rot_z)
        out_path = os.path.join(TMP_DIR, f"shadow_{label}.png")
        bpy.context.scene.render.filepath = out_path
        bpy.ops.render.render(write_still=True)
        shadow_sheet.paste(normalize_shadow_image(Image.open(out_path)), (idx * SHADOW_FRAME_SIZE, 0))
    shadow_sheet.save(shadow_out)


def build_icon_rig(fast_ao=False):
    """Dedicated Wube-proportioned 64x64 inventory/crafting icon rig (reverse-engineered from base/*-combinator.png):
    - Targets a 64x59 px silhouette at y=4..62 with fully contained horizontal terminals
    - Extended steel mounting straps above and below a 33x25-26 px profiled cast-steel bezel
    - Projection-calibrated 27x19 px black aperture centered at y~22.5
    - Crisp 20x14-15 px electric-cyan staircase with dark clearance on every side
    - Chunky left input legs + bold angled Red/Green ceramic posts & right crossbar posts hugging the dark iron hull
    - Hero-scaled brass & copper C.P. Clare stepping relay tucked cleanly into the lower-front bay
    """
    root = bpy.data.objects.new("StepSequencerIconRoot", None)
    bpy.context.scene.collection.objects.link(root)

    ao_samples = 3 if fast_ao else 8

    # Icon-only finish: retain broad alloy highlights and edge wear while
    # suppressing another 40% of fine oxidation, grain and bump before mip reduction.
    icon_detail = 0.60
    mat_iron = make_weathered_metal_material(
        "IconCastIron", (0.044, 0.042, 0.039), rust_color=(0.28, 0.074, 0.018),
        edge_color=(0.92, 0.89, 0.84),
        rust_amount=0.52, dirt_amount=0.48, soot_amount=0.59, edge_wear=0.86,
        metallic=0.78, roughness=0.56, specular=0.38, bump_strength=0.30, ao_samples=ao_samples, detail_gain=icon_detail,
    )
    mat_gunmetal = make_weathered_metal_material(
        "IconGunmetal", (0.071, 0.068, 0.064), rust_color=(0.32, 0.084, 0.022),
        edge_color=(0.96, 0.93, 0.88),
        rust_amount=0.53, dirt_amount=0.44, soot_amount=0.51, edge_wear=0.92,
        metallic=0.84, roughness=0.41, specular=0.42, bump_strength=0.28, ao_samples=ao_samples, detail_gain=icon_detail,
    )
    mat_steel = make_weathered_metal_material(
        "IconSteelStrap", (0.388, 0.354, 0.319), rust_color=(0.34, 0.095, 0.026),
        edge_color=(0.98, 0.95, 0.90),
        rust_amount=0.48, dirt_amount=0.34, soot_amount=0.44, edge_wear=0.90,
        metallic=0.88, roughness=0.44, specular=0.50, bump_strength=0.22, ao_samples=ao_samples, detail_gain=icon_detail,
    )
    mat_bezel = make_weathered_metal_material(
        "IconBezelSteel", (0.59, 0.57, 0.53), rust_color=(0.28, 0.09, 0.03),
        edge_color=(0.98, 0.96, 0.92),
        rust_amount=0.24, dirt_amount=0.18, soot_amount=0.32, edge_wear=0.86,
        metallic=0.90, roughness=0.44, specular=0.54, bump_strength=0.14, ao_samples=ao_samples, detail_gain=icon_detail,
    )
    mat_cavity = make_solid_material("IconCavityBlack", (0.0007, 0.0008, 0.0011), metallic=0.0, roughness=0.98, specular=0.0)
    mat_led_seat = make_solid_material("IconIndicatorSocket", (0.007, 0.008, 0.010), metallic=0.16, roughness=0.58, specular=0.12)
    mat_brass = make_weathered_metal_material(
        "IconBrass", (1.0, 0.710, 0.202), edge_color=(1.0, 0.955, 0.66),
        rust_amount=0.16, dirt_amount=0.17, soot_amount=0.22, edge_wear=0.85,
        metallic=0.89, roughness=0.31, specular=0.62, bump_strength=0.12, ao_samples=ao_samples, detail_gain=icon_detail,
    )
    mat_copper = make_weathered_metal_material(
        "IconCopper", (0.95, 0.406, 0.143), edge_color=(1.0, 0.74, 0.48),
        rust_amount=0.18, dirt_amount=0.20, soot_amount=0.28, edge_wear=0.70,
        metallic=0.92, roughness=0.35, specular=0.58, bump_strength=0.12, ao_samples=ao_samples, detail_gain=icon_detail,
    )
    mat_phenolic = make_solid_material("IconPhenolic", (0.025, 0.052, 0.105), metallic=0.08, roughness=0.44, specular=0.22)
    mat_ceramic = make_weathered_insulator_material(
        "IconCeramic", (0.86, 0.84, 0.79), dirt_color=(0.09, 0.07, 0.05),
        roughness=0.34, specular=0.40, dirt_strength=0.38 * icon_detail, bump_strength=0.06 * icon_detail, ao_samples=ao_samples,
    )
    mat_red = make_weathered_insulator_material(
        "IconRed", (0.68, 0.032, 0.020), dirt_color=(0.05, 0.008, 0.006),
        roughness=0.34, specular=0.38, dirt_strength=0.40 * icon_detail, bump_strength=0.08 * icon_detail, ao_samples=ao_samples,
    )
    mat_green = make_weathered_insulator_material(
        "IconGreen", (0.028, 0.48, 0.045), dirt_color=(0.008, 0.04, 0.010),
        roughness=0.34, specular=0.38, dirt_strength=0.40 * icon_detail, bump_strength=0.08 * icon_detail, ao_samples=ao_samples,
    )
    mat_bulb_off = make_solid_material("IconBulbOff", (0.012, 0.014, 0.018), metallic=0.12, roughness=0.30, specular=0.54)
    mat_led_off = make_solid_material("IconLedOff", (0.07, 0.058, 0.040), metallic=0.10, roughness=0.18, specular=0.55)
    mat_led_on = make_emissive_material("IconLedOnGreen", (0.12, 1.0, 0.28), strength=3.8)

    # Note on East orientation (rot_z = -pi/2):
    #   Local -Y -> Left  (input legs & Red/Green input prongs)
    #   Local +Y -> Right (output Red/Green prongs & crossbar)
    #   Local -X -> Up / Back shoulder (away from camera: top strap ears!)
    #   Local +X -> Down / Front slope (toward camera: lower riveted straps & C.P. Clare stepping relay!)

    # 1. Chunky Wube-icon left input legs (Local -Y -> Left; Local -X = upper leg, Local +X = lower leg)
    for sx in (-0.32, 0.32):
        add_sloped_leg(
            root, f"IconLeg_{sx}", x_center=sx, y_front=-0.74, y_back=-0.26,
            width=0.35, z_front=0.18, z_back=0.46, mat=mat_gunmetal, bevel=0.022,
        )
        add_box(root, f"IconToe_{sx}", (0.37, 0.09, 0.07), (sx, -0.73, 0.035), mat_iron, bevel=0.010)

    # 2. Compact, tall, dark charcoal-iron hero chassis
    add_sloped_hull(
        root, "IconLowerHull",
        bot_w=1.15, top_w=1.07,
        y_bot_front=-0.42, y_bot_back=0.50,
        y_top_front=-0.48, y_top_back=0.54,
        z_bot=0.0, z_top=0.42, mat=mat_iron, bevel=0.027,
    )
    add_sloped_hull(
        root, "IconUpperHull",
        bot_w=1.04, top_w=0.96,
        y_bot_front=-0.52, y_bot_back=0.52,
        y_top_front=-0.42, y_top_back=0.40,
        z_bot=0.38, z_top=0.82, mat=mat_gunmetal, bevel=0.028,
    )

    # Deepen the vertical silhouette without widening the terminal footprint.
    add_box(root, "IconTopCrownRib", (0.105, 0.29, 0.040), (-0.445, -0.01, 0.828), mat_gunmetal, bevel=0.010)

    # Projecting forged sill behind the relay: a dark, continuous lower edge
    # with a narrow machined highlight rather than a floating brass gear.
    add_box(root, "IconLowerSill", (0.155, 0.86, 0.115), (0.528, -0.01, 0.058), mat_iron, bevel=0.018)
    for sy in (-0.365, 0.345):
        add_box(root, f"IconSillEnd_{sy}", (0.135, 0.112, 0.165), (0.525, sy, 0.094), mat_gunmetal, bevel=0.015)

    # 3. Signature Wube Vertical Steel Mounting Straps above AND just below the screen bezel (Local Y = -0.20, +0.18)!
    #    IMPORTANT: pass `rotation=...` directly into add_box/add_cylinder (transform_apply bakes location in Blender 3.0!)
    for sy in (-0.20, 0.18):
        # Taller mounting ears retain a readable steel silhouette above the raised display.
        add_box(root, f"IconUpperStrapTop_{sy}", (0.405, 0.122, 0.070), (-0.355, sy, 0.835), mat_steel, bevel=0.013)
        add_box(root, f"IconUpperStrapBack_{sy}", (0.135, 0.122, 0.235), (-0.502, sy, 0.747), mat_steel, bevel=0.013)
        add_cylinder(root, f"IconUpperRivet_{sy}", 0.027, 0.025, (-0.438, sy, 0.873), mat_bezel, vertices=12)

        # Short lower strap tab + round rivet right beneath the screen bezel (above the stepping relay arch!)
        add_box(
            root, f"IconLowerStrap_{sy}", (0.205, 0.118, 0.066), (0.433, sy, 0.772),
            mat_steel, bevel=0.012, rotation=(0.0, math.radians(24.0), 0.0),
        )
        add_cylinder(
            root, f"IconLowerRivet_{sy}", 0.027, 0.030, (0.473, sy, 0.794),
            mat_bezel, vertices=12, rotation=(0.0, math.radians(24.0), 0.0),
        )

    # Horizontal retaining bar directly across the front shoulder under the screen bezel
    add_box(root, "IconScreenRetainerBar", (0.060, 0.80, 0.050), (0.415, -0.01, 0.794), mat_steel, bevel=0.009)

    # 4. Bold, chunky Ceramic Terminal Prongs hugging left & right edges (matching vanilla icon prongs!)
    for name_p, loc, rmat, rot in (
        ("IconInRed", (-0.32, -0.59, 0.29), mat_red, (math.radians(24.0), math.radians(-14.0), 0.0)),
        ("IconInGreen", (0.33, -0.59, 0.27), mat_green, (math.radians(24.0), math.radians(14.0), 0.0)),
        ("IconOutRed", (-0.31, 0.54, 0.31), mat_red, (math.radians(-18.0), math.radians(-10.0), 0.0)),
        ("IconOutGreen", (0.32, 0.54, 0.28), mat_green, (math.radians(-18.0), math.radians(10.0), 0.0)),
    ):
        p = add_ceramic_terminal_post(root, name_p, loc, rmat, mat_iron, mat_ceramic, mat_steel, rot_xyz=rot)
        p.scale = (1.28, 1.28, 1.18)
    add_box(root, "IconOutCrossbar", (0.70, 0.062, 0.062), (0.0, 0.59, 0.52), mat_steel, bevel=0.010)

    # Restrained, chunky short wire leads right at the input posts (matching vanilla's clean uncluttered icon!)
    add_cable(root, "IconLeadRed", [(-0.32, -0.54, 0.37), (-0.45, -0.46, 0.45), (-0.39, -0.37, 0.47)], 0.040, mat_red)
    add_cable(root, "IconLeadGreen", [(0.33, -0.54, 0.35), (0.47, -0.46, 0.42), (0.41, -0.37, 0.44)], 0.040, mat_green)

    # 5. Hero-scaled C.P. Clare Stepping Relay on the +X lower-front flank, tilted -22 deg upward toward camera!
    relay = build_stepping_relay_side(root, mat_iron, mat_steel, mat_brass, mat_copper, mat_phenolic)
    relay.location = (0.545, -0.01, 0.335)
    relay.scale = (1.27, 1.40, 1.40)
    relay.rotation_euler = Euler((0.0, math.radians(-22.0), 0.0), "XYZ")

    # 6. Keep the eight indicator sockets outside the widened bezel sidewalls.
    for sy in (-0.45, 0.43):
        add_box(root, f"IconIndicatorRail_{sy}", (0.77, 0.10, 0.082), (-0.015, sy, 0.775), mat_gunmetal, bevel=0.012)
    icon_leds = [
        (-0.30, -0.45, 0.828), (-0.11, -0.45, 0.828), (0.08, -0.45, 0.828), (0.27, -0.45, 0.828),
        (-0.30, 0.43, 0.828), (-0.11, 0.43, 0.828), (0.08, 0.43, 0.828), (0.27, 0.43, 0.828),
    ]
    for idx, (lx, ly, lz) in enumerate(icon_leds):
        add_cylinder(root, f"IconLedBez_{idx}", 0.038, 0.030, (lx, ly, lz - 0.004), mat_steel, vertices=14)
        add_cylinder(root, f"IconLedSocket_{idx}", 0.034, 0.006, (lx, ly, lz + 0.010), mat_led_seat, vertices=16)
        dome = add_sphere(root, f"IconLedDome_{idx}", 0.027, (lx, ly, lz + 0.012), mat_led_on if idx == 0 else mat_led_off)
        if idx == 0:
            dome.visible_glossy = False
            dome.visible_diffuse = False

    # 7. Icon-only profiled bezel. Keep the entity's display assembly untouched.
    # Dimensions below are expressed in nominal 64px inventory pixels; the
    # render function compensates for camera foreshortening and chassis framing.
    disp = bpy.data.objects.new("StepSequencerIconDisplay", None)
    bpy.context.scene.collection.objects.link(disp)
    disp.parent = root
    disp.location = (0.025, -0.01, 0.930)
    pitch = 0.024
    disp["icon_pitch"] = pitch

    # Concentric rounded rectangles, from the embedded casting through the
    # outer bevel, broad lit face, inner chamfer and light-absorbing cavity.
    # A 33px outer width around a 27px opening leaves 3px steel sidewalls.
    profiles = (
        (30.0, 19.8, 2.00, -7.00),
        (33.0, 24.6, 3.10, -1.40),
        (33.0, 24.6, 3.10, -0.75),
        (31.6, 23.2, 2.60, 0.00),
        (28.2, 20.3, 2.10, 0.00),
        (27.0, 19.2, 1.65, -0.50),
        (27.0, 19.2, 1.65, -1.45),
    )
    verts = []
    faces = []
    corner_segments = 5
    ring_size = 4 * (corner_segments + 1)
    for width, height, radius, depth in profiles:
        for quadrant in range(4):
            cx = (width * 0.5 - radius) * (1.0 if quadrant in (0, 3) else -1.0)
            cy = (height * 0.5 - radius) * (1.0 if quadrant < 2 else -1.0)
            for segment in range(corner_segments + 1):
                angle = (quadrant + segment / corner_segments) * math.pi * 0.5
                verts.append((
                    pitch * (cx + radius * math.cos(angle)),
                    pitch * (cy + radius * math.sin(angle)),
                    pitch * depth,
                ))

    faces.append(tuple(reversed(range(ring_size))))
    for layer in range(len(profiles) - 1):
        outer = layer * ring_size
        inner = outer + ring_size
        for i in range(ring_size):
            j = (i + 1) % ring_size
            faces.append((outer + i, outer + j, inner + j, inner + i))
    floor_start = (len(profiles) - 1) * ring_size
    faces.append(tuple(range(floor_start, floor_start + ring_size)))

    bezel_mesh = bpy.data.meshes.new("IconProfiledBezelMesh")
    bezel_mesh.from_pydata(verts, [], faces)
    bezel_mesh.materials.append(mat_bezel)
    bezel_mesh.materials.append(mat_cavity)
    # Blacken both the recessed floor and its short inner return, preserving
    # the full opening instead of allowing a bright vertical metallic lip.
    for poly in bezel_mesh.polygons:
        if poly.index >= len(faces) - ring_size - 1:
            poly.material_index = 1
    bezel_mesh.update()
    bezel_obj = bpy.data.objects.new("IconProfiledBezel", bezel_mesh)
    bpy.context.scene.collection.objects.link(bezel_obj)
    bezel_obj.parent = disp

    # 6 * 2.85 + 2 * 1.33 = 19.76px wide. Four row intervals plus the
    # bulb diameters give ~14.5px height, leaving a dark perimeter at 64px.
    bold_icon_staircase = {
        (4, 0), (5, 0), (6, 0),
        (4, 1), (5, 1),
        (2, 2), (3, 2), (4, 2), (5, 2),
        (2, 3), (3, 3),
        (0, 4), (1, 4), (2, 4), (3, 4),
    }
    mat_icon_cyan = make_emissive_material("IconBulbBoldCyan", (0.035, 0.84, 1.0), strength=3.4)
    for row in range(5):
        for col in range(7):
            lit = (col, row) in bold_icon_staircase
            radius = 1.33 if lit else 0.96
            bulb = add_sphere(
                disp, f"IconBulb_{col}_{row}", radius * pitch,
                ((col - 3) * 2.85 * pitch, ((2 - row) * 2.94 + 0.35) * pitch, -1.40 * pitch),
                mat_icon_cyan if lit else mat_bulb_off,
            )
            if lit:
                bulb.visible_glossy = False
                bulb.visible_diffuse = False

    return root, disp


def overlay_crisp_icon_staircase(icon_256):
    """Strengthen cyan bulb cores without enlarging the projected glyph or its alpha footprint."""
    rgba = icon_256.convert("RGBA")
    px = rgba.load()
    w, h = rgba.size
    mask = Image.new("L", (w, h), 0)
    direct = mask.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            # Require cyan rather than merely blue or green; leave steel and LEDs alone.
            if a > 220 and b > 175 and g > 145 and b - r > 75 and g - r > 45:
                direct[x, y] = 255

    bounds = mask.getbbox()
    if not bounds:
        return rgba

    # About 0.4 inventory pixels at the oversampled render resolution.
    # A tight field preserves the individual bulb edges at technology-icon size.
    radius = max(0.8, min(w, h) / 240.0)
    soft = mask.filter(ImageFilter.GaussianBlur(radius=radius))
    field = soft.load()
    pad = int(math.ceil(radius * 2.0))
    x0, y0, x1, y1 = bounds
    for y in range(max(0, y0 - pad), min(h, y1 + pad)):
        for x in range(max(0, x0 - pad), min(w, x1 + pad)):
            r, g, b, a = px[x, y]
            coverage = field[x, y] / 255.0
            if direct[x, y]:
                # Saturated cyan perimeter and a lighter electric-cyan core.
                t = min(1.0, max(0.0, (coverage - 0.46) / 0.54))
                px[x, y] = (int(5 + 125 * t * t), int(216 + 35 * t), 255, a)
            elif a > 220 and max(r, g, b) < 68 and coverage > 0.025:
                # Restrict a faint inter-bulb lift to the dark screen substrate.
                # Never dilate the silhouette, brighten steel or change alpha.
                lift = coverage * coverage
                px[x, y] = (r, min(255, g + int(60 * lift)), min(255, b + int(82 * lift)), a)
    return rgba


def render_inventory_icon(icon_out, icon_64_preview_out=None, tech_icon_out=None, samples=64, fast_ao=False):
    """Bold East-facing 4-mipmap inventory/crafting icon calibrated 1:1 to vanilla combinator icons."""
    os.makedirs(TMP_DIR, exist_ok=True)
    clear_scene()
    root, disp = build_icon_rig(fast_ao=fast_ao)
    set_orientation(root, disp, -math.pi / 2.0)
    # The display faces the camera with 27 degrees of residual foreshortening.
    display_tilt = math.radians(6.0)
    camera_tilt = math.radians(33.0)
    disp.rotation_euler = Euler((display_tilt, 0.0, math.pi / 2.0), "XYZ")

    # Overscan is essential: the original 1.68-unit frame could clip the
    # rear mounting ears before Pillow had a chance to measure the silhouette.
    cam = setup_scene_camera_and_lights(ortho_scale=2.40, res_x=384, res_y=384, square_tiles=False, samples=samples)
    cam.location = (-0.01, -6.5, 10.0)
    cam.rotation_euler = Euler((camera_tilt, 0.0, 0.0), "XYZ")
    bpy.context.view_layer.update()

    # Measure the evaluated chassis in orthographic camera space, excluding
    # the display subtree. This makes bezel and glyph dimensions independent
    # of the terminal span, relay scale, bevel modifiers and camera overscan.
    depsgraph = bpy.context.evaluated_depsgraph_get()
    view = cam.matrix_world.inverted()
    xmin = ymin = float("inf")
    xmax = ymax = float("-inf")
    pending = list(root.children)
    while pending:
        obj = pending.pop()
        if obj == disp:
            continue
        pending.extend(obj.children)
        if obj.hide_render or obj.type not in {"MESH", "CURVE", "SURFACE", "FONT"}:
            continue
        evaluated = obj.evaluated_get(depsgraph)
        mesh = evaluated.to_mesh()
        if mesh is None:
            continue
        try:
            transform = view @ evaluated.matrix_world
            for vertex in mesh.vertices:
                co = transform @ vertex.co
                xmin = min(xmin, co.x)
                xmax = max(xmax, co.x)
                ymin = min(ymin, co.y)
                ymax = max(ymax, co.y)
        finally:
            evaluated.to_mesh_clear()

    if xmax > xmin and ymax > ymin:
        unit_x = (xmax - xmin) / 64.0
        unit_y = (ymax - ymin) / 59.0
        pitch = float(disp["icon_pitch"])
        residual_tilt = camera_tilt - display_tilt
        disp.scale = (
            unit_x / pitch,
            unit_y / (pitch * math.cos(residual_tilt)),
            unit_y / pitch,
        )

        # The aperture begins 0.50 nominal pixels below the bezel face.
        # Align that opening, not the casting's bounding box, to y=22.5.
        local_view = view @ root.matrix_world
        disp.location = (0.0, -0.01, 0.930)
        origin = local_view @ disp.location
        target_y = ymax - (22.5 - 4.0) * unit_y
        target_y += 0.50 * unit_y * math.sin(residual_tilt)
        if abs(local_view[1][0]) > 1.0e-6:
            disp.location.x = (target_y - origin.y) / local_view[1][0]
        bpy.context.view_layer.update()

    # Preserve deep cavity shadows while lifting exposed forged-charcoal planes.
    bpy.context.scene.view_settings.exposure = 0.22
    bg = bpy.context.scene.world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.095, 0.092, 0.088, 1.0)
        bg.inputs["Strength"].default_value = 0.57
    key_sun = bpy.data.objects.get("KeySun")
    if key_sun:
        # Stronger directional separation on the charcoal shoulders and brass teeth.
        key_sun.data.energy = 9.6
        key_sun.data.angle = math.radians(7.0)
        key_sun.rotation_euler = Euler((math.radians(18.0), math.radians(-38.0), math.radians(10.0)), "XYZ")
    fill_sun = bpy.data.objects.get("FillLight")
    if fill_sun:
        fill_sun.data.energy = 0.62
        fill_sun.data.angle = math.radians(13.0)

    raw_path = os.path.join(TMP_DIR, "icon_256.png")
    bpy.context.scene.render.filepath = raw_path
    bpy.ops.render.render(write_still=True)

    with Image.open(raw_path) as rendered:
        base = overlay_crisp_icon_staircase(rendered.convert("RGBA"))

    # Measure solid coverage rather than isolated subpixel render noise.
    alpha = base.getchannel("A").point(lambda a: 255 if a >= 24 else 0)
    bb = alpha.getbbox()
    framed64 = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    if bb:
        cropped = base.crop(bb)
        # The dedicated chassis supplies the vertical mass. Normalize residual
        # subpixel/aspect variation to the audited (0, 4, 64, 63) footprint.
        # Resize the whole silhouette together, never clip terminal geometry.
        nw, nh = 64, 59
        ox, oy = 0, 4
        resized64 = cropped.resize((nw, nh), Image.LANCZOS)
        framed64.paste(resized64, (ox, oy))
    else:
        framed64 = base.resize((64, 64), Image.LANCZOS)

    if icon_64_preview_out:
        framed64.save(icon_64_preview_out)

    if tech_icon_out:
        if bb:
            # Use the oversampled 3D master directly, never an enlarged 64px mip.
            # Retain the inventory silhouette ratio with generous technology padding.
            tnw = 232
            tnh = int(round(tnw * 59.0 / 64.0))
            resized256 = cropped.resize((tnw, tnh), Image.LANCZOS)
            tech256 = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
            tech256.paste(resized256, ((256 - tnw) // 2, (256 - tnh) // 2))
        else:
            tech256 = base.resize((256, 256), Image.LANCZOS)
        tech256.save(tech_icon_out)

    if icon_out:
        strip = Image.new("RGBA", (64 + 32 + 16 + 8, 64), (0, 0, 0, 0))
        x_cur = 0
        for sz in (64, 32, 16, 8):
            img_sz = framed64 if sz == 64 else framed64.resize((sz, sz), Image.LANCZOS)
            strip.paste(img_sz, (x_cur, 0))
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
    if "--icon-only" in extra_args:
        os.makedirs(PREVIEW_DIR, exist_ok=True)
        render_inventory_icon(
            os.path.join(PREVIEW_DIR, "stage23_icon_mipstrip.png"),
            icon_64_preview_out=os.path.join(PREVIEW_DIR, "stage23_icon_64.png"),
            samples=64,
            fast_ao=False,
        )
        print("ICON_PREVIEW_COMPLETE")
        return
    if "--preview" in extra_args:
        render_previews()
        return

    if "--shadow-and-tech-only" in extra_args:
        os.makedirs(GRAPHICS_ENTITY_DIR, exist_ok=True)
        os.makedirs(GRAPHICS_TECH_DIR, exist_ok=True)
        render_4way_sheets(
            None,
            os.path.join(GRAPHICS_ENTITY_DIR, "step-sequencer-shadow.png"),
            samples=64,
            fast_ao=False,
            shadow_only=True,
        )
        render_inventory_icon(
            None,
            tech_icon_out=os.path.join(GRAPHICS_TECH_DIR, "step-sequencer.png"),
            samples=64,
            fast_ao=False,
        )
        print("SHADOW_AND_TECH_COMPLETE")
        return

    os.makedirs(GRAPHICS_ENTITY_DIR, exist_ok=True)
    os.makedirs(GRAPHICS_ICONS_DIR, exist_ok=True)
    os.makedirs(GRAPHICS_TECH_DIR, exist_ok=True)
    render_4way_sheets(
        os.path.join(GRAPHICS_ENTITY_DIR, "step-sequencer.png"),
        os.path.join(GRAPHICS_ENTITY_DIR, "step-sequencer-shadow.png"),
        samples=64,
        fast_ao=False,
    )
    render_inventory_icon(
        os.path.join(GRAPHICS_ICONS_DIR, "step-sequencer.png"),
        tech_icon_out=os.path.join(GRAPHICS_TECH_DIR, "step-sequencer.png"),
        samples=64,
        fast_ao=False,
    )
    generate_led_sprite(os.path.join(GRAPHICS_ENTITY_DIR, "step-sequencer-led.png"))
    generate_screen_atlas(os.path.join(GRAPHICS_ENTITY_DIR, "step-sequencer-screen.png"))
    print_projected_offsets()
    print("EXPORT_COMPLETE")


if __name__ == "__main__":
    main()
