local config_lib = require("scripts.lib.config")
local evaluator = require("scripts.lib.evaluator")
local time_format = require("scripts.lib.time_format")
local runtime = require("scripts.runtime")

local M = {}

local FRAME_NAME = "step_sequencer_window"
local PICKER_FRAME_NAME = "step_sequencer_right_picker"
local LABEL_FRAME_NAME = "step_sequencer_label_editor"
local ENTITY_NAME = "step-sequencer"

local WIRE_IN_RED = defines.wire_connector_id.combinator_input_red
local WIRE_IN_GREEN = defines.wire_connector_id.combinator_input_green
local WIRE_OUT_RED = defines.wire_connector_id.combinator_output_red
local WIRE_OUT_GREEN = defines.wire_connector_id.combinator_output_green
local STATUS_FROZEN = defines.entity_status.frozen

local SCAN_INTERVAL_ITEMS = { "1t", "5t", "15t", "30t", "60t" }
local SCAN_INTERVAL_VALUES = config_lib.INTERVAL_LIST

local COMPARATOR_ITEMS = { "=", "≠", ">", "≥", "<", "≤" }
local COMPARATOR_VALUES = { "=", "!=", ">", ">=", "<", "<=" }
local COMPARATOR_TO_INDEX = {
  ["="] = 1,
  ["!="] = 2,
  [">"] = 3,
  [">="] = 4,
  ["<"] = 5,
  ["<="] = 6,
}

local TRIGGER_MODE_ITEMS = {
  { "step-sequencer.gui-mode-hold" },
  { "step-sequencer.gui-mode-circuit" },
  { "step-sequencer.gui-mode-time" },
}

-- Inactive: Wube gui_color.grey (128,128,128); Active (green row): dark charcoal (48,48,48)
local NO_LABEL_ACTIVE = { "", "[color=48,48,48]", { "step-sequencer.gui-no-label" }, "[/color]" }
local NO_LABEL_INACTIVE = { "", "[color=128,128,128]", { "step-sequencer.gui-no-label" }, "[/color]" }
local COLOR_ACTIVE_MUTED = { 48, 48, 48 }
local COLOR_WHITE = { 1, 1, 1 }
local STATUS_CAPTION_NO_POWER = { "step-sequencer.gui-status-no-power" }
local STATUS_CAPTION_FROZEN = { "entity-status.frozen" }
local STATUS_CAPTION_DISABLED = { "step-sequencer.gui-status-disabled" }
local STATUS_CAPTION_WORKING = { "step-sequencer.gui-status-working" }
local ACTIVE_CAPTION_DISABLED = { "step-sequencer.gui-active-disabled" }

local function interval_to_index(interval)
  for i = 1, #SCAN_INTERVAL_VALUES do
    if SCAN_INTERVAL_VALUES[i] == interval then
      return i
    end
  end
  return 1
end

local function wire_has_red(wire)
  return wire == "red" or wire == "both"
end

local function wire_has_green(wire)
  return wire == "green" or wire == "both"
end

local function wires_to_mode(red, green)
  if red and green then
    return "both"
  elseif red then
    return "red"
  elseif green then
    return "green"
  end
  return "both"
end

local function default_circuit_condition()
  return {
    left_signal = { type = "virtual", name = "signal-A" },
    left_wire = "both",
    comparator = ">",
    right_type = "constant",
    right_constant = 0,
  }
end

-- Newly added Global Reset condition starts with no left_signal so it stays safely inactive until configured.
local function empty_circuit_condition()
  return {
    left_signal = nil,
    left_wire = "both",
    comparator = ">",
    right_type = "constant",
    right_constant = 0,
  }
end

local function signal_to_sprite_path(sig)
  if not sig or not sig.name then
    return nil
  end
  local t = sig.type or "item"
  if t == "virtual" then
    t = "virtual-signal"
  end
  local path = t .. "/" .. sig.name
  if helpers and helpers.is_valid_sprite_path and not helpers.is_valid_sprite_path(path) then
    return nil
  end
  return path
end

local function signal_rich_text(sig)
  if not sig or not sig.name then
    return ""
  end
  local t = sig.type or "item"
  if t == "virtual" then
    t = "virtual-signal"
  end
  if sig.quality and sig.quality ~= "normal" then
    return "[" .. t .. "=" .. sig.name .. ",quality=" .. sig.quality .. "]"
  end
  return "[" .. t .. "=" .. sig.name .. "]"
end

--- Builds vertically stacked, uncolored R / G wire checkboxes matching vanilla combinators.
local function build_wire_checkboxes(parent, wire_mode, red_action, green_action, scope, step_idx)
  local col = parent.add({ type = "flow", direction = "vertical" })
  col.style.vertical_spacing = 0
  col.add({
    type = "checkbox",
    caption = "R",
    state = wire_has_red(wire_mode),
    tooltip = { "step-sequencer.gui-wire-red-tooltip" },
    tags = { ss_action = red_action, ss_scope = scope, ss_step = step_idx },
  })
  col.add({
    type = "checkbox",
    caption = "G",
    state = wire_has_green(wire_mode),
    tooltip = { "step-sequencer.gui-wire-green-tooltip" },
    tags = { ss_action = green_action, ss_scope = scope, ss_step = step_idx },
  })
end

local function read_input_signal(entity, sig, wire)
  if not sig then
    return 0
  end
  if wire == "red" then
    return entity.get_signal(sig, WIRE_IN_RED)
  elseif wire == "green" then
    return entity.get_signal(sig, WIRE_IN_GREEN)
  else
    return entity.get_signal(sig, WIRE_IN_RED, WIRE_IN_GREEN)
  end
end

local function format_signal_count(n)
  if not n or n == 0 then
    return ""
  end
  local abs_n = math.abs(n)
  local sign = (n < 0) and "-" or ""
  if abs_n >= 1000000000 then
    return string.format("%s%.1fG", sign, abs_n / 1000000000)
  elseif abs_n >= 1000000 then
    return string.format("%s%.1fM", sign, abs_n / 1000000)
  elseif abs_n >= 10000 then
    return string.format("%s%dk", sign, math.floor(abs_n / 1000))
  elseif abs_n >= 1000 then
    return string.format("%s%.1fk", sign, abs_n / 1000)
  end
  return tostring(n)
end

local function format_constant_caption(n)
  n = tonumber(n) or 0
  if n == 0 then
    return "0"
  end
  return format_signal_count(n)
end

--- Attaches a bottom-right "count-font" overlay label inside a choose-elem-button.
local function attach_count_overlay(elem_btn)
  local lbl = elem_btn.add({
    type = "label",
    caption = "",
    ignored_by_interaction = true,
  })
  lbl.style.font = "count-font"
  lbl.style.width = 32
  lbl.style.height = 32
  lbl.style.horizontal_align = "right"
  lbl.style.vertical_align = "bottom"
  return lbl
end

--- Builds an inline Wube-styled circuit condition strip (shared by Global Reset and Step rows).
local function build_condition_strip(parent, cond, scope, step_idx, signal_badges)
  local function tag(action)
    return { ss_action = action, ss_scope = scope, ss_step = step_idx }
  end

  build_wire_checkboxes(parent, cond.left_wire, "left_red", "left_green", scope, step_idx)

  local left_btn = parent.add({
    type = "choose-elem-button",
    elem_type = "signal",
    signal = cond.left_signal,
    style = "decider_combinator_signal_select_button",
    tags = tag("left_signal"),
  })
  local left_overlay = attach_count_overlay(left_btn)
  if signal_badges then
    signal_badges[#signal_badges + 1] = {
      kind = "overlay",
      element = left_overlay,
      scope = scope,
      step_idx = step_idx,
      side = "left",
    }
  end

  parent.add({
    type = "drop-down",
    style = "circuit_condition_comparator_dropdown",
    items = COMPARATOR_ITEMS,
    selected_index = COMPARATOR_TO_INDEX[cond.comparator] or 1,
    tags = tag("comparator"),
  })

  -- Unified right-hand slot: displays selected signal sprite OR constant number.
  -- Clicking opens the Signal / Constant picker popup (constant at bottom).
  if cond.right_type == "signal" and cond.right_signal then
    local sprite_path = signal_to_sprite_path(cond.right_signal)
    local sig = cond.right_signal
    local sig_label = sig.name
    if sig.quality and sig.quality ~= "normal" then
      sig_label = sig_label .. " (" .. sig.quality .. ")"
    end
    local right_btn = parent.add({
      type = "sprite-button",
      style = "decider_combinator_signal_select_button",
      sprite = sprite_path,
      tooltip = { "", sig_label, "\n", { "step-sequencer.gui-right-slot-tooltip" } },
      tags = tag("open_right_picker"),
    })
    if signal_badges then
      signal_badges[#signal_badges + 1] = {
        kind = "number",
        element = right_btn,
        scope = scope,
        step_idx = step_idx,
        side = "right",
      }
    end
    build_wire_checkboxes(parent, cond.right_wire or "both", "right_red", "right_green", scope, step_idx)
  else
    local const_val = cond.right_constant or 0
    local const_caption = format_constant_caption(const_val)
    local const_btn = parent.add({
      type = "button",
      style = "decider_combinator_signal_select_button",
      caption = const_caption,
      tooltip = { "", tostring(const_val), "\n", { "step-sequencer.gui-right-slot-tooltip" } },
      tags = tag("open_right_picker"),
    })
    const_btn.style.font = (#const_caption <= 3) and "default-large" or "default"
    const_btn.style.font_color = { 1, 1, 1 }
    const_btn.style.hovered_font_color = { 1, 1, 1 }
    const_btn.style.clicked_font_color = { 1, 1, 1 }
  end
end

local function destroy_screen_frame(player, frame_name)
  if player and player.valid then
    local frame = player.gui.screen[frame_name]
    if frame and frame.valid then
      frame.destroy()
    end
  end
end

local function close_picker_for_player(player_index, player)
  destroy_screen_frame(player or game.get_player(player_index), PICKER_FRAME_NAME)
  local state = storage.open_guis and storage.open_guis[player_index]
  if state then
    state.picker_tf = nil
  end
end

local function close_label_editor_for_player(player_index, player)
  destroy_screen_frame(player or game.get_player(player_index), LABEL_FRAME_NAME)
  local state = storage.open_guis and storage.open_guis[player_index]
  if state then
    state.label_tf = nil
  end
end

--- Builds a localized hover tooltip and change-detection key for a single circuit network.
local function build_network_tooltip(net, wire_label_key, color_name)
  local header = {
    "",
    "[font=default-bold][color=255,230,192]",
    { "step-sequencer.gui-tooltip-signals" },
    "\n",
    { wire_label_key },
    string.format(": [/color][color=%s]%d[/color][/font]", color_name, net.network_id),
  }
  local signals = net.signals
  if not signals or #signals == 0 then
    return { "", header, "\n", { "step-sequencer.gui-no-signals" } }, tostring(net.network_id) .. ":empty"
  end

  local lines = {}
  local key_parts = { tostring(net.network_id), tostring(#signals) }
  local row_items = {}
  local limit = math.min(#signals, 24)
  for i = 1, limit do
    local s = signals[i]
    if s.signal and s.count ~= 0 then
      local rt = signal_rich_text(s.signal)
      row_items[#row_items + 1] = string.format("%s %d", rt, s.count)
      if #row_items == 4 then
        lines[#lines + 1] = table.concat(row_items, "   ")
        row_items = {}
      end
      key_parts[#key_parts + 1] = (s.signal.type or "item")
        .. ":" .. s.signal.name
        .. ":" .. (s.signal.quality or "n")
        .. "=" .. tostring(s.count)
    end
  end
  if #row_items > 0 then
    lines[#lines + 1] = table.concat(row_items, "   ")
  end
  local tip = { "", header, "\n", table.concat(lines, "\n") }
  if #signals > limit then
    tip[#tip + 1] = "\n"
    tip[#tip + 1] = { "step-sequencer.gui-tooltip-more", #signals - limit }
  end
  return tip, table.concat(key_parts, ";")
end

local function set_network_tooltips(lbl, info, tip)
  if lbl and lbl.valid then
    lbl.tooltip = tip
  end
  if info and info.valid then
    info.tooltip = tip
  end
end

local function add_network_widgets(flow, caption_key, net_id, tip)
  local lbl = flow.add({
    type = "label",
    caption = { caption_key, net_id },
    tooltip = tip,
  })
  local info = flow.add({
    type = "sprite",
    sprite = "info_no_border",
    resize_to_sprite = true,
    tooltip = tip,
  })
  return lbl, info
end

--- Updates one side (Input or Output) of the vanilla-style subheader circuit-connection strip.
--- Only rebuilds child widgets when connected network IDs change; throttles full net.signals tooltip
--- enumeration unless topology changed or refresh_tooltips ~= false.
local function refresh_connection_side(flow, entity, red_wire_id, green_wire_id, conn_state, refresh_tooltips)
  local red_net = entity.get_circuit_network(red_wire_id)
  local green_net = entity.get_circuit_network(green_wire_id)

  local red_id = red_net and red_net.network_id or 0
  local green_id = green_net and green_net.network_id or 0

  local same_topology = conn_state and conn_state.red_id == red_id and conn_state.green_id == green_id
  if same_topology and refresh_tooltips == false then
    return conn_state
  end

  local red_tip, red_key = nil, nil
  local green_tip, green_key = nil, nil
  if red_net then
    red_tip, red_key = build_network_tooltip(red_net, "step-sequencer.gui-tooltip-red-network", "red")
  end
  if green_net then
    green_tip, green_key = build_network_tooltip(green_net, "step-sequencer.gui-tooltip-green-network", "green")
  end

  if same_topology then
    if conn_state.red_key ~= red_key then
      conn_state.red_key = red_key
      set_network_tooltips(conn_state.red_lbl, conn_state.red_info, red_tip)
    end
    if conn_state.green_key ~= green_key then
      conn_state.green_key = green_key
      set_network_tooltips(conn_state.green_lbl, conn_state.green_info, green_tip)
    end
    return conn_state
  end

  flow.clear()
  local next_state = {
    red_id = red_id,
    green_id = green_id,
    red_key = red_key,
    green_key = green_key,
  }
  if not red_net and not green_net then
    flow.add({ type = "label", caption = { "gui-control-behavior.not-connected" } })
    return next_state
  end

  flow.add({ type = "label", caption = { "gui-control-behavior.connected-to-network" } })

  if red_net then
    next_state.red_lbl, next_state.red_info =
      add_network_widgets(flow, "gui-control-behavior.red-network-id", red_id, red_tip)
  end
  if green_net then
    next_state.green_lbl, next_state.green_info =
      add_network_widgets(flow, "gui-control-behavior.green-network-id", green_id, green_tip)
  end

  return next_state
end

local function style_step_row_frame(rframe, style_name)
  if style_name then
    rframe.style = style_name
  end
  rframe.style.horizontally_stretchable = true
  rframe.style.left_padding = 6
  rframe.style.right_padding = 6
end

local function set_count_overlay_caption(elem, val)
  local txt = format_signal_count(val)
  if txt ~= "" then
    elem.caption = "[color=255,255,255]" .. txt .. "[/color]"
  else
    elem.caption = ""
  end
end

local function update_step_row(gui_state, steps, i, is_active, is_powered)
  local rframe = gui_state.row_frames and gui_state.row_frames[i]
  local led = gui_state.row_leds and gui_state.row_leds[i]
  local idx_lbl = gui_state.row_indices and gui_state.row_indices[i]
  local step_lbl = gui_state.row_labels and gui_state.row_labels[i]
  local hold_lbl = gui_state.row_hold_labels and gui_state.row_hold_labels[i]
  local step = steps[i]

  if rframe and rframe.valid then
    local target_style = is_active and "decider_combinator_fulfilled_frame" or "decider_combinator_frame"
    if rframe.style.name ~= target_style then
      style_step_row_frame(rframe, target_style)
    end
  end
  if led and led.valid then
    led.visible = is_active
    if is_active then
      led.sprite = is_powered and "utility/status_working" or "utility/status_yellow"
    end
  end
  if idx_lbl and idx_lbl.valid then
    if is_active then
      idx_lbl.caption = string.format("[color=28,28,28][font=default-bold]#%d[/font][/color]", i)
    else
      idx_lbl.caption = "#" .. tostring(i)
    end
  end
  if step_lbl and step_lbl.valid and step then
    local has_label = step.label and step.label ~= ""
    if has_label then
      if is_active then
        step_lbl.caption = "[color=28,28,28]" .. step.label .. "[/color]"
      else
        step_lbl.caption = step.label
      end
    else
      step_lbl.caption = is_active and NO_LABEL_ACTIVE or NO_LABEL_INACTIVE
    end
  end
  if hold_lbl and hold_lbl.valid then
    hold_lbl.style.font_color = is_active and COLOR_ACTIVE_MUTED or COLOR_WHITE
  end
end

--- Updates live telemetry captions, status LEDs, active-row indicators, and circuit subheader.
---@param gui_state table
---@param entry table
---@param refresh_tooltips boolean|nil
function M.refresh_live(gui_state, entry, refresh_tooltips)
  if not (gui_state and gui_state.frame and gui_state.frame.valid) then
    return
  end
  if not (entry and entry.entity and entry.entity.valid) then
    return
  end

  local is_powered = runtime.is_entity_powered(entry.entity)
  local cur = entry.current_step
  local cfg = entry.config
  local steps = cfg.steps

  if gui_state.in_conn_flow and gui_state.in_conn_flow.valid then
    gui_state.in_conn_state = refresh_connection_side(
      gui_state.in_conn_flow,
      entry.entity,
      WIRE_IN_RED,
      WIRE_IN_GREEN,
      gui_state.in_conn_state,
      refresh_tooltips
    )
  end
  if gui_state.out_conn_flow and gui_state.out_conn_flow.valid then
    gui_state.out_conn_state = refresh_connection_side(
      gui_state.out_conn_flow,
      entry.entity,
      WIRE_OUT_RED,
      WIRE_OUT_GREEN,
      gui_state.out_conn_state,
      refresh_tooltips
    )
  end

  local status_key
  if entry.entity.status == STATUS_FROZEN then
    status_key = 4
  elseif not is_powered then
    status_key = 1
  elseif cur == 0 then
    status_key = 2
  else
    status_key = 3
  end
  if gui_state.last_status_key ~= status_key then
    gui_state.last_status_key = status_key
    local status_sprite, status_caption
    if status_key == 4 then
      status_sprite = "utility/status_yellow"
      status_caption = STATUS_CAPTION_FROZEN
    elseif status_key == 1 then
      status_sprite = "utility/status_yellow"
      status_caption = STATUS_CAPTION_NO_POWER
    elseif status_key == 2 then
      status_sprite = "utility/status_not_working"
      status_caption = STATUS_CAPTION_DISABLED
    else
      status_sprite = "utility/status_working"
      status_caption = STATUS_CAPTION_WORKING
    end
    if gui_state.status_led and gui_state.status_led.valid then
      gui_state.status_led.sprite = status_sprite
    end
    if gui_state.status_label and gui_state.status_label.valid then
      gui_state.status_label.caption = status_caption
    end
  end

  local cur_step = (cur > 0) and steps[cur] or nil
  local cur_trig = cur_step and cur_step.trigger or nil
  local duration_ticks = (cur_trig and cur_trig.mode == "time") and cur_trig.duration_ticks or nil

  local prev_step = gui_state.last_rendered_step
  local prev_powered = gui_state.last_rendered_powered

  if prev_step ~= cur and gui_state.active_label and gui_state.active_label.valid then
    if cur_step then
      local lbl = cur_step.label
      if lbl and lbl ~= "" then
        gui_state.active_label.caption = { "step-sequencer.gui-active-step-labeled", cur, lbl }
      else
        gui_state.active_label.caption = { "step-sequencer.gui-active-step", cur }
      end
    else
      gui_state.active_label.caption = ACTIVE_CAPTION_DISABLED
    end
  end

  if gui_state.last_elapsed_ticks ~= entry.elapsed_ticks
    or gui_state.last_duration_ticks ~= duration_ticks
  then
    local elapsed_str = time_format.format_elapsed(entry.elapsed_ticks, duration_ticks)
    if gui_state.last_elapsed_str ~= elapsed_str then
      gui_state.last_elapsed_str = elapsed_str
      if gui_state.elapsed_label and gui_state.elapsed_label.valid then
        local elapsed_caption = gui_state.elapsed_caption
        if not elapsed_caption then
          elapsed_caption = { "step-sequencer.gui-elapsed", elapsed_str }
          gui_state.elapsed_caption = elapsed_caption
        else
          elapsed_caption[2] = elapsed_str
        end
        gui_state.elapsed_label.caption = elapsed_caption
      end
    end
    gui_state.last_elapsed_ticks = entry.elapsed_ticks
    gui_state.last_duration_ticks = duration_ticks
  end

  -- Refresh live bottom-right signal value overlays on condition slots & output slot
  local badges = gui_state.signal_badges
  if badges then
    for i = 1, #badges do
      local b = badges[i]
      if b.element and b.element.valid then
        local cond = nil
        if b.scope == "reset" then
          cond = cfg.reset_condition
        elseif b.scope == "step" then
          local st = steps[b.step_idx]
          if st and st.trigger and st.trigger.mode == "circuit" then
            cond = st.trigger.condition
          end
        end
        local val = 0
        if cond then
          if b.side == "left" and cond.left_signal then
            val = read_input_signal(entry.entity, cond.left_signal, cond.left_wire)
          elseif b.side == "right" and cond.right_type == "signal" and cond.right_signal then
            val = read_input_signal(entry.entity, cond.right_signal, cond.right_wire or "both")
          end
        end
        if b.last_val ~= val then
          b.last_val = val
          if b.kind == "number" then
            b.element.number = (val ~= 0) and val or nil
          else
            set_count_overlay_caption(b.element, val)
          end
        end
      end
    end
  end
  if gui_state.output_overlay and gui_state.output_overlay.valid then
    local show_out = (cur > 0 and cfg.output_signal ~= nil) and cur or 0
    if gui_state.last_output_val ~= show_out then
      gui_state.last_output_val = show_out
      set_count_overlay_caption(gui_state.output_overlay, show_out)
    end
  end

  local row_leds = gui_state.row_leds
  if row_leds and (prev_step ~= cur or prev_powered ~= is_powered) then
    if prev_step == nil then
      for i = 1, #row_leds do
        update_step_row(gui_state, steps, i, i == cur, is_powered)
      end
    else
      if prev_step ~= cur and prev_step >= 1 and prev_step <= #row_leds then
        update_step_row(gui_state, steps, prev_step, false, is_powered)
      end
      if cur >= 1 and cur <= #row_leds then
        update_step_row(gui_state, steps, cur, true, is_powered)
      end
    end
  end
  gui_state.last_rendered_step = cur
  gui_state.last_rendered_powered = is_powered
end

--- Commits a pending time-value draft only if it parses to a positive number (> 0).
---@param entry table
---@param gui_state table
---@param step_idx integer
---@param raw_text string|nil
---@param unit_idx_override integer|nil
---@return boolean committed
local function commit_time_draft(entry, gui_state, step_idx, raw_text, unit_idx_override)
  local step = entry and entry.config and entry.config.steps[step_idx]
  if not (step and step.trigger and step.trigger.mode == "time") then
    return false
  end
  local tf = gui_state and gui_state.row_time_tfs and gui_state.row_time_tfs[step_idx]
  local unit_dd = gui_state and gui_state.row_time_units and gui_state.row_time_units[step_idx]
  local text = raw_text
  if text == nil then
    if gui_state and gui_state.pending_time_drafts and gui_state.pending_time_drafts[step_idx] ~= nil then
      text = gui_state.pending_time_drafts[step_idx]
    elseif tf and tf.valid then
      text = tf.text
    end
  end
  local unit_idx = unit_idx_override or ((unit_dd and unit_dd.valid) and unit_dd.selected_index or 2)
  local n = tonumber(text)
  if gui_state and gui_state.pending_time_drafts then
    gui_state.pending_time_drafts[step_idx] = nil
  end
  if not n or n ~= n or n <= 0 then
    local cur_val, cur_unit = time_format.ticks_to_value_unit(step.trigger.duration_ticks)
    if tf and tf.valid then
      tf.text = tostring(cur_val)
    end
    if unit_dd and unit_dd.valid then
      unit_dd.selected_index = cur_unit
    end
    return false
  end
  step.trigger.duration_ticks = time_format.value_unit_to_ticks(n, unit_idx)
  return true
end

local sync_other_viewers

--- Flushes any valid pending time-field drafts for a player; returns true if any duration changed.
---@param gui_state table
---@return boolean changed
local function flush_pending_time_drafts(gui_state)
  if not (gui_state and gui_state.pending_time_drafts and next(gui_state.pending_time_drafts)) then
    return false
  end
  local entry = runtime.get_entry(gui_state.unit_number)
  if not entry then
    return false
  end
  local changed = false
  for step_idx, text in pairs(gui_state.pending_time_drafts) do
    if commit_time_draft(entry, gui_state, step_idx, text, nil) then
      changed = true
    end
  end
  return changed
end

--- Closes the Step Sequencer window (and any right-operand picker) for a player.
--- Only commits pending time drafts when commit_drafts is not false (explicit player close).
---@param player_index integer
---@param commit_drafts boolean|nil
function M.close_for_player(player_index, commit_drafts)
  local player = game.get_player(player_index)
  close_picker_for_player(player_index, player)
  close_label_editor_for_player(player_index, player)
  local state = storage.open_guis and storage.open_guis[player_index]
  local committed_unit = nil
  if state then
    if commit_drafts ~= false and flush_pending_time_drafts(state) then
      committed_unit = state.unit_number
    end
    storage.open_guis[player_index] = nil
    if state.frame and state.frame.valid then
      state.frame.destroy()
    end
  end
  destroy_screen_frame(player, FRAME_NAME)
  if committed_unit and sync_other_viewers then
    sync_other_viewers(committed_unit, player_index)
  end
end

--- Closes any open Step Sequencer windows targeting unit_number.
---@param unit_number integer
function M.close_for_entity(unit_number)
  local open_guis = storage.open_guis
  if not open_guis or not next(open_guis) then
    return
  end
  local to_close = nil
  for player_index, state in pairs(open_guis) do
    if state.unit_number == unit_number then
      to_close = to_close or {}
      to_close[#to_close + 1] = player_index
    end
  end
  if not to_close then
    return
  end
  table.sort(to_close)
  for i = 1, #to_close do
    M.close_for_player(to_close[i], false)
  end
end

--- Closes all open Step Sequencer windows (used on configuration changes).
function M.close_all()
  local open_guis = storage.open_guis
  if not open_guis or not next(open_guis) then
    return
  end
  local players_to_close = {}
  for player_index in pairs(open_guis) do
    players_to_close[#players_to_close + 1] = player_index
  end
  table.sort(players_to_close)
  for i = 1, #players_to_close do
    M.close_for_player(players_to_close[i], false)
  end
end

--- Cleans up open windows when a player leaves, dies, or is removed.
---@param event table
function M.on_player_cleanup(event)
  if event and event.player_index then
    M.close_for_player(event.player_index, false)
  end
end

local function add_titlebar(frame, caption, close_action, close_tooltip)
  local titlebar = frame.add({ type = "flow", direction = "horizontal" })
  titlebar.style.horizontal_spacing = 8
  titlebar.style.vertical_align = "center"
  titlebar.style.bottom_margin = 4

  titlebar.add({
    type = "label",
    style = "frame_title",
    caption = caption,
    ignored_by_interaction = true,
  })
  local drag = titlebar.add({ type = "empty-widget", style = "draggable_space_header" })
  drag.style.horizontally_stretchable = true
  drag.style.height = 24
  drag.drag_target = frame

  titlebar.add({
    type = "sprite-button",
    style = "frame_action_button",
    sprite = "utility/close",
    hovered_sprite = "utility/close_black",
    clicked_sprite = "utility/close_black",
    tooltip = close_tooltip,
    tags = { ss_action = close_action },
  })
end

local function open_modal_dialog(player, frame_name, title_caption, close_action)
  close_picker_for_player(player.index, player)
  close_label_editor_for_player(player.index, player)

  local dialog = player.gui.screen.add({
    type = "frame",
    name = frame_name,
    direction = "vertical",
  })
  dialog.auto_center = true
  dialog.bring_to_front()

  add_titlebar(dialog, title_caption, close_action, nil)

  return dialog.add({
    type = "frame",
    style = "inside_shallow_frame_with_padding",
    direction = "vertical",
  })
end

--- Opens the Display Panel–style "Edit label" dialog with a textbox + native icon_selector.
local function open_label_editor(player, step_idx, current_label)
  local inner_frame = open_modal_dialog(
    player,
    LABEL_FRAME_NAME,
    { "step-sequencer.gui-edit-label-title" },
    "close_label_editor"
  )
  local row = inner_frame.add({ type = "flow", direction = "horizontal" })
  row.style.vertical_align = "center"
  row.style.horizontal_spacing = 8

  local tf = row.add({
    type = "textfield",
    text = current_label or "",
    icon_selector = true,
    tags = { ss_action = "label_editor_confirm", ss_step = step_idx },
  })
  tf.style.width = 280
  tf.focus()
  tf.select_all()

  row.add({
    type = "button",
    style = "confirm_button",
    caption = { "gui.confirm" },
    tags = { ss_action = "label_editor_confirm", ss_step = step_idx },
  })

  local gui_state = storage.open_guis and storage.open_guis[player.index]
  if gui_state then
    gui_state.label_tf = tf
  end
end

--- Opens the compact Wube-style Signal or Constant picker popup for a right operand.
local function open_right_picker(player, cond, tags)
  local inner_frame = open_modal_dialog(
    player,
    PICKER_FRAME_NAME,
    { "step-sequencer.gui-picker-title" },
    "close_picker"
  )
  local inner = inner_frame.add({ type = "flow", direction = "vertical" })
  inner.style.vertical_spacing = 8

  local sig_row = inner.add({ type = "flow", direction = "horizontal" })
  sig_row.style.vertical_align = "center"
  sig_row.style.horizontal_spacing = 8
  sig_row.add({ type = "label", style = "caption_label", caption = { "step-sequencer.gui-picker-signal" } })
  sig_row.add({
    type = "choose-elem-button",
    elem_type = "signal",
    signal = (cond.right_type == "signal") and cond.right_signal or nil,
    style = "decider_combinator_signal_select_button",
    tags = { ss_action = "picker_signal", ss_scope = tags.ss_scope, ss_step = tags.ss_step },
  })

  inner.add({ type = "line", direction = "horizontal" })

  local const_row = inner.add({ type = "flow", direction = "horizontal" })
  const_row.style.vertical_align = "center"
  const_row.style.horizontal_spacing = 8
  const_row.add({ type = "label", style = "caption_label", caption = { "step-sequencer.gui-picker-constant" } })

  local const_tf = const_row.add({
    type = "textfield",
    style = "short_number_textfield",
    text = tostring(cond.right_constant or 0),
    numeric = true,
    allow_negative = true,
    allow_decimal = false,
    tags = { ss_action = "picker_constant_confirm", ss_scope = tags.ss_scope, ss_step = tags.ss_step },
  })
  const_tf.style.width = 96
  const_tf.focus()
  const_tf.select_all()

  const_row.add({
    type = "button",
    style = "confirm_button",
    caption = { "step-sequencer.gui-set-constant" },
    tags = { ss_action = "picker_constant_confirm", ss_scope = tags.ss_scope, ss_step = tags.ss_step },
  })

  local gui_state = storage.open_guis and storage.open_guis[player.index]
  if gui_state then
    gui_state.picker_tf = const_tf
  end
end

--- Builds (or rebuilds) the full Wube-native Step Sequencer GUI for a player.
---@param player LuaPlayer
---@param entry table
---@param scroll_step_idx integer|nil
function M.open_for_player(player, entry, scroll_step_idx)
  if not (player and player.valid and entry and entry.entity and entry.entity.valid) then
    return
  end

  local prev = storage.open_guis and storage.open_guis[player.index]
  local prev_location = (prev and prev.frame and prev.frame.valid) and prev.frame.location or nil
  M.close_for_player(player.index, false)

  local cfg = entry.config
  local steps = cfg.steps
  local step_count = #steps

  local frame = player.gui.screen.add({
    type = "frame",
    name = FRAME_NAME,
    direction = "vertical",
  })
  if prev_location then
    frame.location = prev_location
  else
    frame.auto_center = true
  end

  -- 1. Native Wube titlebar
  add_titlebar(frame, { "entity-name.step-sequencer" }, "close", { "gui.close-instruction" })

  -- 2. Main recessed container (inside_shallow_frame with full-bleed subheader_frame on top)
  local inner_frame = frame.add({
    type = "frame",
    style = "inside_shallow_frame",
    direction = "vertical",
  })

  -- 2a. Clearly delineated combinator circuit-connection subheader (matching Arithmetic Combinator)
  local subheader = inner_frame.add({
    type = "frame",
    style = "subheader_frame",
    direction = "horizontal",
  })
  subheader.style.horizontally_stretchable = true

  local sub_flow = subheader.add({ type = "flow", direction = "horizontal" })
  sub_flow.style.vertical_align = "center"
  sub_flow.style.horizontal_spacing = 6
  sub_flow.style.horizontally_stretchable = true

  sub_flow.add({
    type = "label",
    style = "subheader_semibold_label",
    caption = { "step-sequencer.gui-input-header" },
  })
  local in_conn_flow = sub_flow.add({ type = "flow", direction = "horizontal" })
  in_conn_flow.style.vertical_align = "center"
  in_conn_flow.style.horizontal_spacing = 4

  local sub_spacer = sub_flow.add({ type = "empty-widget" })
  sub_spacer.style.horizontally_stretchable = true

  sub_flow.add({
    type = "label",
    style = "subheader_semibold_label",
    caption = { "step-sequencer.gui-output-header" },
  })
  local out_conn_flow = sub_flow.add({ type = "flow", direction = "horizontal" })
  out_conn_flow.style.vertical_align = "center"
  out_conn_flow.style.horizontal_spacing = 4

  -- 2b. Main padded content body
  local content = inner_frame.add({ type = "flow", direction = "vertical" })
  content.style.padding = 12
  content.style.vertical_spacing = 8

  -- Live status, Active/Elapsed telemetry, and compact Scan selector
  local status_flow = content.add({ type = "flow", direction = "horizontal" })
  status_flow.style.vertical_align = "center"
  status_flow.style.horizontal_spacing = 6

  local status_led = status_flow.add({
    type = "sprite",
    sprite = "utility/status_working",
  })
  local status_label = status_flow.add({
    type = "label",
    caption = { "step-sequencer.gui-status-working" },
  })
  local status_spacer = status_flow.add({ type = "empty-widget" })
  status_spacer.style.horizontally_stretchable = true

  local active_label = status_flow.add({
    type = "label",
    caption = "",
  })

  status_flow.add({ type = "line", direction = "vertical" })

  local elapsed_label = status_flow.add({
    type = "label",
    caption = "",
  })

  status_flow.add({ type = "line", direction = "vertical" })

  status_flow.add({
    type = "label",
    caption = { "step-sequencer.gui-scan" },
    tooltip = { "step-sequencer.gui-scan-tooltip" },
  })
  local scan_dd = status_flow.add({
    type = "drop-down",
    items = SCAN_INTERVAL_ITEMS,
    selected_index = interval_to_index(cfg.scan_interval),
    tooltip = { "step-sequencer.gui-scan-tooltip" },
    tags = { ss_action = "scan_interval" },
  })
  scan_dd.style.width = 78

  -- Native Factorio physical entity preview box (matching vanilla combinators)
  local preview_frame = content.add({
    type = "frame",
    style = "deep_frame_in_shallow_frame",
    direction = "horizontal",
  })
  preview_frame.style.horizontally_stretchable = true
  local preview = preview_frame.add({
    type = "entity-preview",
    style = "wide_entity_button",
  })
  preview.entity = entry.entity

  -- 2c. Auto-loop Off/On + Manual Reset & Advance
  local steps_hdr = content.add({ type = "flow", direction = "horizontal" })
  steps_hdr.style.vertical_align = "center"
  steps_hdr.style.horizontal_spacing = 8

  steps_hdr.add({
    type = "label",
    style = "semibold_label",
    caption = { "step-sequencer.gui-auto-loop" },
    tooltip = { "step-sequencer.gui-auto-loop-tooltip" },
  })
  steps_hdr.add({
    type = "switch",
    switch_state = (cfg.end_behavior == "halt") and "left" or "right",
    left_label_caption = { "gui-constant.off" },
    right_label_caption = { "gui-constant.on" },
    tooltip = { "step-sequencer.gui-auto-loop-tooltip" },
    tags = { ss_action = "end_behavior" },
  })

  local hdr_spacer = steps_hdr.add({ type = "empty-widget" })
  hdr_spacer.style.horizontally_stretchable = true

  steps_hdr.add({
    type = "sprite-button",
    style = "tool_button",
    sprite = "utility/reset",
    tooltip = { "step-sequencer.gui-manual-reset-tooltip" },
    tags = { ss_action = "manual_reset" },
  })
  steps_hdr.add({
    type = "sprite-button",
    style = "tool_button",
    sprite = "utility/play",
    tooltip = { "step-sequencer.gui-manual-advance-tooltip" },
    tags = { ss_action = "manual_advance" },
  })

  local signal_badges = {}

  -- Global Reset Condition strip
  local reset_row = content.add({ type = "flow", direction = "horizontal" })
  reset_row.style.vertical_align = "center"
  reset_row.style.horizontal_spacing = 6

  reset_row.add({ type = "label", style = "caption_label", caption = { "step-sequencer.gui-global-reset" } })
  if cfg.reset_condition then
    build_condition_strip(reset_row, cfg.reset_condition, "reset", nil, signal_badges)
    reset_row.add({
      type = "sprite-button",
      style = "tool_button_red",
      sprite = "utility/trash",
      tooltip = { "step-sequencer.gui-clear-reset-tooltip" },
      tags = { ss_action = "clear_reset" },
    })
  else
    reset_row.add({
      type = "button",
      caption = { "step-sequencer.gui-set-reset" },
      tags = { ss_action = "set_reset" },
    })
  end

  -- 2d. Scrollable 32-Step Table (reusing native deep_scroll_pane & decider_combinator_frame)
  local scroll = content.add({
    type = "scroll-pane",
    style = "deep_scroll_pane",
    horizontal_scroll_policy = "never",
    vertical_scroll_policy = "auto",
  })
  scroll.style.maximal_height = 340
  scroll.style.minimal_width = 660
  scroll.style.padding = 4

  local rows_flow = scroll.add({ type = "flow", direction = "vertical" })
  rows_flow.style.vertical_spacing = 4
  rows_flow.style.horizontally_stretchable = true

  local row_frames = {}
  local row_leds = {}
  local row_indices = {}
  local row_labels = {}
  local row_hold_labels = {}
  local row_time_tfs = {}
  local row_time_units = {}

  for i = 1, step_count do
    local step = steps[i]
    local rframe = rows_flow.add({
      type = "frame",
      style = "decider_combinator_frame",
      direction = "horizontal",
    })
    style_step_row_frame(rframe)
    row_frames[i] = rframe

    local row = rframe.add({ type = "flow", direction = "horizontal" })
    row.style.vertical_align = "center"
    row.style.horizontal_spacing = 6
    row.style.horizontally_stretchable = true

    local led_holder = row.add({ type = "flow", direction = "horizontal" })
    led_holder.style.width = 16
    led_holder.style.height = 16
    led_holder.style.horizontal_align = "center"
    led_holder.style.vertical_align = "center"

    local led = led_holder.add({
      type = "sprite",
      sprite = "utility/status_working",
    })
    led.visible = false
    row_leds[i] = led

    local idx_lbl = row.add({
      type = "label",
      caption = "#" .. tostring(i),
    })
    idx_lbl.style.width = 28
    row_indices[i] = idx_lbl

    local lbl_holder = row.add({ type = "flow", direction = "horizontal" })
    lbl_holder.style.vertical_align = "center"
    lbl_holder.style.horizontal_spacing = 4
    lbl_holder.style.minimal_width = 148

    local lbl = lbl_holder.add({
      type = "label",
      caption = (step.label and step.label ~= "") and step.label or NO_LABEL_INACTIVE,
    })
    lbl.style.maximal_width = 124
    row_labels[i] = lbl

    lbl_holder.add({
      type = "sprite-button",
      style = "mini_button_aligned_to_text_vertically_when_centered",
      sprite = "utility/rename_icon",
      tooltip = { "step-sequencer.gui-edit-label-tooltip" },
      tags = { ss_action = "open_label_editor", ss_step = i },
    })

    local trig = step.trigger
    local mode_idx = 1
    if trig and trig.mode == "circuit" then
      mode_idx = 2
    elseif trig and trig.mode == "time" then
      mode_idx = 3
    end

    local mode_dd = row.add({
      type = "drop-down",
      items = TRIGGER_MODE_ITEMS,
      selected_index = mode_idx,
      tags = { ss_action = "trigger_mode", ss_step = i },
    })
    mode_dd.style.width = 84

    local trig_flow = row.add({ type = "flow", direction = "horizontal" })
    trig_flow.style.vertical_align = "center"
    trig_flow.style.horizontal_spacing = 6
    trig_flow.style.horizontally_stretchable = true

    if mode_idx == 2 then
      build_condition_strip(trig_flow, trig.condition, "step", i, signal_badges)
    elseif mode_idx == 3 then
      local val, unit_idx = time_format.ticks_to_value_unit(trig.duration_ticks)
      local time_tf = trig_flow.add({
        type = "textfield",
        style = "short_number_textfield",
        text = tostring(val),
        numeric = true,
        allow_negative = false,
        allow_decimal = true,
        tags = { ss_action = "time_value", ss_step = i },
      })
      time_tf.style.width = 64
      row_time_tfs[i] = time_tf

      local unit_dd = trig_flow.add({
        type = "drop-down",
        items = time_format.UNIT_ITEMS,
        selected_index = unit_idx,
        tags = { ss_action = "time_unit", ss_step = i },
      })
      unit_dd.style.width = 62
      row_time_units[i] = unit_dd
    else
      row_hold_labels[i] = trig_flow.add({
        type = "label",
        caption = { "step-sequencer.gui-hold-hint" },
      })
    end

    local up_btn = row.add({
      type = "button",
      style = "mini_button",
      caption = "▲",
      enabled = i > 1,
      tooltip = { "step-sequencer.gui-move-up-tooltip" },
      tags = { ss_action = "move_up", ss_step = i },
    })
    up_btn.style.width = 24
    up_btn.style.height = 28

    local down_btn = row.add({
      type = "button",
      style = "mini_button",
      caption = "▼",
      enabled = i < step_count,
      tooltip = { "step-sequencer.gui-move-down-tooltip" },
      tags = { ss_action = "move_down", ss_step = i },
    })
    down_btn.style.width = 24
    down_btn.style.height = 28

    row.add({
      type = "sprite-button",
      style = "tool_button_red",
      sprite = "utility/trash",
      tooltip = { "step-sequencer.gui-delete-step-tooltip" },
      tags = { ss_action = "delete_step", ss_step = i },
    })
  end

  -- Step table footer: + Add step + count
  local footer = content.add({ type = "flow", direction = "horizontal" })
  footer.style.vertical_align = "center"
  footer.style.horizontal_spacing = 8

  footer.add({
    type = "button",
    caption = { "step-sequencer.gui-add-step" },
    enabled = step_count < config_lib.MAX_STEPS,
    tags = { ss_action = "add_step" },
  })

  local footer_spacer = footer.add({ type = "empty-widget" })
  footer_spacer.style.horizontally_stretchable = true

  footer.add({
    type = "label",
    caption = string.format("%d / %d", step_count, config_lib.MAX_STEPS),
  })

  content.add({ type = "line", direction = "horizontal" })

  -- 2e. Output configuration section (stacked vertically below Steps)
  local output_row = content.add({ type = "flow", direction = "horizontal" })
  output_row.style.vertical_align = "center"
  output_row.style.horizontal_spacing = 8

  output_row.add({ type = "label", style = "caption_label", caption = { "gui-constant.output" } })
  local output_btn = output_row.add({
    type = "choose-elem-button",
    elem_type = "signal",
    signal = cfg.output_signal,
    style = "decider_combinator_signal_select_button",
    tags = { ss_action = "output_signal" },
  })
  local output_overlay = attach_count_overlay(output_btn)
  output_row.add({
    type = "label",
    caption = { "step-sequencer.gui-output-hint" },
  })

  storage.open_guis = storage.open_guis or {}
  local gui_state = {
    unit_number = entry.entity.unit_number,
    frame = frame,
    in_conn_flow = in_conn_flow,
    out_conn_flow = out_conn_flow,
    in_conn_state = nil,
    out_conn_state = nil,
    status_led = status_led,
    status_label = status_label,
    active_label = active_label,
    elapsed_label = elapsed_label,
    signal_badges = signal_badges,
    output_overlay = output_overlay,
    steps_scroll = scroll,
    row_frames = row_frames,
    row_leds = row_leds,
    row_indices = row_indices,
    row_labels = row_labels,
    row_hold_labels = row_hold_labels,
    row_time_tfs = row_time_tfs,
    row_time_units = row_time_units,
    pending_time_drafts = {},
  }
  storage.open_guis[player.index] = gui_state
  M.refresh_live(gui_state, entry)

  if scroll_step_idx and scroll.valid and scroll.scroll_to_element then
    local target_row = row_frames[scroll_step_idx] or row_frames[#row_frames]
    if target_row and target_row.valid then
      scroll.scroll_to_element(target_row, "top-third")
    end
  end

  player.opened = frame
end

--- Rebuilds open GUIs for other players viewing unit_number (multiplayer sync on non-structural edits).
---@param unit_number integer
---@param exclude_player_index integer|nil
sync_other_viewers = function(unit_number, exclude_player_index)
  if not storage.open_guis then
    return
  end
  local entry = runtime.get_entry(unit_number)
  if not entry then
    return
  end
  local viewers = {}
  for player_index, state in pairs(storage.open_guis) do
    if state.unit_number == unit_number and player_index ~= exclude_player_index then
      viewers[#viewers + 1] = player_index
    end
  end
  table.sort(viewers)
  for i = 1, #viewers do
    local player = game.get_player(viewers[i])
    if player and player.valid then
      M.open_for_player(player, entry)
    end
  end
end

--- Rebuilds all open GUIs currently viewing unit_number.
---@param unit_number integer
---@param scroll_step_idx integer|nil
function M.rebuild_for_entity(unit_number, scroll_step_idx)
  if not storage.open_guis then
    return
  end
  local entry = runtime.get_entry(unit_number)
  if not entry then
    M.close_for_entity(unit_number)
    return
  end
  local viewers = {}
  for player_index, state in pairs(storage.open_guis) do
    if state.unit_number == unit_number then
      viewers[#viewers + 1] = player_index
    end
  end
  table.sort(viewers)
  for i = 1, #viewers do
    local player = game.get_player(viewers[i])
    if player and player.valid then
      M.open_for_player(player, entry, scroll_step_idx)
    end
  end
end

--- Refreshes live telemetry and circuit connection tooltips for open windows (every 6 ticks).
---@param event EventData.on_tick
function M.on_tick(event)
  local open_guis = storage.open_guis
  if not open_guis or not next(open_guis) then
    return
  end
  if event.tick % 6 ~= 0 then
    return
  end

  local refresh_tooltips = (event.tick % 60 == 0)
  local stale = nil
  local rebuild = nil
  for player_index, gui_state in pairs(open_guis) do
    local entry = runtime.get_entry(gui_state.unit_number)
    if not (gui_state.frame and gui_state.frame.valid and entry and entry.entity and entry.entity.valid) then
      stale = stale or {}
      stale[#stale + 1] = player_index
    elseif not (
      gui_state.active_label
      and gui_state.active_label.valid
      and gui_state.elapsed_label
      and gui_state.elapsed_label.valid
      and gui_state.signal_badges ~= nil
    ) then
      -- Upgrade stale GUI saved from an older layout version
      rebuild = rebuild or {}
      rebuild[#rebuild + 1] = { player_index = player_index, entry = entry }
    else
      M.refresh_live(gui_state, entry, refresh_tooltips)
    end
  end

  if stale then
    table.sort(stale)
    for i = 1, #stale do
      M.close_for_player(stale[i], false)
    end
  end
  if rebuild then
    table.sort(rebuild, function(a, b) return a.player_index < b.player_index end)
    for i = 1, #rebuild do
      local item = rebuild[i]
      local player = game.get_player(item.player_index)
      if player and player.valid then
        M.open_for_player(player, item.entry)
      else
        M.close_for_player(item.player_index, false)
      end
    end
  end
end

local function get_bound_entry(player_index)
  local gui_state = storage.open_guis and storage.open_guis[player_index]
  if not gui_state then
    return nil, nil
  end
  local entry = runtime.get_entry(gui_state.unit_number)
  if not (entry and entry.entity and entry.entity.valid) then
    M.close_for_player(player_index, false)
    return nil, nil
  end
  return entry, gui_state
end

local function get_target_condition(entry, tags)
  if tags.ss_scope == "reset" then
    return entry.config.reset_condition
  elseif tags.ss_scope == "step" then
    local step = entry.config.steps[tags.ss_step]
    if step and step.trigger and step.trigger.mode == "circuit" then
      return step.trigger.condition
    end
  end
  return nil
end

local function apply_picker_constant(player_index, tags)
  local entry, gui_state = get_bound_entry(player_index)
  if not (entry and gui_state) then
    close_picker_for_player(player_index)
    return
  end
  local cond = get_target_condition(entry, tags)
  if cond then
    local tf = gui_state.picker_tf
    local raw = (tf and tf.valid) and tonumber(tf.text) or 0
    if not raw or raw ~= raw then
      raw = 0
    end
    if raw > 2147483647 then
      raw = 2147483647
    elseif raw < -2147483648 then
      raw = -2147483648
    end
    cond.right_type = "constant"
    cond.right_constant = math.floor(raw)
    cond.right_signal = nil
    cond.right_wire = nil
  end
  close_picker_for_player(player_index)
  M.rebuild_for_entity(entry.entity.unit_number, tags.ss_step)
end

local function apply_label_editor(player_index, tags)
  local entry, gui_state = get_bound_entry(player_index)
  if not (entry and gui_state) then
    close_label_editor_for_player(player_index)
    return
  end
  local step = entry.config.steps[tags.ss_step]
  if step then
    local tf = gui_state.label_tf
    local text = (tf and tf.valid) and tf.text or ""
    text = config_lib.truncate_label(text)
    step.label = (text ~= "") and text or nil
  end
  close_label_editor_for_player(player_index)
  M.rebuild_for_entity(entry.entity.unit_number, tags.ss_step)
end

function M.on_gui_opened(event)
  local entity = event.entity
  if not (entity and entity.valid) then
    return
  end
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then
    return
  end
  -- Prevent opening raw vanilla arithmetic-combinator GUI on unbuilt step-sequencer ghosts.
  if entity.type == "entity-ghost" and entity.ghost_name == ENTITY_NAME then
    player.opened = nil
    if player.create_local_flying_text then
      player.create_local_flying_text({
        text = { "step-sequencer.gui-ghost-notice" },
        position = entity.position,
      })
    elseif player.print then
      player.print({ "step-sequencer.gui-ghost-notice" })
    end
    return
  end
  if entity.name ~= ENTITY_NAME then
    return
  end
  local entry = runtime.get_entry(entity.unit_number) or runtime.register_entity(entity, nil, nil)
  if entry then
    M.open_for_player(player, entry)
  end
end

function M.on_gui_closed(event)
  local element = event.element
  if element and element.valid and element.name == FRAME_NAME then
    M.close_for_player(event.player_index)
  end
end

function M.on_gui_confirmed(event)
  local elem = event.element
  if not (elem and elem.valid) then
    return
  end
  local tags = elem.tags
  if not tags then
    return
  end
  if tags.ss_action == "picker_constant_confirm" then
    apply_picker_constant(event.player_index, tags)
  elseif tags.ss_action == "label_editor_confirm" then
    apply_label_editor(event.player_index, tags)
  elseif tags.ss_action == "time_value" then
    local entry, gui_state = get_bound_entry(event.player_index)
    if entry and commit_time_draft(entry, gui_state, tags.ss_step, elem.text, nil) then
      M.refresh_live(gui_state, entry)
      sync_other_viewers(entry.entity.unit_number, event.player_index)
    end
  end
end

function M.on_gui_click(event)
  local elem = event.element
  if not (elem and elem.valid) then
    return
  end
  local tags = elem.tags
  local action = tags and tags.ss_action
  if not action then
    return
  end

  if action == "close" then
    M.close_for_player(event.player_index)
    return
  elseif action == "close_picker" then
    close_picker_for_player(event.player_index)
    return
  elseif action == "close_label_editor" then
    close_label_editor_for_player(event.player_index)
    return
  elseif action == "picker_constant_confirm" then
    if elem.type == "button" then
      apply_picker_constant(event.player_index, tags)
    end
    return
  elseif action == "label_editor_confirm" then
    if elem.type == "button" then
      apply_label_editor(event.player_index, tags)
    end
    return
  end

  local entry, gui_state = get_bound_entry(event.player_index)
  if not entry then
    return
  end
  local unit_number = entry.entity.unit_number

  if action == "open_right_picker" then
    flush_pending_time_drafts(gui_state)
    local cond = get_target_condition(entry, tags)
    local player = game.get_player(event.player_index)
    if cond and player and player.valid then
      open_right_picker(player, cond, tags)
    end
  elseif action == "open_label_editor" then
    flush_pending_time_drafts(gui_state)
    local step = entry.config.steps[tags.ss_step]
    local player = game.get_player(event.player_index)
    if step and player and player.valid then
      open_label_editor(player, tags.ss_step, step.label)
    end
  elseif action == "manual_reset" then
    evaluator.manual_reset(entry)
    runtime.sync_output(entry, true)
    M.refresh_live(gui_state, entry)
  elseif action == "manual_advance" then
    evaluator.manual_advance(entry)
    runtime.sync_output(entry, true)
    M.refresh_live(gui_state, entry)
  elseif action == "set_reset" then
    flush_pending_time_drafts(gui_state)
    entry.config.reset_condition = empty_circuit_condition()
    M.rebuild_for_entity(unit_number)
  elseif action == "clear_reset" then
    flush_pending_time_drafts(gui_state)
    entry.config.reset_condition = nil
    M.rebuild_for_entity(unit_number)
  elseif action == "add_step" then
    flush_pending_time_drafts(gui_state)
    local steps = entry.config.steps
    if #steps < config_lib.MAX_STEPS then
      steps[#steps + 1] = {}
      if #steps == 1 then
        entry.current_step = 1
        entry.elapsed_ticks = 0
        runtime.sync_output(entry, true)
      end
      M.rebuild_for_entity(unit_number, #steps)
    end
  elseif action == "move_up" then
    flush_pending_time_drafts(gui_state)
    local idx = tags.ss_step
    if idx and idx > 1 then
      entry.current_step = config_lib.move_step(entry.config, entry.current_step, idx, idx - 1)
      runtime.sync_output(entry, false)
      M.rebuild_for_entity(unit_number, idx - 1)
    end
  elseif action == "move_down" then
    flush_pending_time_drafts(gui_state)
    local idx = tags.ss_step
    if idx and idx < #entry.config.steps then
      entry.current_step = config_lib.move_step(entry.config, entry.current_step, idx, idx + 1)
      runtime.sync_output(entry, false)
      M.rebuild_for_entity(unit_number, idx + 1)
    end
  elseif action == "delete_step" then
    flush_pending_time_drafts(gui_state)
    local idx = tags.ss_step
    if idx then
      entry.current_step, entry.elapsed_ticks =
        config_lib.delete_step(entry.config, entry.current_step, entry.elapsed_ticks, idx)
      runtime.sync_output(entry, true)
      M.rebuild_for_entity(unit_number, math.min(idx, #entry.config.steps))
    end
  end
end

local function notify_unsupported_signal(player_index, entity)
  local player = game.get_player(player_index)
  if not (player and player.valid) then
    return
  end
  if player.play_sound then
    player.play_sound({ path = "utility/cannot_build" })
  end
  if player.create_local_flying_text then
    player.create_local_flying_text({
      text = { "step-sequencer.gui-special-signal-notice" },
      position = entity and entity.valid and entity.position or nil,
      create_at_cursor = true,
    })
  elseif player.print then
    player.print({ "step-sequencer.gui-special-signal-notice" })
  end
end

function M.on_gui_elem_changed(event)
  local elem = event.element
  if not (elem and elem.valid) then
    return
  end
  local tags = elem.tags
  local action = tags and tags.ss_action
  if not action then
    return
  end

  local entry, gui_state = get_bound_entry(event.player_index)
  if not entry then
    return
  end

  if action == "output_signal" then
    local val = elem.elem_value
    if val ~= nil and not runtime.is_valid_signal(val) then
      elem.elem_value = entry.config.output_signal
      notify_unsupported_signal(event.player_index, entry.entity)
      return
    end
    entry.config.output_signal = val
    runtime.sync_output(entry, true)
    M.refresh_live(gui_state, entry)
    sync_other_viewers(entry.entity.unit_number, event.player_index)
  elseif action == "left_signal" then
    local cond = get_target_condition(entry, tags)
    if cond then
      local val = elem.elem_value
      if val and runtime.is_valid_signal(val) then
        cond.left_signal = val
        M.refresh_live(gui_state, entry)
        sync_other_viewers(entry.entity.unit_number, event.player_index)
      else
        elem.elem_value = cond.left_signal
        if val ~= nil then
          notify_unsupported_signal(event.player_index, entry.entity)
        end
      end
    end
  elseif action == "picker_signal" then
    local cond = get_target_condition(entry, tags)
    if cond and elem.elem_value then
      if not runtime.is_valid_signal(elem.elem_value) then
        elem.elem_value = nil
        notify_unsupported_signal(event.player_index, entry.entity)
        return
      end
      cond.right_type = "signal"
      cond.right_signal = elem.elem_value
      cond.right_wire = cond.right_wire or "both"
      cond.right_constant = nil
      close_picker_for_player(event.player_index)
      M.rebuild_for_entity(entry.entity.unit_number, tags.ss_step)
    end
  end
end

function M.on_gui_switch_state_changed(event)
  local elem = event.element
  if not (elem and elem.valid) then
    return
  end
  local tags = elem.tags
  if not (tags and tags.ss_action == "end_behavior") then
    return
  end
  local entry = get_bound_entry(event.player_index)
  if not entry then
    return
  end
  -- Auto-loop switch: left = Off ("halt"), right = On ("loop")
  entry.config.end_behavior = (elem.switch_state == "left") and "halt" or "loop"
  sync_other_viewers(entry.entity.unit_number, event.player_index)
end

function M.on_gui_selection_state_changed(event)
  local elem = event.element
  if not (elem and elem.valid) then
    return
  end
  local tags = elem.tags
  local action = tags and tags.ss_action
  if not action then
    return
  end

  local entry, gui_state = get_bound_entry(event.player_index)
  if not entry then
    return
  end
  local unit_number = entry.entity.unit_number

  if action == "scan_interval" then
    local new_interval = SCAN_INTERVAL_VALUES[elem.selected_index] or 1
    runtime.update_scan_interval(entry, new_interval)
    sync_other_viewers(unit_number, event.player_index)
  elseif action == "comparator" then
    local cond = get_target_condition(entry, tags)
    if cond then
      cond.comparator = COMPARATOR_VALUES[elem.selected_index] or "="
      sync_other_viewers(unit_number, event.player_index)
    end
  elseif action == "trigger_mode" then
    flush_pending_time_drafts(gui_state)
    local step = entry.config.steps[tags.ss_step]
    if step then
      local idx = elem.selected_index
      if idx == 1 then
        step.trigger = nil
      elseif idx == 2 then
        step.trigger = {
          mode = "circuit",
          condition = default_circuit_condition(),
        }
      elseif idx == 3 then
        step.trigger = {
          mode = "time",
          duration_ticks = 300,
        }
      end
      if tags.ss_step == entry.current_step then
        entry.elapsed_ticks = 0
      end
      M.rebuild_for_entity(unit_number, tags.ss_step)
    end
  elseif action == "time_unit" then
    if commit_time_draft(entry, gui_state, tags.ss_step, nil, elem.selected_index) then
      M.refresh_live(gui_state, entry)
      sync_other_viewers(unit_number, event.player_index)
    end
  end
end

function M.on_gui_checked_state_changed(event)
  local elem = event.element
  if not (elem and elem.valid) then
    return
  end
  local tags = elem.tags
  local action = tags and tags.ss_action
  if not action then
    return
  end

  local entry, gui_state = get_bound_entry(event.player_index)
  if not entry then
    return
  end
  local cond = get_target_condition(entry, tags)
  if not cond then
    return
  end

  local is_left = action == "left_red" or action == "left_green"
  local is_right = action == "right_red" or action == "right_green"
  if not is_left and not is_right then
    return
  end

  local cur_wire = is_left and cond.left_wire or (cond.right_wire or "both")
  local red = wire_has_red(cur_wire)
  local green = wire_has_green(cur_wire)
  if action == "left_red" or action == "right_red" then
    red = elem.state
  else
    green = elem.state
  end

  local mode = wires_to_mode(red, green)
  if is_left then
    cond.left_wire = mode
  else
    cond.right_wire = mode
  end

  if not red and not green then
    flush_pending_time_drafts(gui_state)
    M.rebuild_for_entity(entry.entity.unit_number, tags.ss_step)
  else
    M.refresh_live(gui_state, entry)
    sync_other_viewers(entry.entity.unit_number, event.player_index)
  end
end

function M.on_gui_text_changed(event)
  local elem = event.element
  if not (elem and elem.valid) then
    return
  end
  local tags = elem.tags
  local action = tags and tags.ss_action
  if not action then
    return
  end

  local entry, gui_state = get_bound_entry(event.player_index)
  if not entry then
    return
  end

  if action == "time_value" then
    local step = entry.config.steps[tags.ss_step]
    if step and step.trigger and step.trigger.mode == "time" then
      gui_state.pending_time_drafts = gui_state.pending_time_drafts or {}
      gui_state.pending_time_drafts[tags.ss_step] = elem.text
    end
  end
end

return M
