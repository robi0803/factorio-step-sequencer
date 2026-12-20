local runtime = require("scripts.runtime")

local ENTITY_FILTER = { { filter = "name", name = "step-sequencer" } }

script.on_init(runtime.on_init)
script.on_configuration_changed(runtime.on_configuration_changed)

script.on_event(defines.events.on_tick, runtime.on_tick)

script.on_event(defines.events.on_built_entity, runtime.on_built, ENTITY_FILTER)
script.on_event(defines.events.on_robot_built_entity, runtime.on_built, ENTITY_FILTER)
script.on_event(defines.events.on_space_platform_built_entity, runtime.on_built, ENTITY_FILTER)
script.on_event(defines.events.script_raised_built, runtime.on_built, ENTITY_FILTER)
script.on_event(defines.events.script_raised_revive, runtime.on_built, ENTITY_FILTER)

script.on_event(defines.events.on_player_mined_entity, runtime.on_destroyed, ENTITY_FILTER)
script.on_event(defines.events.on_robot_mined_entity, runtime.on_destroyed, ENTITY_FILTER)
script.on_event(defines.events.on_space_platform_mined_entity, runtime.on_destroyed, ENTITY_FILTER)
script.on_event(defines.events.on_entity_died, runtime.on_destroyed, ENTITY_FILTER)
script.on_event(defines.events.script_raised_destroy, runtime.on_destroyed, ENTITY_FILTER)
script.on_event(defines.events.on_object_destroyed, runtime.on_object_destroyed)

script.on_event(defines.events.on_player_setup_blueprint, runtime.on_player_setup_blueprint)
script.on_event(defines.events.on_entity_settings_pasted, runtime.on_entity_settings_pasted)
script.on_event(defines.events.on_entity_cloned, runtime.on_entity_cloned, ENTITY_FILTER)
