-- Step progression, scan intervals, halting, global reset and losing power.
local T = require("lib")

local THREE_TIMED = { T.timed(60), T.timed(60), T.timed(60) }

local function set_signal(state, slot, name, value)
  local section = state.constants.get_or_create_control_behavior().get_section(1)
  if value then
    section.set_slot(slot, { value = { type = "virtual", name = name, quality = "normal" }, min = value })
  else
    section.clear_slot(slot)
  end
end

T.at(0, function(state)
  local surface = T.make_surface()
  state.surface = surface
  T.power_row(surface)
  state.constants = T.build(surface, "constant-combinator", 4.5, 8.5)
  set_signal(state, 1, "signal-A", 50)

  local programs = {
    loop = T.program(THREE_TIMED),
    slow_scan = T.program(THREE_TIMED, { scan_interval = 15 }),
    halt = T.program({ T.timed(30), T.timed(30) }, {
      end_behavior = "halt",
      reset_condition = T.above(T.signal("signal-B"), 0),
    }),
    met = T.program({ T.circuit(T.above(T.signal("signal-A"), 10)), T.hold() }),
    unmet = T.program({ T.circuit(T.above(T.signal("signal-A"), 1000)), T.hold() }),
    empty = T.program({}),
  }
  state.lamps, state.entities = {}, {}
  local source = state.constants.get_wire_connector(defines.wire_connector_id.circuit_red, true)
  for i, name in ipairs({ "loop", "slow_scan", "halt", "met", "unmet", "empty" }) do
    local entity = T.place(surface, -4.5 + 3 * i, 0, programs[name])
    entity.get_wire_connector(defines.wire_connector_id.combinator_input_red, true).connect_to(source, false)
    state.entities[name] = entity
    state.lamps[name] = T.probe(entity)
  end

  -- On a grid of its own, so that its generator can stop while everything stays connected.
  state.generator = T.build(surface, "electric-energy-interface", -60, 50)
  T.build(surface, "medium-electric-pole", -57.5, 50.5)
  state.blackout = T.place(surface, -55.5, 50, T.program(THREE_TIMED))
  T.place(surface, -53.5, 50, T.program(THREE_TIMED, { scan_interval = 15 }))
end)

local function expect(tick, name, step)
  T.at(tick, function(state)
    T.equal(name .. " at tick " .. tick, T.emitted(state.lamps[name]), step)
  end)
end

-- Steps advance in order and wrap; a 15-tick scan may resolve up to one scan early or late.
for i, step in ipairs({ 1, 2, 3, 1, 2 }) do
  expect(60 * i - 30, "loop", step)
end
expect(20, "slow_scan", 1)
expect(80, "slow_scan", 2)
expect(140, "slow_scan", 3)

expect(20, "met", 2)
expect(290, "unmet", 1)
expect(290, "empty", 0)

-- Halts with no output, restarts on reset, and stays at step 1 while the reset signal is held.
expect(45, "halt", 2)
expect(100, "halt", 0)
T.at(300, function(state)
  set_signal(state, 2, "signal-B", 1)
end)
expect(305, "halt", 1)
expect(365, "halt", 1)
T.at(370, function(state)
  set_signal(state, 2, "signal-B", nil)
end)
expect(415, "halt", 2)

-- A blackout on a connected grid pauses the sequence halfway through step 2. It resumes with the time that was left.
T.at(90, function(state)
  state.production = state.generator.power_production
  state.generator.power_production = 0
  state.generator.energy = 0
end)
T.at(100, function(state)
  T.equal("display in a blackout", T.displayed(state.blackout), "dark")
end)
T.at(250, function(state)
  T.equal("display after a long blackout", T.displayed(state.blackout), "dark")
  state.generator.power_production = state.production
end)
T.at(270, function(state)
  T.equal("step after a blackout", T.displayed(state.blackout), 2)
end)
T.at(295, function(state)
  T.equal("a blackout doesn't use up step time", T.displayed(state.blackout), 3)
end)

-- Losing the electric network pauses the sequence and darkens the display; reconnecting resumes it.
T.at(420, function(state)
  state.step_before = T.displayed(state.entities.loop)
  for _, pole in pairs(state.surface.find_entities_filtered({ name = "substation" })) do
    pole.destroy()
  end
end)
T.at(700, function(state)
  T.equal("display without power", T.displayed(state.entities.loop), "dark")
  for x = -20, 60, 16 do
    T.build(state.surface, "substation", x, -8)
  end
end)
T.at(703, function(state)
  T.equal("step after power returns", T.displayed(state.entities.loop), state.step_before)
end)

T.finish(705)
