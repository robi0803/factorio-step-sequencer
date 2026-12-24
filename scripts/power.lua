local STATUS_NO_POWER = defines.entity_status.no_power
local STATUS_LOW_POWER = defines.entity_status.low_power
local STATUS_FROZEN = defines.entity_status.frozen

local M = {}

-- Grids checked in the current tick, by network id. Reading a grid's flow is slow, and many sequencers share one grid.
-- Rebuilt every tick from game state, so it doesn't belong in storage.
local checked_tick
local delivers = {}

--- Whether any electric network still delivers energy to the entity.
--- The engine reports low_power for a brownout, for a disconnected entity and for a grid whose generators have all
--- stopped, so only the energy that moved in the last network update tells a brownout from a blackout.
---@param entity LuaEntity
---@return boolean
local function receives_energy(entity)
  local tick = game.tick
  if tick ~= checked_tick then
    checked_tick = tick
    delivers = {}
  end
  for _, network in ipairs(entity.electric_networks) do
    local id = network.id
    if delivers[id] == nil then
      delivers[id] = network.parent_network.flow_last_tick.total_transfer > 0
    end
    if delivers[id] then
      return true
    end
  end
  return false
end

--- Returns true if the entity has usable power and is not frozen. Brownouts count as powered; blackouts don't.
---@param entity LuaEntity
---@return boolean
function M.is_powered(entity)
  local status = entity.status
  return status ~= STATUS_NO_POWER
    and status ~= STATUS_FROZEN
    and (status ~= STATUS_LOW_POWER or receives_energy(entity))
end

return M
