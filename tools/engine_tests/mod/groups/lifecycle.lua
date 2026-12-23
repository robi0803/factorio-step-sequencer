-- Everything that creates, replaces or moves a sequencer has to keep its program, and its step where that applies.
local T = require("lib")

local PROGRAM = T.program({ T.timed(30, "first"), T.hold("second") }, { output_signal = T.signal("signal-X") })
local UNCOMMON = { name = "step-sequencer", quality = "uncommon" }

T.at(0, function(state)
  local surface = T.make_surface()
  state.surface = surface
  T.power_row(surface)
  for i, name in ipairs({ "cloned", "killed", "upgraded", "moved", "robot_upgraded" }) do
    state[name] = T.place(surface, 4 * i + 0.5, 0, PROGRAM)
  end
  state.invalid = T.place(surface, 32.5, 0, {
    schema_version = 1,
    output_signal = T.signal("signal-each"),
    scan_interval = 7,
    end_behavior = "bogus",
    steps = { T.circuit(T.above(T.signal("signal-anything"), 1), string.rep("L", 50)) },
  })

  -- Brownout: connected to a generator that covers only part of the demand.
  local generator = T.build(surface, "electric-energy-interface", -60, 50)
  generator.electric_buffer_size = 20
  generator.power_production = 10
  generator.energy = 0
  T.build(surface, "medium-electric-pole", -57.5, 50.5)
  state.brownout = T.place(surface, -55.5, 50, PROGRAM)
  T.place(surface, -53.5, 50, PROGRAM)

  local roboport = T.build(surface, "roboport", 0, 20)
  T.build(surface, "substation", 4, 14)
  T.build(surface, "substation", 4, 4)
  roboport.insert({ name = "construction-robot", count = 20 })
  local chest = T.build(surface, "passive-provider-chest", 4.5, 20.5)
  chest.insert({ name = "step-sequencer", count = 1 })
  chest.insert({ name = "step-sequencer", count = 1, quality = "uncommon" })
  T.ghost(surface, 10.5, 20, PROGRAM)
end)

T.at(60, function(state)
  T.equal("setup: running at step 2", T.displayed(state.cloned), 2)
  T.equal("brownout keeps running", T.displayed(state.brownout), 2)
  state.clone = state.cloned.clone({ position = { 4.5, 8 }, surface = state.surface, force = "player" })

  state.killed_position = state.killed.position
  T.check_program("death ghost keeps program", state.surface, state.killed_position, PROGRAM)
  local _, rebuilt = T.ghost_at(state.surface, state.killed_position).revive({ raise_revive = true })
  state.rebuilt = rebuilt

  state.upgraded.order_upgrade({ target = UNCOMMON, force = "player" })
  state.upgraded = state.upgraded.apply_upgrade()
  T.check("teleport", state.moved.teleport({ 24, 0 }, nil, true))
  state.robot_upgraded.order_upgrade({ target = UNCOMMON, force = "player" })
end)

T.at(63, function(state)
  T.equal("clone keeps step", T.displayed(state.clone), 2)
  T.equal("rebuilt sequencer starts at step 1", T.displayed(state.rebuilt), 1)
  T.equal("instant quality upgrade keeps step", T.displayed(state.upgraded), 2)
  state.moved.order_upgrade({ target = UNCOMMON, force = "player" })
  state.moved = state.moved.apply_upgrade()
end)

T.at(66, function(state)
  T.equal("upgrade after a move keeps step", T.displayed(state.moved), 2)
  T.check_program("upgrade after a move keeps program", state.surface, state.moved.position, PROGRAM)
  T.check_program("clone keeps program", state.surface, state.clone.position, PROGRAM)
  T.check_program("special signals and bad values are cleaned up", state.surface, state.invalid.position, {
    schema_version = 1,
    end_behavior = "loop",
    scan_interval = 1,
    steps = { { label = string.rep("L", 32) } },
  })
end)

T.at(900, function(state)
  T.check("robots built the ghost", T.sequencer_at(state.surface, { 10.5, 20 }) ~= nil)
  T.check_program("robot-built sequencer keeps program", state.surface, { 10.5, 20 }, PROGRAM)
  local upgraded = T.sequencer_at(state.surface, { 20.5, 0 })
  T.equal("robots applied the quality upgrade", upgraded and upgraded.quality.name, "uncommon")
  T.equal("robot upgrade keeps step", upgraded and T.displayed(upgraded), 2)
  T.check_program("robot upgrade keeps program", state.surface, { 20.5, 0 }, PROGRAM)
end)

T.finish(901)
