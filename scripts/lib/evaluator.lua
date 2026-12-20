local M = {}

local COMPARATORS = {
  ["="] = function(a, b) return a == b end,
  ["!="] = function(a, b) return a ~= b end,
  [">"] = function(a, b) return a > b end,
  [">="] = function(a, b) return a >= b end,
  ["<"] = function(a, b) return a < b end,
  ["<="] = function(a, b) return a <= b end,
}

--- Evaluates a single CircuitCondition using a zero-allocation read_signal callback.
---@param cond table
---@param read_signal fun(signal: table, wire: string): integer
---@return boolean
function M.evaluate_condition(cond, read_signal)
  local left = read_signal(cond.left_signal, cond.left_wire)
  local right
  if cond.right_type == "signal" then
    right = read_signal(cond.right_signal, cond.right_wire)
  else
    right = cond.right_constant
  end
  local cmp = COMPARATORS[cond.comparator]
  if not cmp then
    return false
  end
  return cmp(left, right)
end

--- Computes the next step index when current_step completes.
---@param cfg table
---@param current_step integer
---@return integer
function M.compute_next_step(cfg, current_step)
  local steps = cfg.steps
  local count = #steps
  if count == 0 then
    return 0
  end
  local step = steps[current_step]
  if step and step.next_step and step.next_step >= 1 and step.next_step <= count then
    return step.next_step
  end
  if current_step < count then
    return current_step + 1
  end
  if cfg.end_behavior == "halt" then
    return 0
  end
  return 1
end

--- Executes one scan tick following the strict priority chain in docs/architecture.md.
--- Guarantees at most one transition per scan tick.
---@param state table  { config, current_step, elapsed_ticks }
---@param is_powered boolean
---@param read_signal fun(signal: table, wire: string): integer
---@return boolean step_changed
function M.evaluate_tick(state, is_powered, read_signal)
  -- 1. Power & empty-table guard
  if not is_powered then
    return false
  end

  local cfg = state.config
  local steps = cfg.steps
  local count = #steps
  if count == 0 then
    local changed = state.current_step ~= 0
    state.current_step = 0
    state.elapsed_ticks = 0
    return changed
  end

  -- 2. Priority 1: Global Reset (preempts active and halted states)
  local reset_cond = cfg.reset_condition
  if reset_cond and M.evaluate_condition(reset_cond, read_signal) then
    local changed = state.current_step ~= 1
    state.current_step = 1
    state.elapsed_ticks = 0
    return changed
  end

  -- 3. Priority 2: Halted check
  local cur = state.current_step
  if cur == 0 then
    return false
  end
  if cur < 1 or cur > count then
    state.current_step = 1
    state.elapsed_ticks = 0
    return true
  end

  -- 4. Priority 3: Active step trigger (max 1 transition per scan tick)
  local scan_interval = cfg.scan_interval or 1
  local step = steps[cur]
  local trigger = step and step.trigger

  if not trigger then
    state.elapsed_ticks = state.elapsed_ticks + scan_interval
    return false
  end

  if trigger.mode == "circuit" then
    if M.evaluate_condition(trigger.condition, read_signal) then
      local target = M.compute_next_step(cfg, cur)
      local changed = target ~= cur
      state.current_step = target
      state.elapsed_ticks = 0
      return changed
    end
    state.elapsed_ticks = state.elapsed_ticks + scan_interval
    return false
  elseif trigger.mode == "time" then
    state.elapsed_ticks = state.elapsed_ticks + scan_interval
    if state.elapsed_ticks >= trigger.duration_ticks then
      local target = M.compute_next_step(cfg, cur)
      local changed = target ~= cur
      state.current_step = target
      state.elapsed_ticks = 0
      return changed
    end
    return false
  end

  return false
end

--- Manual Reset commissioning action: jumps to step 1 (or 0 if empty), elapsed_ticks = 0.
---@param state table
---@return boolean step_changed
function M.manual_reset(state)
  local target = (#state.config.steps > 0) and 1 or 0
  local changed = state.current_step ~= target
  state.current_step = target
  state.elapsed_ticks = 0
  return changed
end

--- Manual Advance commissioning action: advances one step (or wakes halted to step 1).
---@param state table
---@return boolean step_changed
function M.manual_advance(state)
  local count = #state.config.steps
  if count == 0 then
    local changed = state.current_step ~= 0
    state.current_step = 0
    state.elapsed_ticks = 0
    return changed
  end
  local target
  if state.current_step == 0 then
    target = 1
  else
    target = M.compute_next_step(state.config, state.current_step)
  end
  local changed = state.current_step ~= target
  state.current_step = target
  state.elapsed_ticks = 0
  return changed
end

return M
