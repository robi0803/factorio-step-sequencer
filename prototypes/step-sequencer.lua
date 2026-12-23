local M = {}

local ENTITY_SPRITE_PATH = "__step-sequencer__/graphics/entity/step-sequencer.png"
local ENTITY_SHADOW_PATH = "__step-sequencer__/graphics/entity/step-sequencer-shadow.png"
local ICON_PATH = "__step-sequencer__/graphics/icons/step-sequencer.png"
local TECH_ICON_PATH = "__step-sequencer__/graphics/technology/step-sequencer.png"
local LED_SPRITE_PATH = "__step-sequencer__/graphics/entity/step-sequencer-led.png"
local SCREEN_ATLAS_PATH = "__step-sequencer__/graphics/entity/step-sequencer-screen.png"
local EMPTY_SPRITE_PATH = "__core__/graphics/empty.png"

local FRAME_SIZE = 160
local SHADOW_FRAME_SIZE = 192
local SCREEN_FRAME_W = 30
local SCREEN_FRAME_H = 22
local MAX_STEPS = 32
-- Matches vanilla arithmetic/decider vertical sprite placement; Blender renders the rig centered on the
-- entity origin, so the whole frame (entity + shadow catcher) shifts down by util.by_pixel(0, 6).
local SPRITE_SHIFT = { 0, 0.1875 }

local OPERATOR_SYMBOL_FIELDS = {
  "plus_symbol_sprites",
  "minus_symbol_sprites",
  "multiply_symbol_sprites",
  "divide_symbol_sprites",
  "modulo_symbol_sprites",
  "power_symbol_sprites",
  "left_shift_symbol_sprites",
  "right_shift_symbol_sprites",
  "and_symbol_sprites",
  "or_symbol_sprites",
  "xor_symbol_sprites",
}

local function make_empty_4way()
  local empty = { filename = EMPTY_SPRITE_PATH, width = 1, height = 1 }
  return {
    north = empty,
    east = empty,
    south = empty,
    west = empty,
  }
end

local function make_dir_layers(dir_index)
  return {
    layers = {
      {
        filename = ENTITY_SPRITE_PATH,
        width = FRAME_SIZE,
        height = FRAME_SIZE,
        x = dir_index * FRAME_SIZE,
        scale = 0.5,
        shift = SPRITE_SHIFT,
      },
      {
        filename = ENTITY_SHADOW_PATH,
        width = SHADOW_FRAME_SIZE,
        height = SHADOW_FRAME_SIZE,
        x = dir_index * SHADOW_FRAME_SIZE,
        scale = 0.5,
        shift = SPRITE_SHIFT,
        draw_as_shadow = true,
      },
    },
  }
end

--- Builds all step-sequencer prototypes (entity, item, recipe, technology, and LED/screen sprites).
---@param data_raw table
---@param deepcopy fun(t: table): table
---@return table[]
function M.build_prototypes(data_raw, deepcopy)
  local base_entity = assert(
    data_raw["arithmetic-combinator"] and data_raw["arithmetic-combinator"]["arithmetic-combinator"],
    "Expected base arithmetic-combinator entity prototype in data.raw"
  )
  local base_item = assert(
    data_raw["item"] and data_raw["item"]["arithmetic-combinator"],
    "Expected base arithmetic-combinator item prototype in data.raw"
  )

  local entity = deepcopy(base_entity)
  entity.name = "step-sequencer"
  entity.minable = { mining_time = 0.1, result = "step-sequencer" }
  entity.max_health = 150
  entity.active_energy_usage = "1kW"
  entity.fast_replaceable_group = "step-sequencer"
  entity.next_upgrade = nil
  entity.icon = ICON_PATH
  entity.icon_size = 64
  entity.icons = nil
  entity.sprites = {
    north = make_dir_layers(0),
    east = make_dir_layers(1),
    south = make_dir_layers(2),
    west = make_dir_layers(3),
  }
  -- Blank out all 11 inherited arithmetic-combinator operator symbols (including default "*") &
  -- single activity LED so they never collide with our custom pixel display and 4+4 side LED strip.
  for i = 1, #OPERATOR_SYMBOL_FIELDS do
    entity[OPERATOR_SYMBOL_FIELDS[i]] = make_empty_4way()
  end
  entity.activity_led_sprites = make_empty_4way()

  local item = deepcopy(base_item)
  item.name = "step-sequencer"
  item.place_result = "step-sequencer"
  item.stack_size = 50
  item.weight = 20000
  item.subgroup = "circuit-network"
  item.order = "c[combinators]-ca[step-sequencer]"
  item.icon = ICON_PATH
  item.icon_size = 64
  item.icons = nil

  local recipe = {
    type = "recipe",
    name = "step-sequencer",
    enabled = false,
    energy_required = 1,
    ingredients = {
      { type = "item", name = "advanced-circuit", amount = 2 },
      { type = "item", name = "decider-combinator", amount = 2 },
      { type = "item", name = "copper-cable", amount = 5 },
    },
    results = {
      { type = "item", name = "step-sequencer", amount = 1 },
    },
  }

  local technology = {
    type = "technology",
    name = "step-sequencer",
    icon = TECH_ICON_PATH,
    icon_size = 256,
    prerequisites = { "circuit-network", "advanced-circuit" },
    effects = {
      {
        type = "unlock-recipe",
        recipe = "step-sequencer",
      },
    },
    unit = {
      count = 100,
      ingredients = {
        { "automation-science-pack", 1 },
        { "logistic-science-pack", 1 },
      },
      time = 15,
    },
    order = "a-d-e",
  }

  local protos = { entity, item, recipe, technology }

  -- White radial LED glow sprite tinted at runtime via rendering.draw_sprite
  protos[#protos + 1] = {
    type = "sprite",
    name = "step-sequencer-led",
    filename = LED_SPRITE_PATH,
    width = 12,
    height = 12,
    draw_as_glow = true,
    flags = { "no-crop" },
  }

  -- Pixel display sprites: frame 0 = dim step-staircase glyph (disabled), frames 1..32 = 01..32
  for step = 0, MAX_STEPS do
    protos[#protos + 1] = {
      type = "sprite",
      name = "step-sequencer-screen-" .. tostring(step),
      filename = SCREEN_ATLAS_PATH,
      x = step * SCREEN_FRAME_W,
      y = 0,
      width = SCREEN_FRAME_W,
      height = SCREEN_FRAME_H,
      draw_as_glow = step > 0,
      flags = { "no-crop" },
    }
  end

  return protos
end

return M
