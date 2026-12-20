local M = {}

M.UNIT_ITEMS = { "t", "s", "m" }
M.UNIT_MULTIPLIERS = { 1, 60, 3600 }

--- Splits an internal duration_ticks into a friendly (value, unit_index) pair.
---@param ticks integer
---@return number value
---@return integer unit_index  1="t", 2="s", 3="m"
function M.ticks_to_value_unit(ticks)
  ticks = tonumber(ticks) or 60
  if ticks < 1 then
    ticks = 1
  end
  if ticks >= 3600 and ticks % 3600 == 0 then
    return ticks / 3600, 3
  elseif ticks >= 60 and ticks % 60 == 0 then
    return ticks / 60, 2
  elseif ticks >= 60 and (ticks * 10) % 60 == 0 then
    return ticks / 60, 2
  end
  return math.floor(ticks), 1
end

--- Converts a UI (value, unit_index) pair into integer duration_ticks >= 1.
---@param value number|string
---@param unit_index integer
---@return integer
function M.value_unit_to_ticks(value, unit_index)
  local num = tonumber(value)
  if not num or num ~= num or num <= 0 then
    return 1
  end
  local mult = M.UNIT_MULTIPLIERS[unit_index] or 60
  local ticks = math.floor(num * mult + 0.5)
  if ticks < 1 then
    return 1
  end
  if ticks > 2147483647 then
    return 2147483647
  end
  return ticks
end

local function format_compact_duration(ticks)
  if ticks >= 3600 and ticks % 3600 == 0 then
    return string.format("%dm", ticks / 3600)
  elseif ticks >= 60 then
    if ticks % 60 == 0 then
      return string.format("%ds", ticks / 60)
    end
    return string.format("%.1fs", ticks / 60)
  end
  return string.format("%dt", math.floor(ticks))
end

--- Formats live elapsed time for the GUI telemetry bar.
---@param elapsed_ticks integer
---@param duration_ticks integer|nil  Non-nil when active step is a timed trigger
---@return string
function M.format_elapsed(elapsed_ticks, duration_ticks)
  local elapsed = tonumber(elapsed_ticks) or 0
  if elapsed < 0 then
    elapsed = 0
  end
  if duration_ticks and duration_ticks > 0 then
    if duration_ticks < 60 then
      return string.format("%dt / %dt", math.floor(elapsed), math.floor(duration_ticks))
    end
    return string.format("%.1fs / %s", elapsed / 60, format_compact_duration(duration_ticks))
  end
  return string.format("%.1fs", elapsed / 60)
end

return M
