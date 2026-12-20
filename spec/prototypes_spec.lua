local step_sequencer = require("prototypes.step-sequencer")

local function deepcopy(value)
  if type(value) ~= "table" then
    return value
  end
  local copy = {}
  for k, v in pairs(value) do
    copy[deepcopy(k)] = deepcopy(v)
  end
  return copy
end

local function make_mock_data_raw()
  local function dir_layers()
    return {
      layers = {
        { filename = "__base__/graphics/entity/combinator/arithmetic-combinator.png" },
        { filename = "__base__/graphics/entity/combinator/arithmetic-combinator-shadow.png", draw_as_shadow = true },
      },
    }
  end

  return {
    ["arithmetic-combinator"] = {
      ["arithmetic-combinator"] = {
        type = "arithmetic-combinator",
        name = "arithmetic-combinator",
        icon = "__base__/graphics/icons/arithmetic-combinator.png",
        icon_size = 64,
        max_health = 150,
        active_energy_usage = "1kW",
        minable = { mining_time = 0.1, result = "arithmetic-combinator" },
        fast_replaceable_group = "arithmetic-combinator",
        sprites = {
          north = dir_layers(),
          east = dir_layers(),
          south = dir_layers(),
          west = dir_layers(),
        },
      },
    },
    ["item"] = {
      ["arithmetic-combinator"] = {
        type = "item",
        name = "arithmetic-combinator",
        icon = "__base__/graphics/icons/arithmetic-combinator.png",
        icon_size = 64,
        subgroup = "circuit-network",
        order = "c[combinators]-a[arithmetic-combinator]",
        place_result = "arithmetic-combinator",
        stack_size = 50,
      },
    },
    ["technology"] = {
      ["circuit-network"] = {
        type = "technology",
        name = "circuit-network",
        icon = "__base__/graphics/technology/circuit-network.png",
        icon_size = 256,
      },
    },
  }
end

describe("prototypes.step-sequencer", function()
  it("builds entity, item, recipe, and technology prototypes matching Factorio 2.0 spec", function()
    local data_raw = make_mock_data_raw()
    local protos = step_sequencer.build_prototypes(data_raw, deepcopy)

    assert.are.equal(4, #protos)
    local entity, item, recipe, tech = protos[1], protos[2], protos[3], protos[4]

    -- Entity assertions
    assert.are.equal("arithmetic-combinator", entity.type)
    assert.are.equal("step-sequencer", entity.name)
    assert.are.equal(150, entity.max_health)
    assert.are.equal("1kW", entity.active_energy_usage)
    assert.are.equal("step-sequencer", entity.minable.result)
    assert.are.equal("step-sequencer", entity.fast_replaceable_group)
    assert.is_nil(entity.next_upgrade)
    assert.is_nil(entity.icon)
    assert.are.same(step_sequencer.PLACEHOLDER_TINT, entity.icons[1].tint)

    -- Placeholder sprite tinting skips shadow layers and does not mutate base prototype
    for _, dir in ipairs({ "north", "east", "south", "west" }) do
      assert.are.same(step_sequencer.PLACEHOLDER_TINT, entity.sprites[dir].layers[1].tint)
      assert.is_nil(entity.sprites[dir].layers[2].tint)
      assert.is_nil(data_raw["arithmetic-combinator"]["arithmetic-combinator"].sprites[dir].layers[1].tint)
    end

    -- Item assertions
    assert.are.equal("item", item.type)
    assert.are.equal("step-sequencer", item.name)
    assert.are.equal("step-sequencer", item.place_result)
    assert.are.equal(50, item.stack_size)
    assert.are.equal("circuit-network", item.subgroup)
    assert.is_nil(item.icon)
    assert.are.same(step_sequencer.PLACEHOLDER_TINT, item.icons[1].tint)

    -- Recipe assertions (Factorio 2.0 format)
    assert.are.equal("recipe", recipe.type)
    assert.are.equal("step-sequencer", recipe.name)
    assert.is_false(recipe.enabled)
    assert.are.same({
      { type = "item", name = "advanced-circuit", amount = 2 },
      { type = "item", name = "decider-combinator", amount = 2 },
      { type = "item", name = "copper-cable", amount = 5 },
    }, recipe.ingredients)
    assert.are.same({
      { type = "item", name = "step-sequencer", amount = 1 },
    }, recipe.results)

    -- Technology assertions
    assert.are.equal("technology", tech.type)
    assert.are.equal("step-sequencer", tech.name)
    assert.are.same({ "circuit-network", "advanced-circuit" }, tech.prerequisites)
    assert.are.same({ { type = "unlock-recipe", recipe = "step-sequencer" } }, tech.effects)
  end)
end)
