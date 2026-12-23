local M = {}

M.SCHEMA_VERSION = 1
M.MAX_STEPS = 32
M.MAX_LABEL_LENGTH = 32
M.INTERVAL_LIST = { 1, 5, 15, 30, 60 }
M.ALLOWED_INTERVALS = {}
for i = 1, #M.INTERVAL_LIST do
  M.ALLOWED_INTERVALS[M.INTERVAL_LIST[i]] = true
end

local VALID_WIRES = { both = true, red = true, green = true }
local VALID_COMPARATORS = {
  ["="] = true,
  ["!="] = true,
  [">"] = true,
  [">="] = true,
  ["<"] = true,
  ["<="] = true,
}
local VALID_END_BEHAVIORS = { loop = true, halt = true }
local VALID_SIGNAL_TYPES = {
  item = true,
  fluid = true,
  virtual = true,
  entity = true,
  recipe = true,
  ["space-location"] = true,
  ["asteroid-chunk"] = true,
  quality = true,
}
local SPECIAL_VIRTUAL_SIGNALS = {
  ["signal-each"] = true,
  ["signal-anything"] = true,
  ["signal-everything"] = true,
  ["signal-unknown"] = true,
  ["signal-any-quality"] = true,
}

local INT32_MIN = -2147483648
local INT32_MAX = 2147483647

--- Truncates a UTF-8 label to at most max_chars Unicode characters without splitting codepoints.
---@param text any
---@param max_chars integer|nil
---@return string
function M.truncate_label(text, max_chars)
  max_chars = max_chars or M.MAX_LABEL_LENGTH
  if type(text) ~= "string" then
    return ""
  end
  if #text <= max_chars then
    return text
  end
  local chars = 0
  local limit = math.min(#text, max_chars * 4)
  for i = 1, limit do
    local byte = string.byte(text, i)
    if byte < 128 or byte >= 192 then
      chars = chars + 1
      if chars > max_chars then
        return string.sub(text, 1, i - 1)
      end
    end
  end
  if #text <= limit then
    return text
  end
  local last = limit
  while last > 0 do
    local next_byte = string.byte(text, last + 1)
    if next_byte < 128 or next_byte >= 192 then
      break
    end
    last = last - 1
  end
  return string.sub(text, 1, last)
end

--- Returns a fresh default SequencerConfig (schema_version = 1).
---@return table
function M.default_config()
  return {
    schema_version = M.SCHEMA_VERSION,
    output_signal = { type = "virtual", name = "signal-S" },
    end_behavior = "loop",
    scan_interval = 1,
    steps = {},
  }
end

local function clamp_int32(n)
  if type(n) ~= "number" or n ~= n then
    return 0
  end
  if n >= INT32_MAX then
    return INT32_MAX
  end
  if n <= INT32_MIN then
    return INT32_MIN
  end
  if n >= 0 then
    return math.floor(n)
  end
  return math.ceil(n)
end

--- Sanitizes a Factorio 2.0 SignalID, optionally validating via is_valid_signal(sig).
---@param sig any
---@param is_valid_signal (fun(sig: table): boolean)|nil
---@return table|nil
function M.sanitize_signal(sig, is_valid_signal)
  if type(sig) ~= "table" then
    return nil
  end
  if type(sig.name) ~= "string" or sig.name == "" then
    return nil
  end
  local sig_type = sig.type or "item"
  if type(sig_type) ~= "string" or not VALID_SIGNAL_TYPES[sig_type] then
    return nil
  end
  if sig_type == "virtual" and SPECIAL_VIRTUAL_SIGNALS[sig.name] then
    return nil
  end
  local out = {
    type = sig_type,
    name = sig.name,
  }
  if type(sig.quality) == "string" and sig.quality ~= "" then
    out.quality = sig.quality
  end
  if is_valid_signal and not is_valid_signal(out) then
    return nil
  end
  return out
end

--- Sanitizes a CircuitCondition table; returns nil if invalid or stripped by signal check.
---@param cond any
---@param is_valid_signal (fun(sig: table): boolean)|nil
---@return table|nil
function M.sanitize_condition(cond, is_valid_signal)
  if type(cond) ~= "table" then
    return nil
  end
  local left_signal = M.sanitize_signal(cond.left_signal, is_valid_signal)
  if not left_signal then
    return nil
  end
  local left_wire = VALID_WIRES[cond.left_wire] and cond.left_wire or "both"
  local comparator = VALID_COMPARATORS[cond.comparator] and cond.comparator or "="
  local right_type = (cond.right_type == "signal") and "signal" or "constant"

  local out = {
    left_signal = left_signal,
    left_wire = left_wire,
    comparator = comparator,
    right_type = right_type,
  }

  if right_type == "signal" then
    local right_signal = M.sanitize_signal(cond.right_signal, is_valid_signal)
    if not right_signal then
      return nil
    end
    out.right_signal = right_signal
    out.right_wire = VALID_WIRES[cond.right_wire] and cond.right_wire or "both"
  else
    out.right_constant = clamp_int32(tonumber(cond.right_constant) or 0)
  end

  return out
end

--- Sanitizes a StepTrigger table; returns nil (Hold) if absent or invalid.
---@param trigger any
---@param is_valid_signal (fun(sig: table): boolean)|nil
---@return table|nil
function M.sanitize_trigger(trigger, is_valid_signal)
  if type(trigger) ~= "table" then
    return nil
  end
  if trigger.mode == "circuit" then
    local cond = M.sanitize_condition(trigger.condition, is_valid_signal)
    if not cond then
      return nil
    end
    return {
      mode = "circuit",
      condition = cond,
    }
  elseif trigger.mode == "time" then
    local ticks = tonumber(trigger.duration_ticks)
    if not ticks or ticks ~= ticks or ticks < 1 then
      ticks = 1
    end
    return {
      mode = "time",
      duration_ticks = clamp_int32(ticks),
    }
  end
  return nil
end

--- Migrates and defensively sanitizes a SequencerConfig from blueprints, copy-paste, or saves.
---@param cfg any
---@param is_valid_signal (fun(sig: table): boolean)|nil
---@return table
function M.migrate_and_sanitize_config(cfg, is_valid_signal)
  if type(cfg) ~= "table" then
    return M.default_config()
  end

  local out = {
    schema_version = M.SCHEMA_VERSION,
    end_behavior = VALID_END_BEHAVIORS[cfg.end_behavior] and cfg.end_behavior or "loop",
    scan_interval = M.ALLOWED_INTERVALS[cfg.scan_interval] and cfg.scan_interval or 1,
    steps = {},
  }

  if cfg.output_signal ~= nil then
    out.output_signal = M.sanitize_signal(cfg.output_signal, is_valid_signal)
  elseif cfg.schema_version == nil then
    out.output_signal = M.sanitize_signal({ type = "virtual", name = "signal-S" }, is_valid_signal)
  end

  local reset_cond = M.sanitize_condition(cfg.reset_condition, is_valid_signal)
  if reset_cond then
    out.reset_condition = reset_cond
  end

  if type(cfg.steps) == "table" then
    local raw_count = M.MAX_STEPS
    while raw_count > 0 and cfg.steps[raw_count] == nil do
      raw_count = raw_count - 1
    end
    for i = 1, raw_count do
      local raw_step = cfg.steps[i]
      local step = {}
      if type(raw_step) == "table" then
        if type(raw_step.label) == "string" and raw_step.label ~= "" then
          step.label = M.truncate_label(raw_step.label, M.MAX_LABEL_LENGTH)
        end
        local trig = M.sanitize_trigger(raw_step.trigger, is_valid_signal)
        if trig then
          step.trigger = trig
        end
      end
      out.steps[i] = step
    end
  end

  return out
end

--- Returns a clean, value-isolated config payload suitable for tags.step_sequencer.
---@param cfg table
---@param is_valid_signal (fun(sig: table): boolean)|nil
---@return table
function M.serialize_for_blueprint(cfg, is_valid_signal)
  return M.migrate_and_sanitize_config(cfg, is_valid_signal)
end

local function remap_index_after_move(idx, from_idx, to_idx)
  if idx == from_idx then
    return to_idx
  elseif from_idx < to_idx then
    if idx > from_idx and idx <= to_idx then
      return idx - 1
    end
  else
    if idx >= to_idx and idx < from_idx then
      return idx + 1
    end
  end
  return idx
end

--- Moves a step from from_idx to to_idx, updating current_step to follow the moved row.
---@param cfg table
---@param current_step integer
---@param from_idx integer
---@param to_idx integer
---@return integer new_current_step
function M.move_step(cfg, current_step, from_idx, to_idx)
  local steps = cfg.steps
  local count = #steps
  if from_idx < 1 or from_idx > count or to_idx < 1 or to_idx > count or from_idx == to_idx then
    return current_step
  end

  local moved = table.remove(steps, from_idx)
  table.insert(steps, to_idx, moved)

  if current_step and current_step >= 1 and current_step <= count then
    return remap_index_after_move(current_step, from_idx, to_idx)
  end
  return current_step
end

--- Deletes steps[del_idx] and clamps/shifts current_step per spec.
---@param cfg table
---@param current_step integer
---@param elapsed_ticks integer
---@param del_idx integer
---@return integer new_current_step
---@return integer new_elapsed_ticks
function M.delete_step(cfg, current_step, elapsed_ticks, del_idx)
  local steps = cfg.steps
  local count = #steps
  if del_idx < 1 or del_idx > count then
    return current_step, elapsed_ticks
  end

  table.remove(steps, del_idx)
  local new_count = #steps

  if current_step == del_idx then
    return (new_count > 0) and 1 or 0, 0
  elseif current_step > del_idx then
    return current_step - 1, elapsed_ticks
  end
  return current_step, elapsed_ticks
end

return M
