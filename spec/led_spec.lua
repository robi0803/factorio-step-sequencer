describe("scripts.led", function()
  local saved_defines, saved_rendering, saved_game
  local created_objects

  local VALID_RENDER_KEYS = {
    sprite = true,
    color = true,
    target = true,
    x_scale = true,
    y_scale = true,
    visible = true,
  }

  local function make_mock_render_object(params)
    local target_copy = type(params.target) == "table"
      and { entity = params.target.entity, offset = params.target.offset }
      or params.target
    local raw_state = {
      valid = true,
      sprite = params.sprite,
      color = params.tint,
      target = target_copy,
      x_scale = params.x_scale,
      y_scale = params.y_scale,
      writes = 0,
    }
    local proxy = {}
    setmetatable(proxy, {
      __index = function(_, k)
        if k == "destroy" then
          return function()
            raw_state.valid = false
          end
        end
        return raw_state[k]
      end,
      __newindex = function(_, k, v)
        if not VALID_RENDER_KEYS[k] then
          error("LuaRenderObject doesn't contain key " .. tostring(k) .. ".")
        end
        if k == "target" and type(v) == "table" then
          raw_state[k] = { entity = v.entity, offset = v.offset }
        else
          raw_state[k] = v
        end
        raw_state.writes = raw_state.writes + 1
      end,
    })
    created_objects[#created_objects + 1] = proxy
    return proxy
  end

  before_each(function()
    saved_defines = _G.defines
    saved_rendering = _G.rendering
    saved_game = _G.game
    _G.game = { tick = 1 }
    created_objects = {}

    _G.defines = {
      entity_status = { working = 1, no_power = 2, low_power = 14, frozen = 29 },
      direction = { north = 0, east = 4, south = 8, west = 12 },
    }
    _G.rendering = {
      draw_sprite = function(params)
        return make_mock_render_object(params)
      end,
    }
    package.loaded["scripts.power"] = nil
    package.loaded["scripts.led"] = nil
  end)

  after_each(function()
    _G.defines = saved_defines
    _G.rendering = saved_rendering
    _G.game = saved_game
    package.loaded["scripts.power"] = nil
    package.loaded["scripts.led"] = nil
  end)

  it("maps steps 1..32 across 8 LED slots and 4 color banks", function()
    local led = require("scripts.led")
    local s1, c1 = led.step_to_led(1)
    local s8, c8 = led.step_to_led(8)
    local s9, c9 = led.step_to_led(9)
    local s17, c17 = led.step_to_led(17)
    local s25, c25 = led.step_to_led(25)

    assert.are.equal(1, s1)
    assert.are.equal(8, s8)
    assert.are.same(c1, c8) -- Green bank

    assert.are.equal(1, s9)
    assert.are_not.same(c1, c9) -- Blue bank

    assert.are.equal(1, s17)
    assert.are_not.same(c9, c17) -- Amber bank

    assert.are.equal(1, s25)
    assert.are.same({ r = 1.0, g = 1.0, b = 1.0, a = 1.0 }, c25) -- White bank
  end)

  it("updates LuaRenderObject.color and target in place on rotation and step changes without .tint errors", function()
    local led = require("scripts.led")
    local entity = {
      valid = true,
      status = _G.defines.entity_status.working,
      direction = _G.defines.direction.north,
      surface = "nauvis",
    }
    local entry = {
      entity = entity,
      current_step = 1,
    }

    -- Initial draw
    led.sync(entry, false)
    assert.is_not_nil(entry.screen_render_id)
    assert.is_not_nil(entry.led_render_id)
    assert.are.equal("step-sequencer-screen-1", entry.screen_render_id.sprite)

    -- Steady-state no-op check (zero C++ writes)
    local prev_screen_writes = entry.screen_render_id.writes
    local prev_led_writes = entry.led_render_id.writes
    led.sync(entry, false)
    assert.are.equal(prev_screen_writes, entry.screen_render_id.writes)
    assert.are.equal(prev_led_writes, entry.led_render_id.writes)

    -- Rotate entity (reproduces on_player_rotated_entity in-place update)
    entity.direction = _G.defines.direction.east
    led.sync(entry, true)
    assert.are.same({ -0.04, -0.3563 }, entry.screen_render_id.target.offset)

    -- Advance to step 9 (Blue bank)
    entry.current_step = 9
    led.sync(entry, false)
    assert.are.equal("step-sequencer-screen-9", entry.screen_render_id.sprite)

    -- Disabled state (step 0): LED destroyed, dim staircase screen-0 shown
    entry.current_step = 0
    led.sync(entry, false)
    assert.is_nil(entry.led_render_id)
    assert.are.equal("step-sequencer-screen-0", entry.screen_render_id.sprite)

    -- Unpowered state (disconnected low_power): both screen and LED dark
    entity.status = _G.defines.entity_status.low_power
    entity.electric_networks = {}
    led.sync(entry, false)
    assert.is_nil(entry.led_render_id)
    assert.is_nil(entry.screen_render_id)
  end)
end)
