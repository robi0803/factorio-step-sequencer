describe("scripts.power", function()
  local saved_defines, saved_game
  local power

  before_each(function()
    saved_defines, saved_game = _G.defines, _G.game
    _G.defines = { entity_status = { working = 1, no_power = 2, low_power = 14, frozen = 29 } }
    _G.game = { tick = 1 }
    package.loaded["scripts.power"] = nil
    power = require("scripts.power")
  end)

  after_each(function()
    _G.defines, _G.game = saved_defines, saved_game
    package.loaded["scripts.power"] = nil
  end)

  --- A grid that delivered `energy` joules in the last tick, and counts how often its flow is read.
  local function make_grid(id, energy)
    local grid = { id = id, reads = 0, energy = energy }
    grid.parent_network = setmetatable({}, {
      __index = function(_, key)
        assert.are.equal("flow_last_tick", key)
        grid.reads = grid.reads + 1
        return { total_transfer = grid.energy }
      end,
    })
    return grid
  end

  local function entity(status, ...)
    return { status = _G.defines.entity_status[status], electric_networks = { ... } }
  end

  it("tells a brownout from a blackout, which share the low_power status", function()
    assert.is_true(power.is_powered(entity("low_power", make_grid(1, 0.3))))
    assert.is_false(power.is_powered(entity("low_power", make_grid(2, 0))))
    assert.is_false(power.is_powered(entity("low_power")))
    assert.is_true(power.is_powered(entity("low_power", make_grid(3, 0), make_grid(4, 5))))
  end)

  it("trusts every other status without reading the grid", function()
    local grid = make_grid(1, 0)
    assert.is_true(power.is_powered(entity("working", grid)))
    assert.is_false(power.is_powered(entity("no_power", grid)))
    assert.is_false(power.is_powered(entity("frozen", grid)))
    assert.are.equal(0, grid.reads)
  end)

  it("reads a shared grid once per tick and notices when it dies or recovers", function()
    local grid = make_grid(1, 5)
    local first, second = entity("low_power", grid), entity("low_power", grid)
    assert.is_true(power.is_powered(first))
    assert.is_true(power.is_powered(second))
    assert.are.equal(1, grid.reads)

    grid.energy = 0
    _G.game.tick = 2
    assert.is_false(power.is_powered(first))
    assert.is_false(power.is_powered(second))
    assert.are.equal(2, grid.reads)

    grid.energy = 5
    _G.game.tick = 3
    assert.is_true(power.is_powered(first))
  end)
end)
