local config = require("scripts.lib.config")

local M = {}

M.INTERVAL_LIST = config.INTERVAL_LIST

--- Creates an empty deterministic interval-bucket table.
---@return table
function M.new()
  local buckets = {}
  for i = 1, #M.INTERVAL_LIST do
    local interval = M.INTERVAL_LIST[i]
    local slots = {}
    for s = 0, interval - 1 do
      slots[s] = { list = {}, index = {} }
    end
    buckets[interval] = slots
  end
  return buckets
end

local function get_unit_slot(buckets, unit_number, interval)
  local slots = buckets[interval]
  if not slots then
    return buckets[1][0]
  end
  return slots[unit_number % interval]
end

--- Adds a unit_number to the slot (unit_number % interval) in O(1).
---@param buckets table
---@param unit_number integer
---@param interval integer
function M.add(buckets, unit_number, interval)
  local slot = get_unit_slot(buckets, unit_number, interval)
  if slot.index[unit_number] then
    return
  end
  local list = slot.list
  local pos = #list + 1
  list[pos] = unit_number
  slot.index[unit_number] = pos
end

--- Removes a unit_number from its interval bucket in O(1) via swap-with-last.
---@param buckets table
---@param unit_number integer
---@param interval integer
function M.remove(buckets, unit_number, interval)
  local slot = get_unit_slot(buckets, unit_number, interval)
  local pos = slot.index[unit_number]
  if not pos then
    return
  end
  local list = slot.list
  local last_idx = #list
  if pos ~= last_idx then
    local last_unit = list[last_idx]
    list[pos] = last_unit
    slot.index[last_unit] = pos
  end
  list[last_idx] = nil
  slot.index[unit_number] = nil
end

--- Moves a unit_number between interval buckets when scan_interval changes.
---@param buckets table
---@param unit_number integer
---@param old_interval integer
---@param new_interval integer
function M.move(buckets, unit_number, old_interval, new_interval)
  if old_interval == new_interval then
    return
  end
  M.remove(buckets, unit_number, old_interval)
  M.add(buckets, unit_number, new_interval)
end

--- Returns the deterministic list of unit_numbers scheduled for (interval, tick).
--- Matches (tick + unit_number) % interval == 0.
---@param buckets table
---@param interval integer
---@param tick integer
---@return integer[]
function M.get_active_list(buckets, interval, tick)
  local slots = buckets[interval]
  if not slots then
    return {}
  end
  local slot_idx = (-tick) % interval
  return slots[slot_idx].list
end

--- Rebuilds all buckets deterministically from a sequencers map (sorted by unit_number).
---@param sequencers table<integer, table>
---@return table
function M.rebuild(sequencers)
  local buckets = M.new()
  local ids = {}
  local n = 0
  for unit_number in pairs(sequencers) do
    n = n + 1
    ids[n] = unit_number
  end
  table.sort(ids)
  for i = 1, n do
    local id = ids[i]
    local entry = sequencers[id]
    local interval = (entry and entry.config and entry.config.scan_interval) or 1
    M.add(buckets, id, interval)
  end
  return buckets
end

return M
