local runtime = require("scripts.runtime")
local gui = require("scripts.gui")

local ENTITY_FILTER = { { filter = "name", name = "step-sequencer" } }
local ARITH_TYPE_FILTER = { { filter = "type", type = "arithmetic-combinator" } }

runtime.on_entity_unregistered = gui.close_for_entity
runtime.on_entity_config_pasted = gui.rebuild_for_entity
runtime.on_configuration_changed_gui = gui.close_all

script.on_init(runtime.on_init)
script.on_configuration_changed(runtime.on_configuration_changed)

script.on_event(defines.events.on_tick, function(event)
  runtime.on_tick(event)
  gui.on_tick(event)
end)

script.on_event(defines.events.on_pre_build, runtime.on_pre_build)
script.on_event(defines.events.on_built_entity, runtime.on_built, ENTITY_FILTER)
script.on_event(defines.events.on_robot_built_entity, runtime.on_built, ENTITY_FILTER)
script.on_event(defines.events.on_space_platform_built_entity, runtime.on_built, ENTITY_FILTER)
script.on_event(defines.events.script_raised_built, runtime.on_built, ENTITY_FILTER)
script.on_event(defines.events.script_raised_revive, runtime.on_built, ENTITY_FILTER)

script.on_event(defines.events.on_player_mined_entity, runtime.on_destroyed, ENTITY_FILTER)
script.on_event(defines.events.on_robot_mined_entity, runtime.on_destroyed, ENTITY_FILTER)
script.on_event(defines.events.on_space_platform_mined_entity, runtime.on_destroyed, ENTITY_FILTER)
script.on_event(defines.events.on_marked_for_deconstruction, runtime.on_marked_for_deconstruction, ENTITY_FILTER)
script.on_event(defines.events.on_entity_died, runtime.on_entity_died, ENTITY_FILTER)
script.on_event(defines.events.on_post_entity_died, runtime.on_post_entity_died, ARITH_TYPE_FILTER)
script.on_event(defines.events.script_raised_destroy, runtime.on_script_raised_destroy, ENTITY_FILTER)
script.on_event(defines.events.on_object_destroyed, runtime.on_object_destroyed)

script.on_event(defines.events.on_player_setup_blueprint, runtime.on_player_setup_blueprint)
if defines.events.on_blueprint_settings_pasted then
  script.on_event(defines.events.on_blueprint_settings_pasted, runtime.on_blueprint_settings_pasted)
end
script.on_event(defines.events.on_pre_entity_settings_pasted, runtime.on_pre_entity_settings_pasted)
script.on_event(defines.events.on_entity_settings_pasted, runtime.on_entity_settings_pasted)
script.on_event(defines.events.on_entity_cloned, runtime.on_entity_cloned, ENTITY_FILTER)
if defines.events.script_raised_teleported then
  script.on_event(defines.events.script_raised_teleported, runtime.on_entity_teleported)
end
script.on_event(defines.events.on_player_rotated_entity, runtime.on_player_rotated_entity)
if defines.events.on_player_flipped_entity then
  script.on_event(defines.events.on_player_flipped_entity, runtime.on_player_rotated_entity)
end
if defines.events.on_undo_applied then
  script.on_event(defines.events.on_undo_applied, runtime.on_undo_applied)
end
if defines.events.on_redo_applied then
  script.on_event(defines.events.on_redo_applied, runtime.on_redo_applied)
end

script.on_event(defines.events.on_player_left_game, gui.on_player_cleanup)
script.on_event(defines.events.on_player_died, gui.on_player_cleanup)
script.on_event(defines.events.on_player_removed, gui.on_player_cleanup)

script.on_event(defines.events.on_gui_opened, gui.on_gui_opened)
script.on_event(defines.events.on_gui_closed, gui.on_gui_closed)
script.on_event(defines.events.on_gui_click, gui.on_gui_click)
script.on_event(defines.events.on_gui_elem_changed, gui.on_gui_elem_changed)
script.on_event(defines.events.on_gui_switch_state_changed, gui.on_gui_switch_state_changed)
script.on_event(defines.events.on_gui_selection_state_changed, gui.on_gui_selection_state_changed)
script.on_event(defines.events.on_gui_checked_state_changed, gui.on_gui_checked_state_changed)
script.on_event(defines.events.on_gui_text_changed, gui.on_gui_text_changed)
script.on_event(defines.events.on_gui_confirmed, gui.on_gui_confirmed)
