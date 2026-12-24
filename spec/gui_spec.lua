describe("scripts.gui", function()
  local saved_defines, saved_rendering, saved_storage, saved_script, saved_prototypes, saved_game, saved_helpers
  local players

  local function make_widget(spec, parent)
    local style_tbl = { name = spec.style }
    local raw = {
      valid = true,
      type = spec.type,
      name = spec.name,
      caption = spec.caption,
      tooltip = spec.tooltip,
      sprite = spec.sprite,
      text = spec.text or "",
      state = spec.state,
      selected_index = spec.selected_index,
      switch_state = spec.switch_state,
      elem_value = spec.signal,
      tags = spec.tags,
      visible = true,
      enabled = spec.enabled ~= false,
      style = style_tbl,
      children = {},
      parent = parent,
      clear_calls = 0,
      scrolled_to = nil,
    }
    local w = setmetatable({}, {
      __index = raw,
      __newindex = function(_, k, v)
        if k == "style" and type(v) == "string" then
          style_tbl.name = v
        else
          raw[k] = v
        end
      end,
    })
    function raw.add(child_spec)
      local c = make_widget(child_spec, w)
      raw.children[#raw.children + 1] = c
      if c.name then
        raw[c.name] = c
      end
      return c
    end
    function raw.clear()
      raw.clear_calls = raw.clear_calls + 1
      for i = 1, #raw.children do
        local c = raw.children[i]
        c.valid = false
        if c.name and raw[c.name] == c then
          raw[c.name] = nil
        end
      end
      raw.children = {}
    end
    function raw.destroy()
      raw.valid = false
      if parent and raw.name and parent[raw.name] == w then
        parent[raw.name] = nil
      end
    end
    function raw.force_auto_center() end
    function raw.bring_to_front() end
    function raw.focus() end
    function raw.select_all() end
    function raw.scroll_to_element(el, mode)
      raw.scrolled_to = { element = el, mode = mode }
    end
    return w
  end

  local function make_player(index)
    local screen = make_widget({ type = "flow", name = "screen" }, nil)
    local p = {
      index = index,
      valid = true,
      opened = nil,
      gui = { screen = screen },
      flying_texts = {},
    }
    function p.create_local_flying_text(args)
      p.flying_texts[#p.flying_texts + 1] = args
    end
    players[index] = p
    return p
  end

  local function make_entity(unit_number, opts)
    opts = opts or {}
    local control = { valid = true, parameters = nil }
    local networks = opts.networks or {}
    local entity = {
      valid = true,
      name = opts.name or "step-sequencer",
      type = opts.type or "arithmetic-combinator",
      ghost_name = opts.ghost_name,
      unit_number = unit_number,
      direction = _G.defines.direction.north,
      status = _G.defines.entity_status.working,
      surface = "nauvis",
      surface_index = 1,
      force_index = 1,
      position = { x = unit_number, y = 0 },
    }
    function entity.get_or_create_control_behavior()
      return control
    end
    function entity.get_signal()
      return 0
    end
    function entity.get_circuit_network(wire_id)
      return networks[wire_id]
    end
    return entity
  end

  before_each(function()
    saved_defines = _G.defines
    saved_rendering = _G.rendering
    saved_storage = _G.storage
    saved_script = _G.script
    saved_prototypes = _G.prototypes
    saved_game = _G.game
    saved_helpers = _G.helpers
    players = {}

    _G.defines = {
      wire_connector_id = {
        combinator_input_red = 1,
        combinator_input_green = 2,
        combinator_output_red = 3,
        combinator_output_green = 4,
      },
      controllers = { character = 1, editor = 4 },
      entity_status = { working = 1, no_power = 2, low_power = 14, frozen = 29 },
      direction = { north = 0, east = 4, south = 8, west = 12 },
    }
    _G.rendering = {
      draw_sprite = function(params)
        local o = { valid = true, sprite = params.sprite, color = params.tint, target = params.target }
        function o.destroy() o.valid = false end
        return o
      end,
    }
    _G.storage = {}
    local next_reg = 1
    _G.script = {
      register_on_object_destroyed = function()
        next_reg = next_reg + 1
        return next_reg
      end,
    }
    _G.prototypes = {
      item = { ["iron-plate"] = {}, ["copper-plate"] = {} },
      fluid = {},
      virtual_signal = {
        ["signal-S"] = {},
        ["signal-A"] = {},
        ["signal-each"] = { special = true },
      },
      entity = {},
      recipe = {},
      space_location = {},
      asteroid_chunk = {},
      quality = { ["normal"] = {} },
    }
    _G.game = {
      surfaces = {},
      get_player = function(idx)
        return players[idx]
      end,
    }
    _G.helpers = {
      is_valid_sprite_path = function()
        return true
      end,
    }

    package.loaded["scripts.power"] = nil
    package.loaded["scripts.led"] = nil
    package.loaded["scripts.runtime"] = nil
    package.loaded["scripts.gui"] = nil
  end)

  after_each(function()
    _G.defines = saved_defines
    _G.rendering = saved_rendering
    _G.storage = saved_storage
    _G.script = saved_script
    _G.prototypes = saved_prototypes
    _G.game = saved_game
    _G.helpers = saved_helpers
    package.loaded["scripts.power"] = nil
    package.loaded["scripts.led"] = nil
    package.loaded["scripts.runtime"] = nil
    package.loaded["scripts.gui"] = nil
  end)

  it("drafts time-field edits safely and never commits empty or zero values mid-typing", function()
    local runtime = require("scripts.runtime")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local ent = make_entity(101)
    local entry = runtime.register_entity(ent, {
      schema_version = 1,
      steps = { { trigger = { mode = "time", duration_ticks = 300 } } },
    })

    gui.open_for_player(p1, entry)
    local st = _G.storage.open_guis[1]
    local tf = st.row_time_tfs[1]

    -- Clearing textfield mid-edit does NOT clobber live 300-tick duration
    tf.text = ""
    gui.on_gui_text_changed({ player_index = 1, element = tf })
    assert.are.equal(300, entry.config.steps[1].trigger.duration_ticks)

    -- Confirming empty restores valid text and keeps 300 ticks
    gui.on_gui_confirmed({ player_index = 1, element = tf })
    assert.are.equal(300, entry.config.steps[1].trigger.duration_ticks)
    assert.are.equal("5", tf.text)

    -- Typing "30" and confirming commits 30s = 1800 ticks
    tf.text = "30"
    gui.on_gui_text_changed({ player_index = 1, element = tf })
    assert.are.equal(300, entry.config.steps[1].trigger.duration_ticks)
    gui.on_gui_confirmed({ player_index = 1, element = tf })
    assert.are.equal(1800, entry.config.steps[1].trigger.duration_ticks)

    -- Pending valid draft flushes cleanly on window close
    tf.text = "10"
    gui.on_gui_text_changed({ player_index = 1, element = tf })
    gui.close_for_player(1)
    assert.are.equal(600, entry.config.steps[1].trigger.duration_ticks)
  end)

  it("resets elapsed_ticks when changing the active step trigger mode and preserves scroll", function()
    local runtime = require("scripts.runtime")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local ent = make_entity(102)
    local entry = runtime.register_entity(ent, {
      schema_version = 1,
      steps = { {}, {} },
    })
    entry.current_step = 1
    entry.elapsed_ticks = 9999

    gui.open_for_player(p1, entry)
    local dd = make_widget({
      type = "drop-down",
      selected_index = 3,
      tags = { ss_action = "trigger_mode", ss_step = 1 },
    })
    gui.on_gui_selection_state_changed({ player_index = 1, element = dd })

    assert.are.equal("time", entry.config.steps[1].trigger.mode)
    assert.are.equal(0, entry.elapsed_ticks)
    assert.is_not_nil(_G.storage.open_guis[1].steps_scroll.scrolled_to)
  end)

  it("keeps newly added Global Reset inactive until a signal is chosen", function()
    local runtime = require("scripts.runtime")
    local evaluator = require("scripts.lib.evaluator")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local ent = make_entity(103)
    local entry = runtime.register_entity(ent, {
      schema_version = 1,
      steps = { {}, {} },
    })
    entry.current_step = 2

    gui.open_for_player(p1, entry)
    local btn = make_widget({ type = "button", tags = { ss_action = "set_reset" } })
    gui.on_gui_click({ player_index = 1, element = btn })

    assert.is_not_nil(entry.config.reset_condition)
    assert.is_nil(entry.config.reset_condition.left_signal)
    -- Must NOT reset active step 2 while left_signal is unconfigured
    local changed = evaluator.evaluate_tick(entry, true, function() return 100 end)
    assert.is_false(changed)
    assert.are.equal(2, entry.current_step)
  end)

  it("syncs other open viewers in multiplayer and updates connection tooltips in place", function()
    local runtime = require("scripts.runtime")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local p2 = make_player(2)

    local red_signals = { { signal = { type = "virtual", name = "signal-A" }, count = 5 } }
    local ent = make_entity(104, {
      networks = {
        [1] = { network_id = 42, signals = red_signals },
      },
    })
    local entry = runtime.register_entity(ent, {
      schema_version = 1,
      end_behavior = "loop",
      steps = { {} },
    })

    gui.open_for_player(p1, entry)
    gui.open_for_player(p2, entry)
    local p2_frame_before = _G.storage.open_guis[2].frame

    -- Player 1 switches Auto-loop Off -> Player 2's GUI is rebuilt in sync
    local sw = make_widget({
      type = "switch",
      switch_state = "left",
      tags = { ss_action = "end_behavior" },
    })
    gui.on_gui_switch_state_changed({ player_index = 1, element = sw })
    assert.are.equal("halt", entry.config.end_behavior)
    assert.are_not.equal(p2_frame_before, _G.storage.open_guis[2].frame)

    -- Updating signal count on same network ID mutates tooltip in place without flow.clear()
    local st1 = _G.storage.open_guis[1]
    local clears_before = st1.in_conn_flow.clear_calls
    red_signals[1].count = 99
    gui.refresh_live(st1, entry)
    assert.are.equal(clears_before, st1.in_conn_flow.clear_calls)
    assert.are.equal("table", type(st1.in_conn_state.red_lbl.tooltip))
    assert.is_truthy(string.find(st1.in_conn_state.red_lbl.tooltip[4], "99", 1, true))
  end)

  it("closes vanilla GUI and shows localized notice when opening an unbuilt sequencer ghost", function()
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    p1.opened = "vanilla_placeholder"
    local ghost = make_entity(105, {
      name = "entity-ghost",
      type = "entity-ghost",
      ghost_name = "step-sequencer",
    })

    gui.on_gui_opened({ player_index = 1, entity = ghost })
    assert.is_nil(p1.opened)
    assert.is_nil(_G.storage.open_guis and _G.storage.open_guis[1])
    assert.are.equal(1, #p1.flying_texts)
    assert.are.same({ "step-sequencer.gui-ghost-notice" }, p1.flying_texts[1].text)
  end)

  it("turns red and green wire checkboxes off reliably from both-wire mode", function()
    local runtime = require("scripts.runtime")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local entity = make_entity(106)
    local entry = runtime.register_entity(entity, {
      schema_version = 1,
      steps = {
        {
          trigger = {
            mode = "circuit",
            condition = {
              left_signal = { type = "item", name = "iron-plate" },
              left_wire = "both",
              comparator = ">",
              right_type = "signal",
              right_signal = { type = "item", name = "copper-plate" },
              right_wire = "both",
            },
          },
        },
      },
    })
    gui.open_for_player(p1, entry)
    local cond = entry.config.steps[1].trigger.condition

    -- Uncheck left red -> green
    gui.on_gui_checked_state_changed({
      player_index = 1,
      element = make_widget({
        type = "checkbox",
        state = false,
        tags = { ss_action = "left_red", ss_scope = "step", ss_step = 1 },
      }),
    })
    assert.are.equal("green", cond.left_wire)

    -- Uncheck left green (last wire) -> falls back to both
    gui.on_gui_checked_state_changed({
      player_index = 1,
      element = make_widget({
        type = "checkbox",
        state = false,
        tags = { ss_action = "left_green", ss_scope = "step", ss_step = 1 },
      }),
    })
    assert.are.equal("both", cond.left_wire)

    -- Uncheck right green -> red
    gui.on_gui_checked_state_changed({
      player_index = 1,
      element = make_widget({
        type = "checkbox",
        state = false,
        tags = { ss_action = "right_green", ss_scope = "step", ss_step = 1 },
      }),
    })
    assert.are.equal("red", cond.right_wire)
  end)

  it("reverts unit dropdown on invalid draft and avoids committing another player's draft on sync", function()
    local runtime = require("scripts.runtime")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local p2 = make_player(2)
    local entity = make_entity(107)
    local entry = runtime.register_entity(entity, {
      schema_version = 1,
      steps = { { trigger = { mode = "time", duration_ticks = 300 } } },
    })

    gui.open_for_player(p1, entry)
    gui.open_for_player(p2, entry)

    -- Player 2 types an unconfirmed draft of 30s
    local p2_tf = _G.storage.open_guis[2].row_time_tfs[1]
    p2_tf.text = "30"
    gui.on_gui_text_changed({ player_index = 2, element = p2_tf })

    -- Player 1 confirms 10s -> syncs Player 2 without committing Player 2's draft
    local p1_tf = _G.storage.open_guis[1].row_time_tfs[1]
    p1_tf.text = "10"
    gui.on_gui_confirmed({ player_index = 1, element = p1_tf })
    assert.are.equal(600, entry.config.steps[1].trigger.duration_ticks)

    -- Player 1 clears field to "" and switches unit dropdown to minutes (3): both text and unit revert
    p1_tf = _G.storage.open_guis[1].row_time_tfs[1]
    local p1_dd = _G.storage.open_guis[1].row_time_units[1]
    p1_tf.text = ""
    gui.on_gui_text_changed({ player_index = 1, element = p1_tf })
    p1_dd.selected_index = 3
    gui.on_gui_selection_state_changed({ player_index = 1, element = p1_dd })
    assert.are.equal(600, entry.config.steps[1].trigger.duration_ticks)
    assert.are.equal("10", p1_tf.text)
    assert.are.equal(2, p1_dd.selected_index)
  end)

  it("ignores on_gui_click on popup textfields so cursor placement does not confirm the dialog", function()
    local runtime = require("scripts.runtime")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local entity = make_entity(108)
    local entry = runtime.register_entity(entity, {
      schema_version = 1,
      steps = { { label = "Old" } },
    })
    gui.open_for_player(p1, entry)

    -- Open label editor
    gui.on_gui_click({
      player_index = 1,
      element = make_widget({
        type = "sprite-button",
        tags = { ss_action = "open_label_editor", ss_step = 1 },
      }),
    })
    local tf = _G.storage.open_guis[1].label_tf
    assert.is_not_nil(tf)
    tf.text = "Clicked"

    -- Clicking the textfield itself must NOT confirm or close the editor
    gui.on_gui_click({ player_index = 1, element = tf })
    assert.are.equal("Old", entry.config.steps[1].label)
    assert.is_not_nil(_G.storage.open_guis[1].label_tf)

    -- Clicking the confirm button applies the label and closes the editor
    gui.on_gui_click({
      player_index = 1,
      element = make_widget({
        type = "button",
        tags = { ss_action = "label_editor_confirm", ss_step = 1 },
      }),
    })
    assert.are.equal("Clicked", entry.config.steps[1].label)
    assert.is_nil(_G.storage.open_guis[1].label_tf)
  end)

  it("shows frozen status on Aquilo, flushes pending draft before add_step, and closes all GUIs on cleanup", function()
    local runtime = require("scripts.runtime")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local entity = make_entity(109)
    local entry = runtime.register_entity(entity, {
      schema_version = 1,
      steps = { { trigger = { mode = "time", duration_ticks = 300 } } },
    })
    gui.open_for_player(p1, entry)

    -- Frozen entity displays vanilla entity-status.frozen instead of No power
    entity.status = _G.defines.entity_status.frozen
    gui.refresh_live(_G.storage.open_guis[1], entry)
    assert.are.same({ "entity-status.frozen" }, _G.storage.open_guis[1].status_label.caption)

    -- Typed time draft is committed before clicking + Add step
    local tf = _G.storage.open_guis[1].row_time_tfs[1]
    tf.text = "12"
    gui.on_gui_text_changed({ player_index = 1, element = tf })
    gui.on_gui_click({
      player_index = 1,
      element = make_widget({ type = "button", tags = { ss_action = "add_step" } }),
    })
    assert.are.equal(720, entry.config.steps[1].trigger.duration_ticks)
    assert.are.equal(2, #entry.config.steps)

    -- close_all closes open windows cleanly
    gui.close_all()
    assert.is_nil(_G.storage.open_guis[1])
  end)

  it("flushes time drafts before trigger_mode rebuild and syncs other MP viewers on explicit close", function()
    local runtime = require("scripts.runtime")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local p2 = make_player(2)
    local entity = make_entity(110)
    local entry = runtime.register_entity(entity, {
      schema_version = 1,
      steps = {
        { trigger = { mode = "time", duration_ticks = 300 } },
        {},
      },
    })
    gui.open_for_player(p1, entry)
    gui.open_for_player(p2, entry)

    -- Type 20s in Step 1 without hitting Enter, then switch Step 2's trigger mode -> Step 1 draft is preserved
    local tf1 = _G.storage.open_guis[1].row_time_tfs[1]
    tf1.text = "20"
    gui.on_gui_text_changed({ player_index = 1, element = tf1 })
    gui.on_gui_selection_state_changed({
      player_index = 1,
      element = make_widget({
        type = "drop-down",
        selected_index = 3,
        tags = { ss_action = "trigger_mode", ss_step = 2 },
      }),
    })
    assert.are.equal(1200, entry.config.steps[1].trigger.duration_ticks)

    -- Type 25s in Step 1 and explicitly close P1's window -> commits and syncs P2's window
    local p2_frame_before = _G.storage.open_guis[2].frame
    local tf1_b = _G.storage.open_guis[1].row_time_tfs[1]
    tf1_b.text = "25"
    gui.on_gui_text_changed({ player_index = 1, element = tf1_b })
    gui.close_for_player(1)
    assert.are.equal(1500, entry.config.steps[1].trigger.duration_ticks)
    assert.are_not.equal(p2_frame_before, _G.storage.open_guis[2].frame)
    assert.are.equal("25", _G.storage.open_guis[2].row_time_tfs[1].text)
  end)

  it("reverts unsupported special signals and displays localized flying-text feedback", function()
    local runtime = require("scripts.runtime")
    local gui = require("scripts.gui")
    local p1 = make_player(1)
    local entity = make_entity(111)
    local entry = runtime.register_entity(entity, {
      schema_version = 1,
      output_signal = { type = "virtual", name = "signal-S" },
      steps = {},
    })
    gui.open_for_player(p1, entry)

    local btn = make_widget({
      type = "choose-elem-button",
      tags = { ss_action = "output_signal" },
    })
    btn.elem_value = { type = "virtual", name = "signal-each" }
    gui.on_gui_elem_changed({ player_index = 1, element = btn })
    assert.are.same({ type = "virtual", name = "signal-S" }, btn.elem_value)
    assert.are.equal(1, #p1.flying_texts)
    assert.are.same({ "step-sequencer.gui-special-signal-notice" }, p1.flying_texts[1].text)
  end)
end)
