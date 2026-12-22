local M = {}

local STATUS_NO_POWER = defines.entity_status.no_power
local STATUS_LOW_POWER = defines.entity_status.low_power
local STATUS_FROZEN = defines.entity_status.frozen
local DIR_NORTH = defines.direction.north
local DIR_EAST = defines.direction.east
local DIR_SOUTH = defines.direction.south
local DIR_WEST = defines.direction.west

-- Exact Factorio tile offsets projected from assets/blender/build_sequencer.py (print_projected_offsets),
-- including the entity sprite shift of util.by_pixel(0, 6) = 0.1875 tiles.
local SCREEN_OFFSETS = {
  [DIR_NORTH] = { 0.0, -0.328 },
  [DIR_EAST] = { -0.04, -0.3563 },
  [DIR_SOUTH] = { 0.0, -0.3845 },
  [DIR_WEST] = { 0.04, -0.3563 },
}

-- 4 left-rail LEDs (1..4) + 4 right-rail LEDs (5..8) per cardinal direction
local LED_OFFSETS = {
  [DIR_NORTH] = {
    { -0.355, -0.4892 }, { -0.355, -0.3711 }, { -0.355, -0.2537 }, { -0.355, -0.1356 },
    { 0.355, -0.4892 }, { 0.355, -0.3711 }, { 0.355, -0.2537 }, { 0.355, -0.1356 },
  },
  [DIR_EAST] = {
    { 0.21, -0.5917 }, { 0.043, -0.5917 }, { -0.123, -0.5917 }, { -0.29, -0.5917 },
    { 0.21, -0.0897 }, { 0.043, -0.0897 }, { -0.123, -0.0897 }, { -0.29, -0.0897 },
  },
  [DIR_SOUTH] = {
    { 0.355, -0.1922 }, { 0.355, -0.3103 }, { 0.355, -0.4277 }, { 0.355, -0.5458 },
    { -0.355, -0.1922 }, { -0.355, -0.3103 }, { -0.355, -0.4277 }, { -0.355, -0.5458 },
  },
  [DIR_WEST] = {
    { -0.21, -0.0897 }, { -0.043, -0.0897 }, { 0.123, -0.0897 }, { 0.29, -0.0897 },
    { -0.21, -0.5917 }, { -0.043, -0.5917 }, { 0.123, -0.5917 }, { 0.29, -0.5917 },
  },
}

-- 4-color banking across 32 steps: 1-8 Green, 9-16 Blue, 17-24 Amber, 25-32 White
local BANK_COLORS = {
  { r = 0.20, g = 1.00, b = 0.35, a = 1.0 },
  { r = 0.25, g = 0.65, b = 1.00, a = 1.0 },
  { r = 1.00, g = 0.68, b = 0.15, a = 1.0 },
  { r = 1.00, g = 1.00, b = 1.00, a = 1.0 },
}

local DISABLED_SCREEN_TINT = { r = 0.45, g = 0.65, b = 0.72, a = 0.85 }
local ACTIVE_SCREEN_TINT = { r = 1.0, g = 1.0, b = 1.0, a = 1.0 }

--- Computes LED slot index (1..8) and bank color for an active step (1..32).
---@param step integer
---@return integer slot_index
---@return table color
function M.step_to_led(step)
  local slot = ((step - 1) % 8) + 1
  local bank = math.floor((step - 1) / 8) + 1
  return slot, BANK_COLORS[bank] or BANK_COLORS[4]
end

local function destroy_obj(obj)
  if obj and obj.valid then
    obj.destroy()
  end
end

--- Destroys all in-world LED and pixel-screen render objects for an entry.
---@param entry table
function M.destroy(entry)
  if not entry then
    return
  end
  destroy_obj(entry.led_render_id)
  destroy_obj(entry.screen_render_id)
  entry.led_render_id = nil
  entry.screen_render_id = nil
  entry.last_visual_step = nil
  entry.last_visual_powered = nil
  entry.last_visual_dir = nil
end

--- Updates the 4+4 side LED and pixel display overlay only when step, power, or direction changes.
---@param entry table
---@param force boolean|nil
---@param is_powered boolean|nil
function M.sync(entry, force, is_powered)
  if not entry then
    return
  end
  local entity = entry.entity
  if not (entity and entity.valid) then
    M.destroy(entry)
    return
  end

  if is_powered == nil then
    local status = entity.status
    if status == STATUS_NO_POWER or status == STATUS_FROZEN then
      is_powered = false
    elseif status == STATUS_LOW_POWER and entity.is_connected_to_electric_network
      and not entity.is_connected_to_electric_network()
    then
      is_powered = false
    else
      is_powered = true
    end
  end
  local step = entry.current_step or 0
  local dir = entity.direction

  if not force
    and entry.last_visual_step == step
    and entry.last_visual_powered == is_powered
    and entry.last_visual_dir == dir
  then
    return
  end

  entry.last_visual_step = step
  entry.last_visual_powered = is_powered
  entry.last_visual_dir = dir

  -- Unpowered: both LEDs and pixel screen go dark
  if not is_powered then
    destroy_obj(entry.led_render_id)
    destroy_obj(entry.screen_render_id)
    entry.led_render_id = nil
    entry.screen_render_id = nil
    return
  end

  local surface = entity.surface
  local screen_offset = SCREEN_OFFSETS[dir] or SCREEN_OFFSETS[DIR_NORTH]

  -- Screen sprite: frame 0 (dim staircase) when disabled, 1..32 (lit 2-digit readout) when active
  local screen_sprite = (step >= 1 and step <= 32)
    and ("step-sequencer-screen-" .. tostring(step))
    or "step-sequencer-screen-0"
  local screen_tint = (step >= 1) and ACTIVE_SCREEN_TINT or DISABLED_SCREEN_TINT

  if entry.screen_render_id and entry.screen_render_id.valid then
    entry.screen_render_id.sprite = screen_sprite
    entry.screen_render_id.color = screen_tint
    entry.screen_render_id.target = { entity = entity, offset = screen_offset }
  else
    entry.screen_render_id = rendering.draw_sprite({
      sprite = screen_sprite,
      surface = surface,
      target = { entity = entity, offset = screen_offset },
      tint = screen_tint,
      x_scale = 0.5,
      y_scale = 0.5,
      render_layer = "higher-object-above",
    })
  end

  -- 4+4 Side LED: dark when disabled (step == 0), lit with bank color when active (1..32)
  if step >= 1 and step <= 32 then
    local slot, color = M.step_to_led(step)
    local led_table = LED_OFFSETS[dir] or LED_OFFSETS[DIR_NORTH]
    local led_offset = led_table[slot]
    if entry.led_render_id and entry.led_render_id.valid then
      entry.led_render_id.color = color
      entry.led_render_id.target = { entity = entity, offset = led_offset }
    else
      entry.led_render_id = rendering.draw_sprite({
        sprite = "step-sequencer-led",
        surface = surface,
        target = { entity = entity, offset = led_offset },
        tint = color,
        x_scale = 0.55,
        y_scale = 0.55,
        render_layer = "higher-object-above",
      })
    end
  else
    destroy_obj(entry.led_render_id)
    entry.led_render_id = nil
  end
end

return M
