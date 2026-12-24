describe("scripts.runtime", function()
  local saved_defines, saved_rendering, saved_storage, saved_script, saved_prototypes, saved_game
  local next_reg_num
  local next_grid_id = 0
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
          -- The engine copies parameters on write, so a reused buffer must not alias earlier reads.
          local copy = {}
          for pk, pv in pairs(v) do
            copy[pk] = pv
          end
          control.parameters = copy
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
      electric_networks = {},
      surface = "nauvis",
      surface_index = opts.surface_index or 1,
      force_index = opts.force_index or 1,
      position = opts.position or { x = unit_number, y = 0 },
      tags = opts.tags,
      signal_reads = 0,
      last_read_args = nil,
    }

    --- Puts the entity on one new grid per argument. Each is the energy that grid delivered in the last tick.
    function entity.set_grids(...)
      entity.electric_networks = {}
      for i, energy in ipairs({ ... }) do
        next_grid_id = next_grid_id + 1
        entity.electric_networks[i] = {
          id = next_grid_id,
          parent_network = { flow_last_tick = { total_transfer = energy } },
        }
      end
    end

    function entity.to_be_deconstructed()
      return entity.marked_for_deconstruction or false
    end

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
      controllers = { character = 1, editor = 4 },
      entity_status = {
        working = 1,
        no_power = 2,
        low_power = 14,
        frozen = 29,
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
      virtual_signal = {
        ["signal-S"] = {},
        ["signal-A"] = {},
        ["signal-R"] = {},
        ["signal-each"] = { special = true },
        ["signal-anything"] = { special = true },
        ["signal-everything"] = { special = true },
      },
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

    package.loaded["scripts.power"] = nil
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
    package.loaded["scripts.power"] = nil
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
      assert.is_false(runtime.is_valid_signal({ type = "virtual", name = "signal-each" }))
      assert.is_false(runtime.is_valid_signal({ type = "virtual", name = "signal-anything" }))
      assert.is_false(runtime.is_valid_signal({ type = "virtual", name = "signal-everything" }))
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

      -- Brownout (low_power while a grid still delivers some energy): keeps running, even if another grid is dead
      entity.status = _G.defines.entity_status.low_power
      entity.set_grids(0, 0.3)
      assert.is_true(runtime.is_entity_powered(entity))

      -- Disconnected (low_power without any grid) counts as unpowered
      entity.set_grids()
      assert.is_false(runtime.is_entity_powered(entity))

      -- Blackout on a connected grid (low_power, no energy delivered): freezes elapsed_ticks & turns off LEDs
      entity.set_grids(0)
      runtime.on_tick({ tick = 2 })
      assert.are.equal(1, entry.elapsed_ticks)
      assert.is_nil(entry.led_render_id)
      assert.is_nil(entry.screen_render_id)
      assert.are.equal(1, control.param_writes)

      -- Aquilo frozen status also pauses cleanly
      entity.status = _G.defines.entity_status.frozen
      entity.set_grids(1000)
      assert.is_false(runtime.is_entity_powered(entity))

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
        type = "blueprint",
        valid_for_write = true,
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

      entity.valid = false
      runtime.on_object_destroyed({ registration_number = reg_num })
      assert.is_nil(runtime.get_entry(51))
      assert.are.equal(51, unregistered_id)
      assert.is_false(led_obj.valid)
      assert.is_false(screen_obj.valid)
    end)

    it("keeps a sequencer revived in the tick it died, which reuses the old unit_number", function()
      local runtime = require("scripts.runtime")
      local program = { schema_version = 1, steps = { { label = "Survivor" } } }
      local original = make_mock_entity(52)
      runtime.register_entity(original, program)
      local original_reg_num = next_reg_num

      runtime.on_entity_died({ entity = original })
      original.valid = false
      local revived = make_mock_entity(52)
      runtime.on_built({ entity = revived, tags = { step_sequencer = program } })

      -- The engine reports the original's destruction only at the end of the tick.
      runtime.on_object_destroyed({ registration_number = original_reg_num })
      local entry = runtime.get_entry(52)
      assert.is_not_nil(entry)
      assert.are.equal(revived, entry.entity)
      assert.are.equal("Survivor", entry.config.steps[1].label)
    end)

    it("preserves config on death ghost, vanilla arithmetic paste, blueprint-over, and quality upgrade", function()
      local runtime = require("scripts.runtime")

      -- 1. Death -> on_post_entity_died stamps tags onto death ghost
      local doomed = make_mock_entity(71, { position = { x = 10, y = 10 } })
      runtime.register_entity(doomed, {
        schema_version = 1,
        end_behavior = "halt",
        steps = { { label = "Survive" } },
      })
      runtime.on_entity_died({ entity = doomed })
      assert.is_nil(runtime.get_entry(71))
      local death_ghost = make_mock_entity(72, {
        name = "entity-ghost",
        type = "entity-ghost",
        ghost_name = "step-sequencer",
      })
      runtime.on_post_entity_died({ unit_number = 71, ghost = death_ghost })
      assert.is_not_nil(death_ghost.tags)
      assert.are.equal("Survive", death_ghost.tags.step_sequencer.steps[1].label)

      -- 2. Vanilla arithmetic-combinator paste forces shell output restore
      local van = make_mock_entity(73, { name = "arithmetic-combinator" })
      local dst, dst_ctrl = make_mock_entity(74)
      runtime.register_entity(dst, {
        schema_version = 1,
        output_signal = { type = "virtual", name = "signal-S" },
        steps = { { label = "A" } },
      })
      local writes_before = dst_ctrl.param_writes
      runtime.on_entity_settings_pasted({ source = van, destination = dst })
      assert.are.equal(writes_before + 1, dst_ctrl.param_writes)
      assert.are.equal("signal-S", dst_ctrl.parameters.output_signal.name)

      -- 3. Blueprint stamped over live sequencer applies new tags & syncs output
      runtime.on_blueprint_settings_pasted({
        entity = dst,
        tags = {
          step_sequencer = {
            schema_version = 1,
            end_behavior = "halt",
            scan_interval = 15,
            steps = { { label = "BP1" }, { label = "BP2" } },
          },
        },
      })
      local dst_entry = runtime.get_entry(74)
      assert.are.equal("BP2", dst_entry.config.steps[2].label)
      assert.are.equal(15, dst_entry.config.scan_interval)

      -- 4. Quality fast-replace upgrade recovers config + live current_step/elapsed_ticks
      local old_q = make_mock_entity(75, { position = { x = 20, y = 20 } })
      local old_entry = runtime.register_entity(old_q, {
        schema_version = 1,
        steps = { { label = "Q1" }, { label = "Q2" } },
      })
      old_entry.current_step = 2
      old_entry.elapsed_ticks = 42
      old_q.valid = false

      local new_q = make_mock_entity(76, { position = { x = 20, y = 20 } })
      runtime.on_built({ entity = new_q })
      local new_entry = runtime.get_entry(76)
      assert.is_nil(runtime.get_entry(75))
      assert.are.equal("Q2", new_entry.config.steps[2].label)
      assert.are.equal(2, new_entry.current_step)
      assert.are.equal(42, new_entry.elapsed_ticks)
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

    it("clears stale pos_index entries and normalizes malformed fractional runtime counters", function()
      local runtime = require("scripts.runtime")
      local entity = make_mock_entity(62, { position = { x = 5, y = 6 } })
      local entry = runtime.register_entity(entity, {
        schema_version = 1,
        steps = { { label = "A" }, { label = "B" } },
      })
      _G.storage.pos_index["1:1:999:999"] = 999
      entry.current_step = 1.5
      entry.elapsed_ticks = -10

      runtime.on_configuration_changed()

      assert.is_nil(_G.storage.pos_index["1:999:999"])
      assert.are.equal(62, _G.storage.pos_index["1:5:6"])
      assert.are.equal(1, entry.current_step)
      assert.are.equal(0, entry.elapsed_ticks)
    end)

    it("fires on_entity_unregistered once and self-heals orphaned bucket entries in on_tick", function()
      local runtime = require("scripts.runtime")
      local buckets_lib = require("scripts.lib.buckets")
      local entity = make_mock_entity(63)
      runtime.register_entity(entity, { schema_version = 1, steps = { { label = "A" } } })

      local unreg_calls = 0
      runtime.on_entity_unregistered = function()
        unreg_calls = unreg_calls + 1
      end

      runtime.unregister_unit_number(63)
      runtime.unregister_unit_number(63)
      assert.are.equal(1, unreg_calls)

      -- Inject an orphaned unit_number directly into buckets and confirm on_tick heals it
      buckets_lib.add(_G.storage.buckets, 9999, 1)
      assert.are.same({ 9999 }, buckets_lib.get_active_list(_G.storage.buckets, 1, 0))
      runtime.on_tick({ tick = 0 })
      assert.are.same({}, buckets_lib.get_active_list(_G.storage.buckets, 1, 0))
      assert.are.equal(1, unreg_calls)
    end)

    it("rejects non-string quality values in is_valid_signal and defers blueprint mapping when empty", function()
      local runtime = require("scripts.runtime")
      assert.is_false(runtime.is_valid_signal({ type = "item", name = "iron-plate", quality = 123 }))

      local mapping_called = false
      runtime.on_player_setup_blueprint({
        player_index = 1,
        mapping = {
          get = function()
            mapping_called = true
            return {}
          end,
        },
      })
      assert.is_false(mapping_called)
    end)

    it("restores vanilla arithmetic-combinator parameters when pasted from a step-sequencer", function()
      local runtime = require("scripts.runtime")
      local seq = make_mock_entity(64)
      runtime.register_entity(seq, { schema_version = 1, steps = { { label = "A" } } })

      local orig_params = {
        first_signal = { type = "item", name = "iron-plate" },
        operation = "*",
        second_constant = 10,
        output_signal = { type = "item", name = "iron-plate" },
      }
      local vanilla, vanilla_ctrl = make_mock_entity(65, { name = "arithmetic-combinator" })
      vanilla.get_control_behavior = function() return vanilla_ctrl end
      vanilla.combinator_description = "Keep me"
      vanilla_ctrl.parameters = orig_params

      runtime.on_pre_entity_settings_pasted({ player_index = 1, source = seq, destination = vanilla })
      -- Simulate Factorio engine overwriting vanilla combinator with shell's 0 + 1 -> signal-S
      vanilla_ctrl.parameters = { first_constant = 0, second_constant = 1, operation = "+", output_signal = nil }
      vanilla.combinator_description = ""
      runtime.on_entity_settings_pasted({ player_index = 1, source = seq, destination = vanilla })

      assert.are.same(orig_params, vanilla_ctrl.parameters)
      assert.are.equal("Keep me", vanilla.combinator_description)
    end)

    it("rejects explicitly malformed signal types in is_valid_signal", function()
      local runtime = require("scripts.runtime")
      assert.is_false(runtime.is_valid_signal({ type = false, name = "iron-plate" }))
      assert.is_false(runtime.is_valid_signal({ type = 123, name = "iron-plate" }))
      assert.is_true(runtime.is_valid_signal({ name = "iron-plate" }))
    end)

    it("reindexes pos_index on teleport and recovers config on same-tick mined-before-built upgrade", function()
      local runtime = require("scripts.runtime")
      local e1 = make_mock_entity(68, { position = { x = 3, y = 4 } })
      local entry1 = runtime.register_entity(e1, {
        schema_version = 1,
        steps = { { label = "S1" }, { label = "S2" } },
      })
      entry1.current_step = 2
      entry1.elapsed_ticks = 55

      -- Simulate Even Pickier Dollies nudging e1 from (3,4) -> (4,4)
      e1.position = { x = 4, y = 4 }
      runtime.on_entity_teleported({ entity = e1 })
      assert.is_nil(_G.storage.pos_index["1:3:4"])
      assert.are.equal(68, _G.storage.pos_index["1:4:4"])

      -- Simulate mined-before-built quality upgrade on the same tick (tick 100)
      runtime.on_destroyed({ entity = e1, tick = 100 })
      assert.is_nil(runtime.get_entry(68))
      local e2 = make_mock_entity(69, { position = { x = 4, y = 4 } })
      runtime.on_built({ entity = e2, tick = 100 })
      local entry2 = runtime.get_entry(69)
      assert.is_not_nil(entry2)
      assert.are.equal("S2", entry2.config.steps[2].label)
      assert.are.equal(2, entry2.current_step)
      assert.are.equal(55, entry2.elapsed_ticks)
    end)

    it("tags event.record even when valid_for_write is false and falls back to cursor_record", function()
      local runtime = require("scripts.runtime")
      local live_entity = make_mock_entity(70)
      runtime.register_entity(live_entity, {
        schema_version = 1,
        end_behavior = "halt",
        steps = { { label = "ClipboardStep" } },
      })

      local written = {}
      local ro_record = {
        valid = true,
        type = "blueprint",
        valid_for_write = false,
        set_blueprint_entity_tag = function(idx, key, val)
          written[idx] = { key = key, val = val }
        end,
      }
      runtime.on_player_setup_blueprint({
        player_index = 1,
        record = ro_record,
        mapping = { get = function() return { [1] = live_entity } end },
      })
      assert.is_not_nil(written[1])
      assert.are.equal("ClipboardStep", written[1].val.steps[1].label)

      -- Fallback to player.cursor_record when event.record and event.stack are nil
      local cursor_written = {}
      _G.game = {
        get_player = function()
          return {
            valid = true,
            cursor_record = {
              valid = true,
              type = "blueprint",
              set_blueprint_entity_tag = function(idx, key, val)
                cursor_written[idx] = { key = key, val = val }
              end,
            },
          }
        end,
      }
      runtime.on_player_setup_blueprint({
        player_index = 1,
        mapping = { get = function() return { [1] = live_entity } end },
      })
      assert.is_not_nil(cursor_written[1])
      assert.are.equal("ClipboardStep", cursor_written[1].val.steps[1].label)
    end)
  end)

  describe("undo and redo", function()
    local INVERSE = { ["removed-entity"] = "built-entity", ["built-entity"] = "removed-entity" }
    local world, stack, player

    -- Fake LuaUndoRedoStack modelled on observed Factorio 2.1.28 behaviour: an item is pushed only after the
    -- triggering event returns, the opposite stack already holds the inverse item when on_undo_applied or
    -- on_redo_applied fires, and tags are not carried from one stack to the other.
    local function make_stack()
      local items = { undo = {}, redo = {} }
      local reads = { undo = 0, redo = 0 }
      local api = {}
      for _, kind in ipairs({ "undo", "redo" }) do
        api["get_" .. kind .. "_item_count"] = function()
          return #items[kind]
        end
        api["get_" .. kind .. "_item"] = function(item_index)
          reads[kind] = reads[kind] + 1
          return items[kind][item_index]
        end
        api["set_" .. kind .. "_tag"] = function(item_index, action_index, key, value)
          local act = items[kind][item_index][action_index]
          act.tags = act.tags or {}
          act.tags[key] = value
        end
      end
      return { api = api, items = items, reads = reads }
    end

    local function action(action_type, entity)
      return {
        type = action_type,
        surface_index = 1,
        target = { name = "step-sequencer", position = { x = entity.position.x, y = entity.position.y } },
      }
    end

    local function push(actions)
      table.insert(stack.items.undo, 1, actions)
    end

    -- Applies the top item of one stack the way the engine does. raise_events stands in for the entity events
    -- the engine raises before on_undo_applied / on_redo_applied.
    local function apply(from, to, handler, raise_events)
      local actions = table.remove(stack.items[from], 1)
      local inverse = {}
      for i, act in ipairs(actions) do
        inverse[i] = {
          type = INVERSE[act.type] or act.type,
          surface_index = act.surface_index,
          target = act.target,
        }
      end
      table.insert(stack.items[to], 1, inverse)
      if raise_events then
        raise_events()
      end
      handler({ player_index = 1, actions = actions })
    end

    local function undo(runtime, raise_events)
      apply("undo", "redo", runtime.on_undo_applied, raise_events)
    end

    local function redo(runtime, raise_events)
      apply("redo", "undo", runtime.on_redo_applied, raise_events)
    end

    local function program(first_label, step_count)
      local steps = { { label = first_label } }
      for i = 2, step_count do
        steps[i] = { label = "Step " .. i }
      end
      return { schema_version = 1, output_signal = { type = "virtual", name = "signal-S" }, steps = steps }
    end

    local function make_ghost(unit_number, opts)
      return make_mock_entity(unit_number, {
        name = "entity-ghost",
        type = "entity-ghost",
        ghost_name = "step-sequencer",
        position = opts.position,
        tags = opts.tags,
      })
    end

    before_each(function()
      world = {}
      stack = make_stack()
      player = {
        valid = true,
        index = 1,
        surface_index = 1,
        controller_type = 1,
        undo_redo_stack = stack.api,
        cursor_is_blueprint = false,
      }
      player.is_cursor_blueprint = function()
        return player.cursor_is_blueprint
      end
      _G.game = {
        connected_players = { player },
        get_player = function()
          return player
        end,
        surfaces = {
          [1] = {
            find_entities_filtered = function(filter)
              local names = type(filter.name) == "table" and filter.name or { filter.name }
              local found = {}
              for _, entity in ipairs(world) do
                local dx = entity.position.x - filter.position.x
                local dy = entity.position.y - filter.position.y
                for _, name in ipairs(names) do
                  if entity.name == name and dx * dx + dy * dy <= filter.radius * filter.radius then
                    found[#found + 1] = entity
                  end
                end
              end
              return found
            end,
          },
        },
      }
    end)

    it("saves a mined program on the undo item once the engine has pushed it", function()
      local runtime = require("scripts.runtime")
      local seq = make_mock_entity(80, { position = { x = 8.5, y = 9 } })
      runtime.register_entity(seq, program("Mined", 2))

      runtime.on_destroyed({ entity = seq, player_index = 1, tick = 10 })
      push({ action("removed-entity", seq) })
      runtime.on_tick({ tick = 11 })

      assert.are.equal("Mined", stack.items.undo[1][1].tags.step_sequencer.steps[1].label)
      assert.is_nil(_G.storage.pending_undo_tags)
    end)

    it("queues nothing for a hand-mined sequencer that was already marked", function()
      -- The engine records only the mark, so a second request would search older undo items for nothing.
      local runtime = require("scripts.runtime")
      local seq = make_mock_entity(94)
      runtime.register_entity(seq, program("Marked", 2))

      runtime.on_marked_for_deconstruction({ entity = seq, player_index = 1 })
      push({ action("removed-entity", seq) })
      runtime.on_tick({ tick = 1 })
      seq.marked_for_deconstruction = true
      runtime.on_destroyed({ entity = seq, player_index = 1, tick = 2 })

      assert.is_nil(_G.storage.pending_undo_tags)
      assert.are.equal("Marked", stack.items.undo[1][1].tags.step_sequencer.steps[1].label)
    end)

    it("leaves a running sequencer alone when its deconstruction mark is undone", function()
      local runtime = require("scripts.runtime")
      local seq = make_mock_entity(81)
      world[1] = seq
      local entry = runtime.register_entity(seq, program("Run", 3))
      entry.current_step = 2
      entry.elapsed_ticks = 40

      runtime.on_marked_for_deconstruction({ entity = seq, player_index = 1 })
      push({ action("removed-entity", seq) })
      runtime.on_tick({ tick = 1 })
      local elapsed = entry.elapsed_ticks
      undo(runtime)

      assert.are.equal(2, entry.current_step)
      assert.are.equal(elapsed, entry.elapsed_ticks)
    end)

    it("reads each undo item once when many sequencers are marked together", function()
      local runtime = require("scripts.runtime")
      local actions = {}
      for i = 1, 100 do
        local seq = make_mock_entity(1000 + i)
        runtime.register_entity(seq, program("Bulk " .. i, 1))
        runtime.on_marked_for_deconstruction({ entity = seq, player_index = 1 })
        actions[#actions + 1] = action("removed-entity", seq)
        actions[#actions + 1] = {
          type = "removed-entity",
          surface_index = 1,
          target = { name = "stone-wall", position = { x = 1000 + i, y = 50 } },
        }
      end
      assert.are.equal(0, stack.reads.undo)
      push(actions)
      runtime.on_tick({ tick = 1 })

      assert.are.equal(1, stack.reads.undo)
      for i = 1, 100 do
        assert.are.equal("Bulk " .. i, actions[2 * i - 1].tags.step_sequencer.steps[1].label)
        assert.is_nil(actions[2 * i].tags)
      end
    end)

    it("restores the old program when a blueprint placed over it is undone, and reapplies it on redo", function()
      local runtime = require("scripts.runtime")
      local seq = make_mock_entity(82)
      world[1] = seq
      local entry = runtime.register_entity(seq, program("Old", 2))

      runtime.on_blueprint_settings_pasted({
        entity = seq,
        player_index = 1,
        tags = { step_sequencer = program("Stamped", 3) },
      })
      push({ action("copy-entity-settings", seq) })
      runtime.on_tick({ tick = 1 })
      assert.are.equal("Stamped", entry.config.steps[1].label)

      undo(runtime)
      assert.are.equal("Old", entry.config.steps[1].label)
      assert.are.equal(2, #entry.config.steps)
      redo(runtime)
      assert.are.equal("Stamped", entry.config.steps[1].label)
    end)

    it("swaps programs through repeated undo and redo of a paste, keeping later edits", function()
      local runtime = require("scripts.runtime")
      local src = make_mock_entity(83)
      local dst = make_mock_entity(84)
      world[1], world[2] = src, dst
      runtime.register_entity(src, program("Source", 3))
      local entry = runtime.register_entity(dst, program("Original", 2))

      runtime.on_entity_settings_pasted({ player_index = 1, source = src, destination = dst })
      push({ action("copy-entity-settings", dst) })
      runtime.on_tick({ tick = 1 })
      entry.config.steps[1].label = "Edited"

      for _ = 1, 2 do
        undo(runtime)
        assert.are.equal("Original", entry.config.steps[1].label)
        redo(runtime)
        assert.are.equal("Edited", entry.config.steps[1].label)
      end
      assert.are.equal("Source", runtime.get_entry(83).config.steps[1].label)
    end)

    it("reverses pastes while the map editor is paused, when no tick runs to attach the tags", function()
      local runtime = require("scripts.runtime")
      local first, second, dst = make_mock_entity(95), make_mock_entity(96), make_mock_entity(97)
      world[1], world[2], world[3] = first, second, dst
      runtime.register_entity(first, program("First", 2))
      runtime.register_entity(second, program("Second", 2))
      local entry = runtime.register_entity(dst, program("Original", 2))
      local function label()
        return entry.config.steps[1].label
      end

      for _, src in ipairs({ first, second }) do
        runtime.on_entity_settings_pasted({ player_index = 1, source = src, destination = dst })
        push({ action("copy-entity-settings", dst) })
      end
      undo(runtime)
      assert.are.equal("First", label())
      redo(runtime)
      assert.are.equal("Second", label())
      undo(runtime)
      undo(runtime)
      assert.are.equal("Original", label())
      redo(runtime)
      assert.are.equal("First", label())
      runtime.on_tick({ tick = 1 })
      redo(runtime)
      assert.are.equal("Second", label())
    end)

    it("saves the right program on each undo item when several changes share a tick", function()
      local runtime = require("scripts.runtime")
      local first, second, dst = make_mock_entity(98), make_mock_entity(99), make_mock_entity(100)
      world[1], world[2], world[3] = first, second, dst
      runtime.register_entity(first, program("First", 2))
      runtime.register_entity(second, program("Second", 2))
      local entry = runtime.register_entity(dst, program("Original", 2))

      for _, src in ipairs({ first, second }) do
        runtime.on_entity_settings_pasted({ player_index = 1, source = src, destination = dst })
        push({ action("copy-entity-settings", dst) })
      end
      runtime.on_tick({ tick = 1 })
      undo(runtime)
      assert.are.equal("First", entry.config.steps[1].label)
      undo(runtime)
      assert.are.equal("Original", entry.config.steps[1].label)
    end)

    it("restores a ghost's program when a paste onto it is undone", function()
      local runtime = require("scripts.runtime")
      local src = make_mock_entity(85)
      local ghost = make_ghost(86, { position = { x = 2.5, y = 3 }, tags = { step_sequencer = program("Planned", 2) } })
      world[1], world[2] = src, ghost
      runtime.register_entity(src, program("Source", 3))

      runtime.on_entity_settings_pasted({ player_index = 1, source = src, destination = ghost })
      push({ action("copy-entity-settings", ghost) })
      runtime.on_tick({ tick = 1 })
      assert.are.equal("Source", ghost.tags.step_sequencer.steps[1].label)

      undo(runtime)
      assert.are.equal("Planned", ghost.tags.step_sequencer.steps[1].label)
      redo(runtime)
      assert.are.equal("Source", ghost.tags.step_sequencer.steps[1].label)
    end)

    it("saves the program on the redo item when undoing a build marks the sequencer for removal", function()
      local runtime = require("scripts.runtime")
      local seq = make_mock_entity(87)
      world[1] = seq
      runtime.register_entity(seq, program("Built", 2))
      push({ action("built-entity", seq) })

      undo(runtime, function()
        runtime.on_marked_for_deconstruction({ entity = seq, player_index = 1 })
      end)

      local redo_action = stack.items.redo[1][1]
      assert.are.equal("removed-entity", redo_action.type)
      assert.are.equal("Built", redo_action.tags.step_sequencer.steps[1].label)
    end)

    it("saves programs removed in the map editor, which raises no player index", function()
      local runtime = require("scripts.runtime")
      local seq = make_mock_entity(88)
      runtime.register_entity(seq, program("Editor", 2))

      player.controller_type = _G.defines.controllers.editor
      runtime.on_script_raised_destroy({ entity = seq, tick = 5 })
      push({ action("removed-entity", seq) })
      runtime.on_tick({ tick = 6 })
      assert.are.equal("Editor", stack.items.undo[1][1].tags.step_sequencer.steps[1].label)
      assert.is_nil(runtime.get_entry(88))

      -- Outside the editor, script removals never reach a player's undo stack.
      local other = make_mock_entity(89)
      runtime.register_entity(other, program("Script", 1))
      player.controller_type = _G.defines.controllers.character
      runtime.on_script_raised_destroy({ entity = other, tick = 7 })
      assert.is_nil(_G.storage.pending_undo_tags)
    end)

    it("makes identical shells differ before a paste without changing their output", function()
      local runtime = require("scripts.runtime")
      local src = make_mock_entity(90)
      local dst, dst_ctrl = make_mock_entity(91)
      runtime.register_entity(src, program("A", 2))
      runtime.register_entity(dst, program("B", 2))
      assert.is_nil(dst_ctrl.parameters.first_signal_networks)

      runtime.on_pre_entity_settings_pasted({ player_index = 1, source = src, destination = dst })
      assert.are.same({ red = false, green = false }, dst_ctrl.parameters.first_signal_networks)
      assert.are.equal(1, dst_ctrl.parameters.second_constant)
      assert.are.equal("signal-S", dst_ctrl.parameters.output_signal.name)

      runtime.on_entity_settings_pasted({ player_index = 1, source = src, destination = dst })
      assert.is_nil(dst_ctrl.parameters.first_signal_networks)
    end)

    it("keeps shells different for a paste that follows a blueprint within the same tick", function()
      local runtime = require("scripts.runtime")
      local src, src_ctrl = make_mock_entity(101)
      local dst, dst_ctrl = make_mock_entity(102)
      runtime.register_entity(src, program("A", 2))
      runtime.register_entity(dst, program("B", 2))

      player.cursor_is_blueprint = true
      runtime.on_pre_build({ player_index = 1 })
      runtime.on_pre_entity_settings_pasted({ player_index = 1, source = src, destination = dst })
      assert.is_nil(src_ctrl.parameters.first_signal_networks)
      assert.are.same({ red = false, green = false }, dst_ctrl.parameters.first_signal_networks)
    end)

    it("marks shells only while a blueprint is placed, on that surface, and restores them next tick", function()
      local runtime = require("scripts.runtime")
      local here, here_ctrl = make_mock_entity(92)
      local away, away_ctrl = make_mock_entity(93, { surface_index = 2 })
      runtime.register_entity(here, program("Here", 2))
      runtime.register_entity(away, program("Away", 2))
      local writes = here_ctrl.param_writes

      runtime.on_pre_build({ player_index = 1 })
      assert.are.equal(writes, here_ctrl.param_writes)

      player.cursor_is_blueprint = true
      runtime.on_pre_build({ player_index = 1 })
      assert.are.same({ red = false, green = false }, here_ctrl.parameters.first_signal_networks)
      assert.are.equal(1, here_ctrl.parameters.second_constant)
      assert.is_nil(away_ctrl.parameters.first_signal_networks)

      runtime.on_tick({ tick = 1 })
      assert.is_nil(here_ctrl.parameters.first_signal_networks)
      assert.are.equal(1, here_ctrl.parameters.second_constant)
      writes = here_ctrl.param_writes
      runtime.on_tick({ tick = 2 })
      assert.are.equal(writes, here_ctrl.param_writes)
    end)
  end)
end)
