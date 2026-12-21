describe("scripts.runtime", function()
  local saved_defines, saved_rendering, saved_storage, saved_script, saved_prototypes, saved_game
  local next_reg_num
  local mock_surfaces

  local function make_mock_render_object(params)
    local obj = {
      valid = true,
      sprite = params.sprite,
      color = params.tint,
      target = params.target,
      x_scale = params.x_scale,
      y_scale = params.y_scale,
    }
    function obj.destroy()
      obj.valid = false
    end
    return obj
  end

  local function make_mock_entity(unit_number, opts)
    opts = opts or {}
    local control = {
      valid = true,
      parameters = nil,
      param_writes = 0,
    }
    local control_proxy = setmetatable({}, {
      __index = control,
      __newindex = function(_, k, v)
        if k == "parameters" then
          control.parameters = v
          control.param_writes = control.param_writes + 1
        else
          control[k] = v
        end
      end,
    })

    local signals = opts.signals or {}
    local entity = {
      valid = true,
      name = opts.name or "step-sequencer",
      type = opts.type or "arithmetic-combinator",
      ghost_name = opts.ghost_name,
      unit_number = unit_number,
      direction = opts.direction or _G.defines.direction.north,
      status = opts.status or _G.defines.entity_status.working,
      surface = "nauvis",
      tags = opts.tags,
      signal_reads = 0,
      last_read_args = nil,
    }

    function entity.get_or_create_control_behavior()
      return control_proxy
    end

    function entity.get_signal(sig, wire_a, wire_b)
      entity.signal_reads = entity.signal_reads + 1
      entity.last_read_args = { sig = sig, wire_a = wire_a, wire_b = wire_b }
      local key = sig.name .. "@" .. (sig.quality or "normal")
      local s = signals[key]
      if not s then
        return 0
      end
      local total = 0
      if wire_a == _G.defines.wire_connector_id.combinator_input_red
        or wire_b == _G.defines.wire_connector_id.combinator_input_red
      then
        total = total + (s.red or 0)
      end
      if wire_a == _G.defines.wire_connector_id.combinator_input_green
        or wire_b == _G.defines.wire_connector_id.combinator_input_green
      then
        total = total + (s.green or 0)
      end
      return total
    end

    return entity, control
  end

  before_each(function()
    saved_defines = _G.defines
    saved_rendering = _G.rendering
    saved_storage = _G.storage
    saved_script = _G.script
    saved_prototypes = _G.prototypes
    saved_game = _G.game
    next_reg_num = 100
    mock_surfaces = {}

    _G.defines = {
      wire_connector_id = {
        combinator_input_red = 1,
        combinator_input_green = 2,
        combinator_output_red = 3,
        combinator_output_green = 4,
      },
      entity_status = {
        working = 1,
        no_power = 2,
        low_power = 14,
      },
      direction = {
        north = 0,
        east = 4,
        south = 8,
        west = 12,
      },
    }
    _G.rendering = {
      draw_sprite = function(params)
        return make_mock_render_object(params)
      end,
    }
    _G.storage = {}
    _G.script = {
      register_on_object_destroyed = function()
        next_reg_num = next_reg_num + 1
        return next_reg_num
      end,
    }
    _G.prototypes = {
      item = { ["iron-plate"] = {}, ["copper-plate"] = {} },
      fluid = { ["water"] = {} },
      virtual_signal = { ["signal-S"] = {}, ["signal-A"] = {}, ["signal-R"] = {} },
      entity = { ["stone-furnace"] = {} },
      recipe = { ["iron-gear-wheel"] = {} },
      space_location = { ["nauvis"] = {} },
      asteroid_chunk = { ["metallic-asteroid-chunk"] = {} },
      quality = { ["normal"] = {}, ["legendary"] = {} },
    }
    _G.game = {
      surfaces = mock_surfaces,
      get_player = function()
        return nil
      end,
    }

    package.loaded["scripts.led"] = nil
    package.loaded["scripts.runtime"] = nil
  end)

  after_each(function()
    _G.defines = saved_defines
    _G.rendering = saved_rendering
    _G.storage = saved_storage
    _G.script = saved_script
    _G.prototypes = saved_prototypes
    _G.game = saved_game
    package.loaded["scripts.led"] = nil
    package.loaded["scripts.runtime"] = nil
  end)

  describe("is_valid_signal", function()
    it("validates all Factorio 2.x signal types and rejects removed prototypes or qualities", function()
      local runtime = require("scripts.runtime")
      assert.is_true(runtime.is_valid_signal({ type = "item", name = "iron-plate", quality = "legendary" }))
      assert.is_true(runtime.is_valid_signal({ type = "fluid", name = "water" }))
      assert.is_true(runtime.is_valid_signal({ type = "virtual", name = "signal-S" }))
      assert.is_true(runtime.is_valid_signal({ type = "entity", name = "stone-furnace" }))
      assert.is_true(runtime.is_valid_signal({ type = "recipe", name = "iron-gear-wheel" }))
      assert.is_true(runtime.is_valid_signal({ type = "space-location", name = "nauvis" }))
      assert.is_true(runtime.is_valid_signal({ type = "asteroid-chunk", name = "metallic-asteroid-chunk" }))
      assert.is_true(runtime.is_valid_signal({ type = "quality", name = "legendary" }))

      assert.is_false(runtime.is_valid_signal({ type = "item", name = "removed-mod-item" }))
      assert.is_false(runtime.is_valid_signal({ type = "item", name = "iron-plate", quality = "mythic" }))
      assert.is_false(runtime.is_valid_signal({ type = "unknown", name = "iron-plate" }))
      assert.is_false(runtime.is_valid_signal(nil))
    end)
  end)

  describe("on_tick hot path and dirty-flag output guard", function()
    it("skips redundant control.parameters writes on steady-state ticks and freezes on no_power", function()
      local runtime = require("scripts.runtime")
      local signals = { ["signal-A@normal"] = { red = 0, green = 0 } }
      local entity, control = make_mock_entity(10, { signals = signals })

      local entry = runtime.register_entity(entity, {
        schema_version = 1,
        output_signal = { type = "virtual", name = "signal-S" },
        end_behavior = "loop",
        scan_interval = 1,
        steps = {
          { trigger = { mode = "time", duration_ticks = 2 } },
          {
            trigger = {
              mode = "circuit",
              condition = {
                left_signal = { type = "virtual", name = "signal-A" },
                left_wire = "both",
                comparator = ">",
                right_type = "constant",
                right_constant = 0,
              },
            },
          },
        },
      })

      -- Initial registration writes output once (step 1 -> signal-S = 1)
      assert.are.equal(1, control.param_writes)
      assert.are.equal(1, control.parameters.second_constant)
      assert.are.equal("signal-S", control.parameters.output_signal.name)

      -- Tick 1: elapsed becomes 1 (< 2), no step change -> ZERO control.parameters writes
      runtime.on_tick({ tick = 1 })
      assert.are.equal(1, entry.current_step)
      assert.are.equal(1, entry.elapsed_ticks)
      assert.are.equal(1, control.param_writes)

      -- Power loss (including Factorio 2.x disconnected residual-energy low_power): freezes elapsed_ticks & LEDs
      entity.status = _G.defines.entity_status.low_power
      runtime.on_tick({ tick = 2 })
      assert.are.equal(1, entry.elapsed_ticks)
      assert.is_nil(entry.led_render_id)
      assert.is_nil(entry.screen_render_id)
      assert.are.equal(1, control.param_writes)

      -- Power restored: tick 3 advances 1 -> 2, writes control.parameters once
      entity.status = _G.defines.entity_status.working
      runtime.on_tick({ tick = 3 })
      assert.are.equal(2, entry.current_step)
      assert.are.equal(0, entry.elapsed_ticks)
      assert.are.equal(2, control.param_writes)
      assert.are.equal(2, control.parameters.second_constant)
      assert.is_not_nil(entry.led_render_id)

      -- Step 2 ("both" wire mode) passes BOTH input connectors in a single get_signal call
      signals["signal-A@normal"].green = 5
      runtime.on_tick({ tick = 4 })
      assert.are.equal(1, entry.current_step)
      assert.are.equal(1, entity.signal_reads)
      assert.are.equal(_G.defines.wire_connector_id.combinator_input_red, entity.last_read_args.wire_a)
      assert.are.equal(_G.defines.wire_connector_id.combinator_input_green, entity.last_read_args.wire_b)
    end)

    it("polls non-1t sequencers only on their deterministic bucket ticks", function()
      local runtime = require("scripts.runtime")
      local entity = make_mock_entity(7, { signals = {} })
      local entry = runtime.register_entity(entity, {
        schema_version = 1,
        scan_interval = 5,
        steps = { { trigger = { mode = "time", duration_ticks = 10 } } },
      })

      -- unit_number = 7, interval = 5 -> active when (tick + 7) % 5 == 0 -> tick = 3, 8
      for tick = 0, 7 do
        runtime.on_tick({ tick = tick })
      end
      assert.are.equal(5, entry.elapsed_ticks)
    end)
  end)

  describe("blueprints, ghosts, copy-paste, cloning, and destruction", function()
    it("serializes live sequencers into blueprints and preserves unbuilt ghost tags verbatim", function()
      local runtime = require("scripts.runtime")
      local live_entity = make_mock_entity(21)
      local entry = runtime.register_entity(live_entity, {
        schema_version = 1,
        end_behavior = "halt",
        scan_interval = 15,
        steps = { { label = "Stage 1" }, { label = "Stage 2" } },
      })
      entry.current_step = 2
      entry.elapsed_ticks = 99

      local ghost_entity = make_mock_entity(22, {
        name = "entity-ghost",
        type = "entity-ghost",
        ghost_name = "step-sequencer",
        tags = { step_sequencer = { schema_version = 1, steps = { { label = "Ghost Only" } } } },
      })

      local written_tags = {}
      local bp_record = {
        valid = true,
        is_blueprint = true,
        set_blueprint_entity_tag = function(index, key, val)
          written_tags[index] = { key = key, val = val }
        end,
      }

      runtime.on_player_setup_blueprint({
        record = bp_record,
        mapping = {
          get = function()
            return { [1] = live_entity, [2] = ghost_entity }
          end,
        },
      })

      -- Live entity gets clean config without runtime fields; ghost entity is skipped untouched
      assert.is_not_nil(written_tags[1])
      assert.are.equal("step_sequencer", written_tags[1].key)
      assert.are.equal("halt", written_tags[1].val.end_behavior)
      assert.is_nil(written_tags[1].val.current_step)
      assert.is_nil(written_tags[1].val.elapsed_ticks)
      assert.is_nil(written_tags[2])

      -- Reviving a new entity from those tags starts fresh at Step 1 and is isolated by value
      local revived = make_mock_entity(23)
      runtime.on_built({ entity = revived, tags = { step_sequencer = written_tags[1].val } })
      local revived_entry = runtime.get_entry(23)
      assert.are.equal(1, revived_entry.current_step)
      assert.are.equal(0, revived_entry.elapsed_ticks)
      entry.config.steps[1].label = "Changed Live"
      assert.are.equal("Stage 1", revived_entry.config.steps[1].label)
    end)

    it("copies settings live->live, live->ghost, and ghost->live with bucket sync and reset", function()
      local runtime = require("scripts.runtime")
      local pasted_unit = nil
      runtime.on_entity_config_pasted = function(u)
        pasted_unit = u
      end

      local src = make_mock_entity(31)
      runtime.register_entity(src, {
        schema_version = 1,
        scan_interval = 30,
        end_behavior = "halt",
        steps = { { label = "Alpha" }, { label = "Beta" } },
      })

      local dst = make_mock_entity(32)
      local dst_entry = runtime.register_entity(dst, {
        schema_version = 1,
        scan_interval = 1,
        steps = { { label = "Old" } },
      })
      dst_entry.elapsed_ticks = 45

      -- Live -> Live
      runtime.on_entity_settings_pasted({ source = src, destination = dst })
      assert.are.equal(32, pasted_unit)
      assert.are.equal(30, dst_entry.config.scan_interval)
      assert.are.equal(1, dst_entry.current_step)
      assert.are.equal(0, dst_entry.elapsed_ticks)
      assert.are.equal("Alpha", dst_entry.config.steps[1].label)

      -- Live -> Ghost
      local ghost = make_mock_entity(33, {
        name = "entity-ghost",
        type = "entity-ghost",
        ghost_name = "step-sequencer",
      })
      runtime.on_entity_settings_pasted({ source = src, destination = ghost })
      assert.is_not_nil(ghost.tags)
      assert.are.equal("Beta", ghost.tags.step_sequencer.steps[2].label)

      -- Ghost -> Live
      local dst2 = make_mock_entity(34)
      runtime.register_entity(dst2, nil)
      runtime.on_entity_settings_pasted({ source = ghost, destination = dst2 })
      local dst2_entry = runtime.get_entry(34)
      assert.are.equal(2, #dst2_entry.config.steps)
      assert.are.equal(1, dst2_entry.current_step)
    end)

    it("clones both config and runtime state (current_step, elapsed_ticks) isolated by value", function()
      local runtime = require("scripts.runtime")
      local src = make_mock_entity(41)
      local src_entry = runtime.register_entity(src, {
        schema_version = 1,
        steps = { { label = "S1" }, { label = "S2" } },
      })
      src_entry.current_step = 2
      src_entry.elapsed_ticks = 123

      local dst = make_mock_entity(42)
      runtime.on_entity_cloned({ source = src, destination = dst })
      local dst_entry = runtime.get_entry(42)
      assert.are.equal(2, dst_entry.current_step)
      assert.are.equal(123, dst_entry.elapsed_ticks)
      src_entry.config.steps[1].label = "Edited"
      assert.are.equal("S1", dst_entry.config.steps[1].label)
    end)

    it("cleans up storage, buckets, render objects, and GUI hooks on object destruction", function()
      local runtime = require("scripts.runtime")
      local unregistered_id = nil
      runtime.on_entity_unregistered = function(u)
        unregistered_id = u
      end

      local entity = make_mock_entity(51)
      local entry = runtime.register_entity(entity, {
        schema_version = 1,
        steps = { { label = "S1" } },
      })
      local reg_num = next_reg_num
      local led_obj = entry.led_render_id
      local screen_obj = entry.screen_render_id

      runtime.on_object_destroyed({ registration_number = reg_num })
      assert.is_nil(runtime.get_entry(51))
      assert.are.equal(51, unregistered_id)
      assert.is_false(led_obj.valid)
      assert.is_false(screen_obj.valid)
    end)
  end)

  describe("on_configuration_changed migration", function()
    it("sanitizes removed-mod signals while preserving valid runtime state and rebuilding buckets", function()
      local runtime = require("scripts.runtime")
      local entity, control = make_mock_entity(61)
      local entry = runtime.register_entity(entity, {
        schema_version = 1,
        output_signal = { type = "virtual", name = "signal-S" },
        steps = {
          { label = "One" },
          {
            label = "Two",
            trigger = {
              mode = "circuit",
              condition = {
                left_signal = { type = "item", name = "iron-plate" },
                left_wire = "red",
                comparator = ">",
                right_type = "constant",
                right_constant = 10,
              },
            },
          },
        },
      })
      entry.current_step = 2
      entry.elapsed_ticks = 77

      -- Simulate mod removal removing iron-plate and signal-S
      _G.prototypes.item["iron-plate"] = nil
      _G.prototypes.virtual_signal["signal-S"] = nil

      runtime.on_configuration_changed()

      assert.is_nil(entry.config.output_signal)
      assert.is_nil(entry.config.steps[2].trigger)
      -- Valid runtime progress is preserved across migration
      assert.are.equal(2, entry.current_step)
      assert.are.equal(77, entry.elapsed_ticks)
      -- Shell output is cleared safely when output_signal was stripped
      assert.is_nil(control.parameters.output_signal)
    end)
  end)
end)
