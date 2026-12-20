local M = {}

-- Warm industrial bronze/amber placeholder tint until custom Blender sprites land in Milestone 5.
M.PLACEHOLDER_TINT = { r = 1.0, g = 0.78, b = 0.45, a = 1.0 }

local DIRECTIONS = { "north", "east", "south", "west" }

local function apply_tint_to_sprite(sprite, tint, deepcopy)
  if type(sprite) ~= "table" then
    return
  end
  if sprite.layers then
    for i = 1, #sprite.layers do
      apply_tint_to_sprite(sprite.layers[i], tint, deepcopy)
    end
  elseif sprite.sheets then
    for i = 1, #sprite.sheets do
      apply_tint_to_sprite(sprite.sheets[i], tint, deepcopy)
    end
  elseif sprite.sheet then
    apply_tint_to_sprite(sprite.sheet, tint, deepcopy)
  elseif not sprite.draw_as_shadow then
    sprite.tint = deepcopy(tint)
  end
end

local function apply_tint_to_sprite_4way(sprites, tint, deepcopy)
  if type(sprites) ~= "table" then
    return
  end
  for i = 1, #DIRECTIONS do
    local dir = DIRECTIONS[i]
    if sprites[dir] then
      apply_tint_to_sprite(sprites[dir], tint, deepcopy)
    end
  end
end

local function make_tinted_icons(proto, fallback_icon, fallback_size, tint, deepcopy)
  if proto and proto.icons then
    local icons = deepcopy(proto.icons)
    for i = 1, #icons do
      icons[i].tint = deepcopy(tint)
    end
    return icons
  end
  return {
    {
      icon = (proto and proto.icon) or fallback_icon,
      icon_size = (proto and proto.icon_size) or fallback_size,
      tint = deepcopy(tint),
    },
  }
end

--- Builds the Milestone 2 prototypes (entity, item, recipe, technology) from data.raw.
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
  local base_tech = data_raw["technology"] and data_raw["technology"]["circuit-network"]

  local entity = deepcopy(base_entity)
  entity.name = "step-sequencer"
  entity.minable = { mining_time = 0.1, result = "step-sequencer" }
  entity.max_health = 150
  entity.active_energy_usage = "1kW"
  entity.fast_replaceable_group = "step-sequencer"
  entity.next_upgrade = nil
  entity.icons = make_tinted_icons(
    base_entity,
    "__base__/graphics/icons/arithmetic-combinator.png",
    64,
    M.PLACEHOLDER_TINT,
    deepcopy
  )
  entity.icon = nil
  entity.icon_size = nil
  apply_tint_to_sprite_4way(entity.sprites, M.PLACEHOLDER_TINT, deepcopy)

  local item = deepcopy(base_item)
  item.name = "step-sequencer"
  item.place_result = "step-sequencer"
  item.stack_size = 50
  item.subgroup = "circuit-network"
  item.order = "c[combinators]-d[step-sequencer]"
  item.icons = make_tinted_icons(
    base_item,
    "__base__/graphics/icons/arithmetic-combinator.png",
    64,
    M.PLACEHOLDER_TINT,
    deepcopy
  )
  item.icon = nil
  item.icon_size = nil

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
    icons = make_tinted_icons(
      base_tech,
      "__base__/graphics/technology/circuit-network.png",
      256,
      M.PLACEHOLDER_TINT,
      deepcopy
    ),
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

  return { entity, item, recipe, technology }
end

return M
