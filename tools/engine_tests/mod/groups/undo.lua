-- Undo and redo. Needs a save with a player, because only players have an undo stack.
local T = require("lib")

-- OLD and NEW emit the same signal at the same step, so their shells are identical. The engine records an undo
-- entry for such a paste only because the mod makes the shells differ first.
local OLD = T.program({ T.hold("old 1"), T.hold("old 2") })
local NEW = T.program({ T.hold("new 1"), T.hold("new 2"), T.hold("new 3") }, { scan_interval = 15 })
local OTHER_OUTPUT = T.program({ T.hold("other") }, { output_signal = T.signal("signal-X") })
local RUNNING = T.program({ T.timed(5, "start"), T.hold("running") })

local player = T.player

local function undo()
  T.check("undo has something to undo", player().undo_redo_stack.undo())
end

local function redo()
  T.check("redo has something to redo", player().undo_redo_stack.redo())
end

local clock = 5

--- Schedules functions three ticks apart: the mod saves programs on the undo stack one tick after a change.
local function sequence(...)
  for _, fn in ipairs({ ... }) do
    clock = clock + 3
    T.at(clock, fn)
  end
end

local next_x = 0

local function new_position()
  next_x = next_x + 2
  return { next_x + 0.5, 0 }
end

local function paste(state, position, source)
  local target = T.sequencer_at(state.surface, position) or T.ghost_at(state.surface, position)
  target.copy_settings(state.sources[source], player())
end

local function stamp(state, position, source)
  local entity = state.sources[source]
  local x, y = entity.position.x, entity.position.y
  local cursor = player().cursor_stack
  player().clear_cursor()
  cursor.set_stack("blueprint")
  cursor.create_blueprint({
    surface = state.surface,
    force = "player",
    area = { { x - 0.5, y - 1.2 }, { x + 0.5, y + 1.2 } },
  })
  -- Script-made blueprints raise no on_player_setup_blueprint, so add the tag the mod would have added.
  cursor.set_blueprint_entity_tag(1, "step_sequencer", source)
  player().build_from_cursor({ position = position, build_mode = defines.build_mode.normal })
  player().clear_cursor()
end

T.at(0, function(state)
  local surface = T.make_surface()
  state.surface = surface
  T.power_row(surface)
  player().teleport({ 0, -4 }, surface)
  local stack = player().undo_redo_stack
  while stack.get_undo_item_count() > 0 do
    stack.remove_undo_item(1)
  end
  state.sources = {}
  for i, program in ipairs({ NEW, OTHER_OUTPUT }) do
    state.sources[program] = T.place(surface, -4.5 - 4 * i, 0, program)
  end
end)

--------------------------------------------------------------------------------
-- Replacing a program: by paste and by blueprint, with identical and different outputs
--------------------------------------------------------------------------------

for change_name, change in pairs({ paste = paste, blueprint = stamp }) do
  for source_name, source in pairs({ ["same output"] = NEW, ["other output"] = OTHER_OUTPUT }) do
    for _, reversals in ipairs({ {}, { undo }, { undo, redo }, { undo, redo, undo } }) do
      local position = new_position()
      local name = change_name .. ", " .. source_name .. ", " .. #reversals .. " reversals"
      sequence(function(state)
        T.place(state.surface, position[1], position[2], OLD)
      end, function(state)
        local before = player().undo_redo_stack.get_undo_item_count()
        change(state, position, source)
        T.equal(name .. ": new undo entries", player().undo_redo_stack.get_undo_item_count() - before, 1)
      end)
      sequence(table.unpack(reversals))
      sequence(function(state)
        T.check_program(name, state.surface, position, (#reversals % 2 == 1) and OLD or source)
      end)
    end
  end
end

for _, reversals in ipairs({ { undo }, { undo, redo } }) do
  local position = new_position()
  sequence(function(state)
    T.ghost(state.surface, position[1], position[2], OLD)
    paste(state, position, NEW)
  end)
  sequence(table.unpack(reversals))
  sequence(function(state)
    local expected = (#reversals % 2 == 1) and OLD or NEW
    T.check_program("paste onto a ghost, " .. #reversals .. " reversals", state.surface, position, expected)
  end)
end

--------------------------------------------------------------------------------
-- Everything within one tick, as in the map editor, which is paused by default
--------------------------------------------------------------------------------

for change_name, change in pairs({ paste = paste, blueprint = stamp }) do
  for _, reversals in ipairs({ { undo }, { undo, redo }, { undo, redo, undo } }) do
    local position = new_position()
    sequence(function(state)
      T.place(state.surface, position[1], position[2], OLD)
    end, function(state)
      change(state, position, NEW)
      for _, reverse in ipairs(reversals) do
        reverse()
      end
    end, function(state)
      local expected = (#reversals % 2 == 1) and OLD or NEW
      T.check_program("paused " .. change_name .. ", " .. #reversals .. " reversals", state.surface, position, expected)
    end)
  end
end

do
  local position, stamped_position = new_position(), new_position()
  sequence(function(state)
    T.place(state.surface, position[1], position[2], OLD)
    T.place(state.surface, stamped_position[1], stamped_position[2], OLD)
  end, function(state)
    local before = player().undo_redo_stack.get_undo_item_count()
    stamp(state, stamped_position, NEW)
    paste(state, position, NEW)
    paste(state, position, OTHER_OUTPUT)
    T.equal("paused: every change is recorded", player().undo_redo_stack.get_undo_item_count() - before, 3)
  end, undo, undo, undo, function(state)
    T.check_program("two pastes in one tick, both undone later", state.surface, position, OLD)
    T.check_program("blueprint before them, undone last", state.surface, stamped_position, OLD)
  end)
end

--------------------------------------------------------------------------------
-- Removing and rebuilding
--------------------------------------------------------------------------------

do
  local position = new_position()
  local function live(state)
    return T.sequencer_at(state.surface, position)
  end
  sequence(function(state)
    T.place(state.surface, position[1], position[2], RUNNING)
  end, function() end, function() end, function(state)
    T.equal("setup: running at step 2", T.displayed(live(state)), 2)
    live(state).order_deconstruction("player", player())
  end, undo, function(state)
    T.equal("undoing a deconstruction mark keeps the running step", T.displayed(live(state)), 2)
    T.check("and cancels the mark", not live(state).to_be_deconstructed())
  end, redo, function(state)
    T.check("redo marks it again", live(state).to_be_deconstructed())
    live(state).destroy({ raise_destroy = true })
  end, undo, function(state)
    T.check_program("undo after the marked sequencer is gone", state.surface, position, RUNNING)
  end)
end

do
  local position = new_position()
  sequence(function(state)
    local entity = T.place(state.surface, position[1], position[2], OLD)
    player().mine_entity(entity, true)
  end, undo, redo, undo, function(state)
    T.check_program("mine, undo, redo, undo", state.surface, position, OLD)
  end)
end

do
  local position = new_position()
  sequence(function(state)
    T.place(state.surface, position[1], position[2], OLD).order_deconstruction("player", player())
  end, function(state)
    local before = player().undo_redo_stack.get_undo_item_count()
    player().mine_entity(T.sequencer_at(state.surface, position), true)
    T.equal("mining a marked sequencer adds no undo entry", player().undo_redo_stack.get_undo_item_count() - before, 0)
  end, undo, function(state)
    T.check_program("mark, mine by hand, undo", state.surface, position, OLD)
  end)
end

do
  local position = new_position()
  sequence(function(state)
    stamp(state, position, NEW)
    T.ghost_at(state.surface, position).revive({ raise_revive = true })
  end, undo, function(state)
    T.sequencer_at(state.surface, position).destroy({ raise_destroy = true })
  end, redo, function(state)
    T.check_program("redo of an undone blueprint build", state.surface, position, NEW)
  end)
end

--------------------------------------------------------------------------------
-- Rotating and flipping: placed 1x2 entities turn by 180 degrees, and the display has to follow
--------------------------------------------------------------------------------

do
  local NORTH, SOUTH = defines.direction.north, defines.direction.south
  local position = new_position()
  local function check_facing(name, state, direction)
    local step, offset = T.displayed(state.turned)
    T.equal(name .. ": direction", state.turned.direction, direction)
    T.equal(name .. ": step", step, 2)
    state.offsets[direction] = state.offsets[direction] or offset
    T.equal(name .. ": display position", offset, state.offsets[direction])
  end
  sequence(function(state)
    state.turned = T.place(state.surface, position[1], position[2], RUNNING)
    state.offsets = {}
  end, function() end, function() end, function(state)
    check_facing("placed", state, NORTH)
    state.turned.rotate({ by_player = player() })
  end, function(state)
    check_facing("rotated", state, SOUTH)
    T.check("the display moved", state.offsets[NORTH] ~= state.offsets[SOUTH])
    state.turned.flip({ horizontal = false, by_player = player() })
  end, function(state)
    check_facing("flipped", state, NORTH)
  end, undo, function(state)
    check_facing("flip undone", state, SOUTH)
  end, undo, function(state)
    check_facing("rotation undone", state, NORTH)
    T.check_program("rotate, flip and undo keep the program", state.surface, position, RUNNING)
  end)
end

--------------------------------------------------------------------------------
-- Side effects
--------------------------------------------------------------------------------

do
  local target, bystander = new_position(), new_position()
  sequence(function(state)
    state.probes = {}
    for i, position in ipairs({ target, bystander }) do
      state.probes[i] = T.probe(T.place(state.surface, position[1], position[2], OLD))
    end
    state.samples = 0
  end)
  local function sample(state)
    for i = 1, 2 do
      if T.emitted(state.probes[i]) == 1 then
        state.samples = state.samples + 1
      end
    end
  end
  sequence(function() end)
  for tick = clock + 1, clock + 8 do
    T.at(tick, sample)
  end
  sequence(function(state)
    stamp(state, target, NEW)
  end, function() end, function() end, function(state)
    T.equal("output never flickers while a blueprint is placed", state.samples, 16)
  end)
end

do
  local position, vanilla_position = new_position(), new_position()
  local function vanilla(state)
    return state.surface.find_entity("arithmetic-combinator", vanilla_position)
  end
  sequence(function(state)
    T.place(state.surface, position[1], position[2], OLD)
    T.build(state.surface, "arithmetic-combinator", vanilla_position[1], vanilla_position[2])
    local control = vanilla(state).get_or_create_control_behavior()
    control.parameters = { first_signal = T.signal("signal-A"), second_constant = 7, operation = "*" }
    state.vanilla_before = T.text(control.parameters)
    vanilla(state).copy_settings(state.sources[NEW], player())
  end, function(state)
    local after = T.text(vanilla(state).get_control_behavior().parameters)
    T.equal("pasting onto a vanilla combinator changes nothing", after, state.vanilla_before)
    T.sequencer_at(state.surface, position).copy_settings(vanilla(state), player())
  end, undo, function(state)
    T.check_program("pasting from a vanilla combinator changes nothing", state.surface, position, OLD)
  end)
end

--------------------------------------------------------------------------------
-- Map editor: removal and undo are instant, with no ghost in between
--------------------------------------------------------------------------------

do
  local position = new_position()
  sequence(function(state)
    T.place(state.surface, position[1], position[2], OLD)
    player().toggle_map_editor()
    game.tick_paused = false -- luacheck: ignore 122
    player().teleport({ 0, -4 }, state.surface)
    T.equal("setup: map editor", player().controller_type, defines.controllers.editor)
  end, function(state)
    T.sequencer_at(state.surface, position).order_deconstruction("player", player())
  end, function(state)
    T.check("editor removal is instant", T.sequencer_at(state.surface, position) == nil)
    undo()
  end, function(state)
    T.check("editor undo is instant", T.sequencer_at(state.surface, position) ~= nil)
    T.check_program("editor undo restores the program", state.surface, position, OLD)
  end)
end

T.finish(clock + 1)
