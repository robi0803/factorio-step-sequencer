-- Freezing and thawing on Aquilo, and building on a space platform.
local T = require("lib")

local TIMED = T.program({ T.timed(60), T.timed(60), T.timed(60), T.timed(60) })
local PROGRAM = T.program({ T.timed(30, "first"), T.hold("second") })

T.at(0, function(state)
  local surface = game.planets.aquilo.create_surface()
  state.surface = surface
  surface.request_to_generate_chunks({ 0, 0 }, 3)
  surface.force_generate_chunk_requests()
  T.clear(surface, "ice-platform")
  T.clear(surface, "concrete")
  T.power_row(surface)
  state.frozen = T.place(surface, 0.5, 0, TIMED)

  game.forces.player.research_all_technologies()
  local platform = game.forces.player.create_space_platform({
    planet = "nauvis",
    starter_pack = "space-platform-starter-pack",
  })
  platform.apply_starter_pack()
  state.platform = platform
end)

T.at(5, function(state)
  local platform = state.platform
  platform.paused = false
  platform.hub.insert({ name = "step-sequencer", count = 1 })
  for _, tile in pairs(platform.surface.find_tiles_filtered({ name = "space-platform-foundation" })) do
    local position = { tile.position.x + 0.5, tile.position.y + 1 }
    if platform.surface.can_place_entity({ name = "step-sequencer", position = position, force = "player" }) then
      state.platform_position = position
      T.ghost(platform.surface, position[1], position[2], PROGRAM)
      break
    end
  end
end)

T.at(300, function(state)
  T.check("unheated sequencer freezes", state.frozen.frozen)
  T.equal("frozen display", T.displayed(state.frozen), "dark")
  for y = -3, 3 do
    T.build(state.surface, "heat-pipe", 1.5, y + 0.5)
  end
end)

local function keep_hot(state)
  for _, pipe in pairs(state.surface.find_entities_filtered({ name = "heat-pipe" })) do
    pipe.temperature = 900
  end
  if not state.thawed_at and not state.frozen.frozen then
    state.thawed_at = game.tick
  end
  if state.thawed_at and game.tick - state.thawed_at == 30 then
    T.equal("step after thawing: time frozen does not count", T.displayed(state.frozen), 1)
  elseif state.thawed_at and game.tick - state.thawed_at == 90 then
    T.equal("keeps running after thawing", T.displayed(state.frozen), 2)
    state.thaw_checked = true
  end
end
for tick = 301, 600 do
  T.at(tick, keep_hot)
end
T.at(601, function(state)
  T.check("sequencer thawed", state.thaw_checked)
end)

T.at(1500, function(state)
  local surface = state.platform.surface
  T.check("space platform built the ghost", T.sequencer_at(surface, state.platform_position) ~= nil)
  T.check_program("platform-built sequencer keeps program", surface, state.platform_position, PROGRAM)
end)

T.finish(1501)
