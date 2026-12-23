-- Shared helpers for the engine tests: a tick schedule, checks, and builders for a small powered test site.
local T = {}

local WIRE = defines.wire_connector_id
local NAME = "step-sequencer"
local schedule = {}

--------------------------------------------------------------------------------
-- Schedule and checks
--------------------------------------------------------------------------------

--- Runs fn(state) the given number of ticks after the test starts. State survives saving and loading.
function T.at(tick, fn)
  schedule[tick] = schedule[tick] or {}
  table.insert(schedule[tick], fn)
end

function T.check(name, ok, detail)
  local suffix = (detail ~= nil) and ("  [" .. tostring(detail) .. "]") or ""
  log("[engine-test] " .. (ok and "PASS " or "FAIL ") .. name .. suffix)
end

function T.equal(name, actual, expected)
  T.check(name, actual == expected, "got " .. tostring(actual) .. ", expected " .. tostring(expected))
end

--- Marks the group as finished; run.py fails any group that never gets here.
function T.finish(tick)
  T.at(tick, function()
    log("[engine-test] DONE")
  end)
end

--- Optional function(state) that runs once, while the map is created or the test mod is added to a save.
T.on_create = nil

local function begin()
  if not storage.first_tick then
    storage.first_tick = game.tick + 1
    storage.state = {}
    if T.on_create then
      T.on_create(storage.state)
    end
  end
end

function T.start()
  script.on_init(begin)
  script.on_configuration_changed(begin)
  script.on_event(defines.events.on_tick, function(event)
    local fns = schedule[event.tick - storage.first_tick]
    for i = 1, fns and #fns or 0 do
      local ok, err = pcall(fns[i], storage.state)
      if not ok then
        log("[engine-test] ERROR at tick " .. (event.tick - storage.first_tick) .. ": " .. tostring(err))
      end
    end
  end)
end

--------------------------------------------------------------------------------
-- Programs
--------------------------------------------------------------------------------

function T.signal(name)
  return { type = "virtual", name = name }
end

function T.hold(label)
  return { label = label }
end

function T.timed(ticks, label)
  return { label = label, trigger = { mode = "time", duration_ticks = ticks } }
end

--- Condition "signal > constant" on the red wire.
function T.above(signal, constant)
  return {
    left_signal = signal,
    left_wire = "red",
    comparator = ">",
    right_type = "constant",
    right_constant = constant,
  }
end

function T.circuit(condition, label)
  return { label = label, trigger = { mode = "circuit", condition = condition } }
end

function T.program(steps, options)
  options = options or {}
  return {
    schema_version = 1,
    output_signal = options.output_signal or T.signal("signal-S"),
    end_behavior = options.end_behavior or "loop",
    scan_interval = options.scan_interval or 1,
    reset_condition = options.reset_condition,
    steps = steps,
  }
end

--- Order-independent text form, for comparing programs.
function T.text(value)
  if type(value) ~= "table" then
    return tostring(value)
  end
  local keys = {}
  for key in pairs(value) do
    keys[#keys + 1] = key
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  local parts = {}
  for i, key in ipairs(keys) do
    parts[i] = tostring(key) .. "=" .. T.text(value[key])
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

--------------------------------------------------------------------------------
-- Test site
--------------------------------------------------------------------------------

function T.clear(surface, tile)
  for _, entity in pairs(surface.find_entities_filtered({})) do
    if entity.type ~= "character" then
      entity.destroy()
    end
  end
  local tiles = {}
  for x = -90, 89 do
    for y = -90, 89 do
      tiles[#tiles + 1] = { name = tile or "refined-concrete", position = { x, y } }
    end
  end
  surface.set_tiles(tiles)
end

function T.make_surface()
  local surface = game.create_surface("engine-test", { width = 200, height = 200 })
  surface.request_to_generate_chunks({ 0, 0 }, 3)
  surface.force_generate_chunk_requests()
  T.clear(surface)
  game.forces.player.research_all_technologies()
  return surface
end

--- First player in the save. Maps made with --create have none.
function T.player()
  local player = game.get_player(1)
  assert(player, "this save has no player")
  return player
end

function T.build(surface, name, x, y)
  local entity = surface.create_entity({ name = name, position = { x, y }, force = "player" })
  assert(entity, "could not build " .. name)
  return entity
end

--- Powers the row y = -10..10 for x = -20..60.
function T.power_row(surface)
  T.build(surface, "electric-energy-interface", -24, -8)
  for x = -20, 60, 16 do
    T.build(surface, "substation", x, -8)
  end
end

function T.ghost(surface, x, y, program)
  return surface.create_entity({
    name = "entity-ghost",
    inner_name = NAME,
    position = { x, y },
    force = "player",
    tags = { step_sequencer = program },
  })
end

--- Places a programmed sequencer. Configured ones have to start as ghosts, because only ghosts carry tags.
function T.place(surface, x, y, program)
  local _, entity = T.ghost(surface, x, y, program).revive({ raise_revive = true })
  assert(entity, "could not place a sequencer")
  return entity
end

--- Wires a lamp to both outputs so the emitted signal can be read.
function T.probe(entity)
  local lamp = T.build(entity.surface, "small-lamp", entity.position.x, entity.position.y + 3.5)
  for lamp_id, output_id in pairs({
    [WIRE.circuit_red] = WIRE.combinator_output_red,
    [WIRE.circuit_green] = WIRE.combinator_output_green,
  }) do
    lamp.get_wire_connector(lamp_id, true).connect_to(entity.get_wire_connector(output_id, true), false)
  end
  return lamp
end

--- Emitted value of a signal, or a description if the red and green outputs disagree.
function T.emitted(lamp, signal_name)
  local signal = T.signal(signal_name or "signal-S")
  local red = lamp.get_signal(signal, WIRE.circuit_red)
  local green = lamp.get_signal(signal, WIRE.circuit_green)
  return (red == green) and red or ("red " .. red .. ", green " .. green)
end

--- Step shown on the sequencer's own display, or "dark", and where the display is drawn relative to the entity.
--- Works without power, when nothing is emitted.
function T.displayed(entity)
  for _, object in pairs(rendering.get_all_objects(NAME)) do
    if object.type == "sprite" and object.target and object.target.entity == entity then
      local step = object.sprite:match("screen%-(%d+)$")
      if step then
        return tonumber(step), T.text(object.target.offset)
      end
    end
  end
  return "dark"
end

function T.ghost_at(surface, position)
  return surface.find_entities_filtered({ ghost_name = NAME, position = position, radius = 0.3 })[1]
end

function T.sequencer_at(surface, position)
  return surface.find_entities_filtered({ name = NAME, position = position, radius = 0.3 })[1]
end

--- Compares the program at a position. Live sequencers are destroyed: their death ghost exposes the program.
function T.check_program(name, surface, position, expected)
  local live = T.sequencer_at(surface, position)
  if live then
    live.die()
  end
  local ghost = T.ghost_at(surface, position)
  local actual = ghost and ghost.tags and ghost.tags.step_sequencer
  local ok = actual ~= nil and T.text(actual) == T.text(expected)
  T.check(name, ok, (not ok) and ((live and "live " or "ghost ") .. T.text(actual)) or nil)
end

return T
