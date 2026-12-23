local config_lib = require("scripts.lib.config")
local evaluator = require("scripts.lib.evaluator")
local buckets_lib = require("scripts.lib.buckets")
local led = require("scripts.led")

local M = {}

local ENTITY_NAME = "step-sequencer"
local INTERVAL_LIST = buckets_lib.INTERVAL_LIST
local INTERVAL_COUNT = #INTERVAL_LIST
local eval_tick = evaluator.evaluate_tick
local get_active_list = buckets_lib.get_active_list
local led_sync = led.sync

local WIRE_IN_RED = defines.wire_connector_id.combinator_input_red
local WIRE_IN_GREEN = defines.wire_connector_id.combinator_input_green
local STATUS_NO_POWER = defines.entity_status.no_power
local STATUS_LOW_POWER = defines.entity_status.low_power
local STATUS_FROZEN = defines.entity_status.frozen

-- Reusable arithmetic-combinator parameter buffer (all 4 fields rewritten on every sync_output call).
local PARAMS_BUF = {
  first_constant = 0,
  second_constant = 0,
  operation = "+",
  output_signal = nil,
}

-- Optional hooks registered by GUI module (Milestone 4).
M.on_entity_unregistered = nil
M.on_entity_config_pasted = nil
M.on_configuration_changed_gui = nil

-- Single file-local entity reference + reader to keep on_tick strictly zero-allocation.
local active_entity

local function read_signal(sig, wire)
  if wire == "red" then
    return active_entity.get_signal(sig, WIRE_IN_RED)
  elseif wire == "green" then
    return active_entity.get_signal(sig, WIRE_IN_GREEN)
  else
    return active_entity.get_signal(sig, WIRE_IN_RED, WIRE_IN_GREEN)
  end
end

--- Returns true if the sequencer has usable power and is not frozen (brownouts keep running;
--- disconnected residual-energy low_power, dead-grid no_power, and Aquilo frozen pause).
---@param entity LuaEntity
---@return boolean
function M.is_entity_powered(entity)
  local status = entity.status
  if status == STATUS_NO_POWER or status == STATUS_FROZEN then
    return false
  end
  if status == STATUS_LOW_POWER and entity.is_connected_to_electric_network
    and not entity.is_connected_to_electric_network()
  then
    return false
  end
  return true
end

--- Validates a Factorio 2.0/2.1 SignalID against loaded prototypes (strips removed-mod and special signals).
---@param sig table
---@return boolean
function M.is_valid_signal(sig)
  if type(sig) ~= "table" or type(sig.name) ~= "string" then
    return false
  end
  if sig.quality ~= nil then
    if type(sig.quality) ~= "string" or not (prototypes.quality and prototypes.quality[sig.quality]) then
      return false
    end
  end
  local sig_type = (sig.type == nil) and "item" or sig.type
  if sig_type == "item" then
    return prototypes.item[sig.name] ~= nil
  elseif sig_type == "fluid" then
    return prototypes.fluid[sig.name] ~= nil
  elseif sig_type == "virtual" then
    if sig.name == "signal-unknown" or sig.name == "signal-any-quality" then
      return false
    end
    local proto = prototypes.virtual_signal[sig.name]
    return proto ~= nil and not proto.special
  elseif sig_type == "entity" then
    return prototypes.entity[sig.name] ~= nil
  elseif sig_type == "recipe" then
    return prototypes.recipe[sig.name] ~= nil
  elseif sig_type == "space-location" then
    return prototypes.space_location ~= nil and prototypes.space_location[sig.name] ~= nil
  elseif sig_type == "asteroid-chunk" then
    return prototypes.asteroid_chunk ~= nil and prototypes.asteroid_chunk[sig.name] ~= nil
  elseif sig_type == "quality" then
    return prototypes.quality ~= nil and prototypes.quality[sig.name] ~= nil
  end
  return false
end

--- Ensures all top-level storage tables exist.
function M.ensure_storage()
  storage.sequencers = storage.sequencers or {}
  storage.buckets = storage.buckets or buckets_lib.new()
  storage.open_guis = storage.open_guis or {}
  storage.destroy_registrations = storage.destroy_registrations or {}
  storage.pending_death_configs = storage.pending_death_configs or {}
  storage.pending_paste_restore = storage.pending_paste_restore or {}
  storage.pending_replace = storage.pending_replace or {}
  storage.pos_index = storage.pos_index or {}
end

local function make_pos_key(entity)
  local pos = entity.position
  if not pos then
    return nil
  end
  local surf = entity.surface_index or (entity.surface and entity.surface.index) or 1
  return tostring(surf) .. ":" .. tostring(pos.x) .. ":" .. tostring(pos.y)
end

local function reindex_entry(entry)
  if not (entry and entry.entity and entry.entity.valid) then
    return
  end
  local unit_number = entry.entity.unit_number
  if entry.pos_key and storage.pos_index and storage.pos_index[entry.pos_key] == unit_number then
    storage.pos_index[entry.pos_key] = nil
  end
  local pos_key = make_pos_key(entry.entity)
  entry.pos_key = pos_key
  if pos_key and storage.pos_index then
    storage.pos_index[pos_key] = unit_number
  end
end

--- Writes the arithmetic-combinator shell output only when dirty or forced.
---@param entry table
---@param force boolean|nil
---@param is_powered boolean|nil
function M.sync_output(entry, force, is_powered)
  if not force and entry.last_emitted_step == entry.current_step then
    return
  end
  local entity = entry.entity
  if not (entity and entity.valid) then
    return
  end
  local control = entry.control
  if not (control and control.valid) then
    control = entity.get_or_create_control_behavior()
    entry.control = control
    if not (control and control.valid) then
      return
    end
  end

  local out_sig = entry.config.output_signal
  if entry.current_step > 0 and out_sig ~= nil then
    PARAMS_BUF.second_constant = entry.current_step
    PARAMS_BUF.output_signal = out_sig
  else
    PARAMS_BUF.second_constant = 0
    PARAMS_BUF.output_signal = nil
  end
  control.parameters = PARAMS_BUF
  entry.last_emitted_step = entry.current_step
  led_sync(entry, force, is_powered)
end

--- Returns the runtime entry for a unit_number, if registered.
---@param unit_number integer
---@return table|nil
function M.get_entry(unit_number)
  return storage.sequencers and storage.sequencers[unit_number]
end

--- Updates a sequencer's scan_interval and moves it to the matching bucket.
---@param entry table
---@param new_interval integer
function M.update_scan_interval(entry, new_interval)
  if not config_lib.ALLOWED_INTERVALS[new_interval] then
    return
  end
  local old_interval = entry.config.scan_interval or 1
  if old_interval == new_interval then
    return
  end
  entry.config.scan_interval = new_interval
  if entry.entity and entry.entity.valid then
    buckets_lib.move(storage.buckets, entry.entity.unit_number, old_interval, new_interval)
  end
end

--- Removes a sequencer from storage, buckets, LED rendering, and notifies open GUIs.
---@param unit_number integer
function M.unregister_unit_number(unit_number)
  if not unit_number then
    return
  end
  local entry = storage.sequencers and storage.sequencers[unit_number]
  if not entry then
    return
  end
  local interval = (entry.config and entry.config.scan_interval) or 1
  if storage.buckets then
    buckets_lib.remove(storage.buckets, unit_number, interval)
  end
  if entry.pos_key and storage.pos_index and storage.pos_index[entry.pos_key] == unit_number then
    storage.pos_index[entry.pos_key] = nil
  end
  led.destroy(entry)
  storage.sequencers[unit_number] = nil
  if M.on_entity_unregistered then
    M.on_entity_unregistered(unit_number)
  end
end

local function is_nonnegative_integer(v)
  return type(v) == "number" and v >= 0 and v < math.huge and v % 1 == 0
end

--- Reconciles current_step and elapsed_ticks against #steps on cold paths (register, apply_config, migration).
---@param step_count integer
---@param raw_step any
---@param raw_elapsed any
---@return integer current_step
---@return integer elapsed_ticks
local function reconcile_runtime_state(step_count, raw_step, raw_elapsed)
  if step_count == 0 then
    return 0, 0
  end
  if is_nonnegative_integer(raw_step) and raw_step <= step_count then
    local elapsed = is_nonnegative_integer(raw_elapsed) and raw_elapsed or 0
    return raw_step, elapsed
  end
  return 1, 0
end

--- Applies a new config to an existing tracked sequencer (paste, blueprint-over, migration).
---@param entry table
---@param raw_config table|nil
---@param preserve_runtime boolean|nil
function M.apply_config(entry, raw_config, preserve_runtime)
  if not (entry and entry.entity and entry.entity.valid) then
    return
  end
  local old_interval = (entry.config and entry.config.scan_interval) or 1
  local clean = config_lib.migrate_and_sanitize_config(raw_config, M.is_valid_signal)
  entry.config = clean
  buckets_lib.move(storage.buckets, entry.entity.unit_number, old_interval, clean.scan_interval)

  local count = #clean.steps
  if preserve_runtime then
    entry.current_step, entry.elapsed_ticks = reconcile_runtime_state(count, entry.current_step, entry.elapsed_ticks)
  else
    entry.current_step = (count > 0) and 1 or 0
    entry.elapsed_ticks = 0
  end

  M.sync_output(entry, true)
  if M.on_entity_config_pasted then
    M.on_entity_config_pasted(entry.entity.unit_number)
  end
end

--- Registers a newly placed, revived, or cloned step-sequencer entity.
---@param entity LuaEntity
---@param raw_config table|nil
---@param runtime_override table|nil  { current_step, elapsed_ticks }
---@return table|nil
function M.register_entity(entity, raw_config, runtime_override)
  if not (entity and entity.valid and entity.name == ENTITY_NAME) then
    return nil
  end
  M.ensure_storage()

  local unit_number = entity.unit_number
  if storage.sequencers[unit_number] then
    M.unregister_unit_number(unit_number)
  end

  local cfg = config_lib.migrate_and_sanitize_config(raw_config, M.is_valid_signal)
  local control = entity.get_or_create_control_behavior()
  local step_count = #cfg.steps

  local current_step = (step_count > 0) and 1 or 0
  local elapsed_ticks = 0
  if runtime_override then
    current_step, elapsed_ticks = reconcile_runtime_state(
      step_count,
      runtime_override.current_step,
      runtime_override.elapsed_ticks
    )
  end

  local pos_key = make_pos_key(entity)
  local entry = {
    entity = entity,
    control = control,
    config = cfg,
    current_step = current_step,
    elapsed_ticks = elapsed_ticks,
    last_emitted_step = nil,
    led_render_id = nil,
    pos_key = pos_key,
  }

  storage.sequencers[unit_number] = entry
  if pos_key then
    storage.pos_index[pos_key] = unit_number
  end
  buckets_lib.add(storage.buckets, unit_number, cfg.scan_interval)

  local reg_num = script.register_on_object_destroyed(entity)
  storage.destroy_registrations[reg_num] = unit_number

  M.sync_output(entry, true)
  return entry
end

--- Hot-path tick handler: iterates only active interval sub-buckets.
---@param event EventData.on_tick
function M.on_tick(event)
  local pending_undo = storage.pending_undo_tags
  if pending_undo then
    storage.pending_undo_tags = nil
    M.flush_pending_undo_tags(pending_undo)
  end

  local sequencers = storage.sequencers
  local buckets = storage.buckets
  if not (sequencers and buckets) then
    return
  end

  local tick = event.tick
  for i = 1, INTERVAL_COUNT do
    local interval = INTERVAL_LIST[i]
    local list = get_active_list(buckets, interval, tick)
    for j = #list, 1, -1 do
      local unit_number = list[j]
      local entry = sequencers[unit_number]
      if not entry then
        buckets_lib.remove(buckets, unit_number, interval)
      else
        local entity = entry.entity
        if not entity or not entity.valid then
          M.unregister_unit_number(unit_number)
        else
          local status = entity.status
          local is_powered = status ~= STATUS_NO_POWER
            and status ~= STATUS_FROZEN
            and (status ~= STATUS_LOW_POWER or entity.is_connected_to_electric_network())
          if not is_powered or (entry.current_step == 0 and not entry.config.reset_condition) then
            if entry.last_visual_powered ~= is_powered then
              led_sync(entry, false, is_powered)
            end
          else
            active_entity = entity
            local changed = eval_tick(entry, is_powered, read_signal)
            if changed then
              M.sync_output(entry, false, is_powered)
            elseif entry.last_visual_powered ~= is_powered then
              led_sync(entry, false, is_powered)
            end
          end
        end
      end
    end
  end
  active_entity = nil
end

function M.on_player_rotated_entity(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.name == ENTITY_NAME) then
    return
  end
  local entry = M.get_entry(entity.unit_number)
  if entry then
    reindex_entry(entry)
    led.sync(entry, true)
  end
end

function M.on_entity_teleported(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.name == ENTITY_NAME) then
    return
  end
  local entry = M.get_entry(entity.unit_number)
  if entry then
    reindex_entry(entry)
    led.sync(entry, true)
  end
end

function M.on_built(event)
  local entity = event.entity or event.destination
  if not (entity and entity.valid and entity.name == ENTITY_NAME) then
    return
  end
  M.ensure_storage()
  local tags = event.tags
  local raw_cfg = tags and tags.step_sequencer or nil
  local runtime_override = nil

  -- Fast-replace / quality upgrade recovery: handles both event orders:
  -- (a) engine invalidates old entity before on_built (via pos_index), and
  -- (b) engine raises mined before on_built on the same tick (via pending_replace stash).
  if raw_cfg == nil then
    local pos_key = make_pos_key(entity)
    local prev_unit = pos_key and storage.pos_index[pos_key]
    if prev_unit and prev_unit ~= entity.unit_number then
      local prev_entry = storage.sequencers[prev_unit]
      if prev_entry and (not prev_entry.entity or not prev_entry.entity.valid) then
        raw_cfg = prev_entry.config
        runtime_override = {
          current_step = prev_entry.current_step,
          elapsed_ticks = prev_entry.elapsed_ticks,
        }
        M.unregister_unit_number(prev_unit)
      end
    end
    if raw_cfg == nil and pos_key and storage.pending_replace then
      local stash = storage.pending_replace[pos_key]
      if stash then
        storage.pending_replace[pos_key] = nil
        local cur_tick = event.tick or (game and game.tick)
        if cur_tick == nil or stash.tick == cur_tick then
          raw_cfg = stash.config
          runtime_override = {
            current_step = stash.current_step,
            elapsed_ticks = stash.elapsed_ticks,
          }
        end
      end
    end
  end

  M.register_entity(entity, raw_cfg, runtime_override)
end

function M.on_entity_died(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.name == ENTITY_NAME) then
    return
  end
  M.ensure_storage()
  local unit_number = entity.unit_number
  local entry = storage.sequencers[unit_number]
  if entry then
    storage.pending_death_configs[unit_number] = config_lib.serialize_for_blueprint(entry.config, M.is_valid_signal)
  end
  M.unregister_unit_number(unit_number)
end

function M.on_post_entity_died(event)
  if not storage.pending_death_configs then
    return
  end
  local unit_number = event.unit_number
  local cfg = unit_number and storage.pending_death_configs[unit_number]
  if not cfg then
    return
  end
  storage.pending_death_configs[unit_number] = nil
  local ghost = event.ghost
  if ghost and ghost.valid then
    local tags = ghost.tags or {}
    tags.step_sequencer = cfg
    ghost.tags = tags
  end
end

function M.on_blueprint_settings_pasted(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.name == ENTITY_NAME) then
    return
  end
  local entry = M.get_entry(entity.unit_number)
  if not entry then
    local raw_cfg = event.tags and event.tags.step_sequencer or nil
    M.register_entity(entity, raw_cfg, nil)
    return
  end
  local raw_cfg = event.tags and event.tags.step_sequencer or nil
  if raw_cfg then
    M.apply_config(entry, raw_cfg, false)
  else
    -- Engine may have overwritten shell arithmetic parameters; restore live sequencer output & orientation.
    M.sync_output(entry, true)
  end
end

local function try_tag_undo_action(player_index, action_type, surf_idx, pos_x, pos_y, tag_key, tag_val, max_items)
  local player = game and game.get_player and game.get_player(player_index)
  local stack = player and player.valid and player.undo_redo_stack
  if not (stack and stack.get_undo_item_count) then
    return false
  end
  local count = stack.get_undo_item_count()
  if count <= 0 then
    return false
  end
  local limit = math.min(count, max_items or 1)
  for item_idx = 1, limit do
    local actions = stack.get_undo_item(item_idx)
    if actions then
      for idx = #actions, 1, -1 do
        local act = actions[idx]
        local target = act.target
        if act.type == action_type
          and target
          and target.name == ENTITY_NAME
          and act.surface_index == surf_idx
          and target.position
          and math.abs(target.position.x - pos_x) < 0.01
          and math.abs(target.position.y - pos_y) < 0.01
          and not (act.tags and act.tags[tag_key])
        then
          stack.set_undo_tag(item_idx, idx, tag_key, tag_val)
          return true
        end
      end
    end
  end
  return false
end

function M.flush_pending_undo_tags(pending)
  for i = 1, #pending do
    local req = pending[i]
    try_tag_undo_action(req.player_index, req.action_type, req.surf_idx, req.x, req.y, req.tag_key, req.tag_val, 4)
  end
end

local function tag_undo_action(player_index, entity, action_type, tag_key, tag_val)
  if not (player_index and entity and entity.valid) then
    return
  end
  local pos = entity.position
  local surf_idx = entity.surface_index or (entity.surface and entity.surface.index)
  if not (pos and surf_idx) then
    return
  end
  -- Factorio 2.0/2.1 pushes the undo item AFTER on_player_mined_entity / on_entity_settings_pasted
  -- returns; try immediately first, and if not on the stack yet, flush on the very next tick.
  if try_tag_undo_action(player_index, action_type, surf_idx, pos.x, pos.y, tag_key, tag_val, 1) then
    return
  end
  M.ensure_storage()
  local pending = storage.pending_undo_tags
  if not pending then
    pending = {}
    storage.pending_undo_tags = pending
  end
  pending[#pending + 1] = {
    player_index = player_index,
    action_type = action_type,
    surf_idx = surf_idx,
    x = pos.x,
    y = pos.y,
    tag_key = tag_key,
    tag_val = tag_val,
  }
end

local function tag_undo_removal(player_index, entity, entry)
  if not entry then
    return
  end
  local serialized = config_lib.serialize_for_blueprint(entry.config, M.is_valid_signal)
  tag_undo_action(player_index, entity, "removed-entity", "step_sequencer", serialized)
end

function M.on_marked_for_deconstruction(event)
  local entity = event.entity
  if not (entity and entity.valid and entity.name == ENTITY_NAME) then
    return
  end
  local entry = M.get_entry(entity.unit_number)
  if entry then
    tag_undo_removal(event.player_index, entity, entry)
  end
end

function M.on_destroyed(event)
  local entity = event.entity
  if entity and entity.valid and entity.name == ENTITY_NAME then
    local entry = M.get_entry(entity.unit_number)
    if entry then
      if event.player_index then
        tag_undo_removal(event.player_index, entity, entry)
      end
      -- Same-tick stash for fast-replace / quality upgrades that raise mined before on_built.
      local pos_key = entry.pos_key or make_pos_key(entity)
      local cur_tick = event.tick or (game and game.tick)
      if pos_key and cur_tick ~= nil then
        M.ensure_storage()
        -- Clear stale entries from earlier ticks to keep pending_replace tiny.
        for k, v in pairs(storage.pending_replace) do
          if v.tick ~= cur_tick then
            storage.pending_replace[k] = nil
          end
        end
        storage.pending_replace[pos_key] = {
          tick = cur_tick,
          config = config_lib.serialize_for_blueprint(entry.config, M.is_valid_signal),
          current_step = entry.current_step,
          elapsed_ticks = entry.elapsed_ticks,
        }
      end
    end
    M.unregister_unit_number(entity.unit_number)
  end
end

local function handle_undo_or_redo(event, is_redo)
  local actions = event.actions
  if not actions then
    return
  end
  for i = 1, #actions do
    local act = actions[i]
    local target = act.target
    local surf = act.surface_index and game and game.surfaces and game.surfaces[act.surface_index]
    if surf and target and target.name == ENTITY_NAME and target.position then
      if act.type == "removed-entity" and act.tags and act.tags.step_sequencer then
        local serialized = config_lib.serialize_for_blueprint(act.tags.step_sequencer, M.is_valid_signal)
        local ghosts = surf.find_entities_filtered({
          name = "entity-ghost",
          ghost_name = ENTITY_NAME,
          position = target.position,
          radius = 0.2,
        })
        if #ghosts > 0 then
          for g = 1, #ghosts do
            local ghost = ghosts[g]
            if ghost.valid then
              local gtags = ghost.tags or {}
              gtags.step_sequencer = serialized
              ghost.tags = gtags
            end
          end
        else
          -- Editor / instant-build undo revives a live entity directly without leaving a ghost.
          local entities = surf.find_entities_filtered({
            name = ENTITY_NAME,
            position = target.position,
            radius = 0.2,
          })
          for e = 1, #entities do
            local ent = entities[e]
            local entry = ent.valid and M.get_entry(ent.unit_number)
            if entry then
              M.apply_config(entry, serialized, false)
            end
          end
        end
      elseif act.type == "copy-entity-settings" then
        local entities = surf.find_entities_filtered({
          name = ENTITY_NAME,
          position = target.position,
          radius = 0.2,
        })
        local paste_tag = act.tags and act.tags.step_sequencer_paste
        local target_cfg = paste_tag and (is_redo and paste_tag.after or paste_tag.before) or nil
        for e = 1, #entities do
          local ent = entities[e]
          local entry = ent.valid and M.get_entry(ent.unit_number)
          if entry then
            if target_cfg then
              M.apply_config(entry, target_cfg, false)
            else
              M.sync_output(entry, true)
            end
          end
        end
      end
    end
  end
end

function M.on_undo_applied(event)
  handle_undo_or_redo(event, false)
end

function M.on_redo_applied(event)
  handle_undo_or_redo(event, true)
end

function M.on_object_destroyed(event)
  if not storage.destroy_registrations then
    return
  end
  local reg_num = event.registration_number
  local unit_number = storage.destroy_registrations[reg_num]
  if unit_number then
    storage.destroy_registrations[reg_num] = nil
    M.unregister_unit_number(unit_number)
  end
end

local function resolve_blueprint_target(event)
  -- Factorio 2.0/2.1: event.record is writable during on_player_setup_blueprint even when in
  -- "my blueprints" or clipboard (where valid_for_write may be false).
  local rec = event.record
  if rec ~= nil and rec.valid and rec.type == "blueprint" then
    return rec
  end
  if event.stack and event.stack.valid_for_read and event.stack.is_blueprint then
    return event.stack
  end
  local player = game and game.get_player and game.get_player(event.player_index)
  if not player then
    return nil
  end
  if player.blueprint_to_setup and player.blueprint_to_setup.valid_for_read
    and player.blueprint_to_setup.is_blueprint
  then
    return player.blueprint_to_setup
  end
  if player.cursor_stack and player.cursor_stack.valid_for_read and player.cursor_stack.is_blueprint then
    return player.cursor_stack
  end
  local crec = player.cursor_record
  if crec ~= nil and crec.valid and crec.type == "blueprint" then
    return crec
  end
  return nil
end

function M.on_player_setup_blueprint(event)
  local sequencers = storage.sequencers
  if not (sequencers and next(sequencers)) then
    return
  end
  local bp = resolve_blueprint_target(event)
  if not bp then
    return
  end
  local mapping = event.mapping and event.mapping.get()
  if not mapping then
    return
  end

  for index, entity in pairs(mapping) do
    -- Skip unbuilt ghosts so their existing tags.step_sequencer are preserved verbatim.
    if entity.valid and entity.type ~= "entity-ghost" and entity.name == ENTITY_NAME then
      local entry = sequencers[entity.unit_number]
      if entry then
        local serialized = config_lib.serialize_for_blueprint(entry.config, M.is_valid_signal)
        pcall(bp.set_blueprint_entity_tag, index, "step_sequencer", serialized)
      end
    end
  end
end

local function is_sequencer_or_ghost(entity)
  return entity.name == ENTITY_NAME or (entity.type == "entity-ghost" and entity.ghost_name == ENTITY_NAME)
end

function M.on_pre_entity_settings_pasted(event)
  local src = event.source
  local dst = event.destination
  if not (src and src.valid and dst and dst.valid) then
    return
  end
  if is_sequencer_or_ghost(src) and not is_sequencer_or_ghost(dst) then
    M.ensure_storage()
    local cb = dst.get_control_behavior and dst.get_control_behavior()
    local params = cb and cb.valid and cb.parameters or nil
    storage.pending_paste_restore[event.player_index or 0] = {
      dst = dst,
      params = params,
      description = dst.combinator_description,
    }
  end
end

function M.on_entity_settings_pasted(event)
  local src = event.source
  local dst = event.destination
  if not (src and src.valid and dst and dst.valid) then
    return
  end

  local restore_key = event.player_index or 0
  local snap = storage.pending_paste_restore and storage.pending_paste_restore[restore_key]
  if snap then
    storage.pending_paste_restore[restore_key] = nil
    if snap.dst == dst and not is_sequencer_or_ghost(dst) then
      local cb = dst.get_or_create_control_behavior and dst.get_or_create_control_behavior()
      if cb and cb.valid and snap.params ~= nil then
        cb.parameters = snap.params
      end
      if snap.description ~= nil then
        dst.combinator_description = snap.description
      end
      return
    end
  end

  local dst_is_live = dst.name == ENTITY_NAME
  local dst_is_ghost = dst.type == "entity-ghost" and dst.ghost_name == ENTITY_NAME
  if not dst_is_live and not dst_is_ghost then
    return
  end

  local raw_cfg
  if src.name == ENTITY_NAME then
    local src_entry = M.get_entry(src.unit_number)
    if not src_entry then
      if dst_is_live then
        local dst_entry = M.get_entry(dst.unit_number)
        if dst_entry then
          M.sync_output(dst_entry, true)
        end
      end
      return
    end
    raw_cfg = src_entry.config
  elseif src.type == "entity-ghost" and src.ghost_name == ENTITY_NAME then
    local src_tags = src.tags
    raw_cfg = src_tags and src_tags.step_sequencer or nil
  else
    -- Source is another arithmetic-combinator type (e.g. vanilla arithmetic combinator): engine overwrote
    -- our shell's arithmetic parameters, so force-restore our live sequencer output immediately!
    if dst_is_live then
      local dst_entry = M.get_entry(dst.unit_number)
      if dst_entry then
        M.sync_output(dst_entry, true)
      end
    end
    return
  end

  local serialized = config_lib.serialize_for_blueprint(raw_cfg, M.is_valid_signal)

  if dst_is_live then
    local dst_entry = M.get_entry(dst.unit_number)
    if not dst_entry then
      M.register_entity(dst, serialized, nil)
      return
    end
    local prev_cfg = config_lib.serialize_for_blueprint(dst_entry.config, M.is_valid_signal)
    if event.player_index then
      tag_undo_action(event.player_index, dst, "copy-entity-settings", "step_sequencer_paste", {
        before = prev_cfg,
        after = serialized,
      })
    end
    M.apply_config(dst_entry, serialized, false)
  else
    local tags = dst.tags or {}
    tags.step_sequencer = serialized
    dst.tags = tags
  end
end

function M.on_entity_cloned(event)
  local src = event.source
  local dst = event.destination
  if not (dst and dst.valid and dst.name == ENTITY_NAME) then
    return
  end
  local src_entry = src and src.valid and M.get_entry(src.unit_number) or nil
  local raw_cfg = src_entry and src_entry.config or nil
  local runtime_override = src_entry and {
    current_step = src_entry.current_step,
    elapsed_ticks = src_entry.elapsed_ticks,
  } or nil
  M.register_entity(dst, raw_cfg, runtime_override)
end

local function register_untracked_entities()
  local found = {}
  for _, surface in pairs(game.surfaces) do
    local entities = surface.find_entities_filtered({ name = ENTITY_NAME })
    for i = 1, #entities do
      local entity = entities[i]
      if entity.valid and not storage.sequencers[entity.unit_number] then
        found[#found + 1] = entity
      end
    end
  end
  table.sort(found, function(a, b) return a.unit_number < b.unit_number end)
  for i = 1, #found do
    M.register_entity(found[i], nil, nil)
  end
end

function M.on_init()
  M.ensure_storage()
  register_untracked_entities()
  storage.buckets = buckets_lib.rebuild(storage.sequencers)
end

function M.on_configuration_changed()
  M.ensure_storage()
  if M.on_configuration_changed_gui then
    M.on_configuration_changed_gui()
  end
  storage.pos_index = {}
  local sequencers = storage.sequencers
  local units = {}
  for unit_number in pairs(sequencers) do
    units[#units + 1] = unit_number
  end
  table.sort(units)

  local to_remove = {}
  for i = 1, #units do
    local unit_number = units[i]
    local entry = sequencers[unit_number]
    if not (entry.entity and entry.entity.valid) then
      to_remove[#to_remove + 1] = unit_number
    else
      local pos_key = make_pos_key(entry.entity)
      entry.pos_key = pos_key
      if pos_key then
        storage.pos_index[pos_key] = unit_number
      end
      entry.config = config_lib.migrate_and_sanitize_config(entry.config, M.is_valid_signal)
      entry.current_step, entry.elapsed_ticks =
        reconcile_runtime_state(#entry.config.steps, entry.current_step, entry.elapsed_ticks)
      entry.control = entry.entity.get_or_create_control_behavior()
      M.sync_output(entry, true)
    end
  end

  for i = 1, #to_remove do
    M.unregister_unit_number(to_remove[i])
  end

  register_untracked_entities()
  storage.buckets = buckets_lib.rebuild(sequencers)
end

return M
