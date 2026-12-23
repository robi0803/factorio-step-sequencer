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

  local base_arith = {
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
  }
  local op_fields = {
    "plus_symbol_sprites", "minus_symbol_sprites", "multiply_symbol_sprites",
    "divide_symbol_sprites", "modulo_symbol_sprites", "power_symbol_sprites",
    "left_shift_symbol_sprites", "right_shift_symbol_sprites",
    "and_symbol_sprites", "or_symbol_sprites", "xor_symbol_sprites",
  }
  for i = 1, #op_fields do
    base_arith[op_fields[i]] = {
      north = { filename = "__base__/graphics/entity/combinator/arithmetic-combinator-displays.png" },
    }
  end

  return {
    ["arithmetic-combinator"] = {
      ["arithmetic-combinator"] = base_arith,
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
  it("builds entity, item, recipe, technology, and 34 LED/screen sprite prototypes", function()
    local data_raw = make_mock_data_raw()
    local protos = step_sequencer.build_prototypes(data_raw, deepcopy)

    -- 4 core prototypes + 1 LED sprite + 33 screen sprites (0..32) = 38 total
    assert.are.equal(38, #protos)
    local entity, item, recipe, tech = protos[1], protos[2], protos[3], protos[4]

    -- Entity assertions
    assert.are.equal("arithmetic-combinator", entity.type)
    assert.are.equal("step-sequencer", entity.name)
    assert.are.equal(150, entity.max_health)
    assert.are.equal("1kW", entity.active_energy_usage)
    assert.are.equal("step-sequencer", entity.minable.result)
    assert.are.equal("step-sequencer", entity.fast_replaceable_group)
    assert.is_nil(entity.next_upgrade)
    assert.are.equal("__step-sequencer__/graphics/icons/step-sequencer.png", entity.icon)
    assert.are.equal(64, entity.icon_size)

    -- Custom 4-direction Blender sprite & shadow sheets (base prototype untouched)
    local expected_dir_idx = { north = 0, east = 1, south = 2, west = 3 }
    for dir, dir_idx in pairs(expected_dir_idx) do
      local layers = entity.sprites[dir].layers
      assert.are.equal("__step-sequencer__/graphics/entity/step-sequencer.png", layers[1].filename)
      assert.are.equal(dir_idx * 160, layers[1].x)
      assert.are.equal(160, layers[1].width)
      assert.are.equal(0.5, layers[1].scale)
      assert.are.same({ 0, 0.1875 }, layers[1].shift)
      assert.are.same({ 0, 0.1875 }, layers[2].shift)
      assert.are.equal("__step-sequencer__/graphics/entity/step-sequencer-shadow.png", layers[2].filename)
      assert.are.equal(dir_idx * 192, layers[2].x)
      assert.are.equal(192, layers[2].width)
      assert.is_true(layers[2].draw_as_shadow)
      assert.are.equal("__core__/graphics/empty.png", entity.plus_symbol_sprites[dir].filename)
      assert.are.equal("__core__/graphics/empty.png", entity.multiply_symbol_sprites[dir].filename)
      assert.are.equal("__core__/graphics/empty.png", entity.xor_symbol_sprites[dir].filename)
      assert.are.equal("__core__/graphics/empty.png", entity.activity_led_sprites[dir].filename)
      assert.are.equal(
        "__base__/graphics/entity/combinator/arithmetic-combinator-displays.png",
        data_raw["arithmetic-combinator"]["arithmetic-combinator"].multiply_symbol_sprites.north.filename
      )
      assert.are.equal(
        "__base__/graphics/entity/combinator/arithmetic-combinator.png",
        data_raw["arithmetic-combinator"]["arithmetic-combinator"].sprites[dir].layers[1].filename
      )
    end

    -- Item assertions
    assert.are.equal("item", item.type)
    assert.are.equal("step-sequencer", item.name)
    assert.are.equal("step-sequencer", item.place_result)
    assert.are.equal(50, item.stack_size)
    assert.are.equal(20000, item.weight)
    assert.are.equal("circuit-network", item.subgroup)
    assert.are.equal("c[combinators]-ca[step-sequencer]", item.order)
    assert.are.equal("__step-sequencer__/graphics/icons/step-sequencer.png", item.icon)
    assert.are.equal(64, item.icon_size)

    -- Recipe assertions (Factorio 2.0/2.1 format)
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
    assert.are.equal("__step-sequencer__/graphics/technology/step-sequencer.png", tech.icon)
    assert.are.equal(256, tech.icon_size)
    assert.are.same({ "circuit-network", "advanced-circuit" }, tech.prerequisites)
    assert.are.same({ { type = "unlock-recipe", recipe = "step-sequencer" } }, tech.effects)

    -- LED and screen overlay sprite assertions
    assert.are.equal("sprite", protos[5].type)
    assert.are.equal("step-sequencer-led", protos[5].name)
    assert.is_true(protos[5].draw_as_glow)
    assert.are.equal("step-sequencer-screen-0", protos[6].name)
    assert.is_false(protos[6].draw_as_glow)
    assert.are.equal(0, protos[6].x)
    assert.are.equal("step-sequencer-screen-32", protos[38].name)
    assert.is_true(protos[38].draw_as_glow)
    assert.are.equal(32 * 30, protos[38].x)
  end)
end)
