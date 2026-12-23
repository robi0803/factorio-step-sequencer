-- Marking and unmarking a large area must not stall the game. run.py checks the script time of each tick.
local T = require("lib")

T.at(0, function(state)
  local surface = T.make_surface()
  state.surface = surface
  local program = T.program({ T.hold("bulk") })
  for i = 0, 99 do
    T.place(surface, -80.5 + 2 * (i % 50), -60 + 4 * math.floor(i / 50), program)
  end
  for i = 0, 7999 do
    T.build(surface, "stone-wall", -80.5 + i % 160, 0.5 + math.floor(i / 160))
  end
end)

T.at(60, function(state)
  state.surface.deconstruct_area({
    area = { { -90, -70 }, { 90, 60 } },
    force = "player",
    player = T.player(),
    skip_fog_of_war = true,
  })
end)

T.at(70, function()
  local stack = T.player().undo_redo_stack
  local actions = stack.get_undo_item(1)
  local saved = 0
  for _, action in pairs(actions) do
    if action.tags and action.tags.step_sequencer then
      saved = saved + 1
    end
  end
  T.equal("actions in the undo entry", #actions, 8100)
  T.equal("sequencer programs saved in it", saved, 100)
  T.check("undo", stack.undo())
end)

T.finish(80)
