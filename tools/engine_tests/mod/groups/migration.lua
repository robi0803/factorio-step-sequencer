-- run.py creates this map with an extra item, then loads it without that item, as if its mod had been removed.
local T = require("lib")

local ITEM = { type = "item", name = "engine-test-item" }
local A = T.signal("signal-A")

T.on_create = function(state)
  state.surface = T.make_surface()
  T.place(state.surface, 0.5, 0, T.program({
    T.circuit(T.above(ITEM, 5), "uses the item"),
    T.circuit(T.above(A, 5), "unaffected"),
  }, {
    output_signal = ITEM,
    scan_interval = 5,
    end_behavior = "halt",
    reset_condition = T.above(ITEM, 5),
  }))
end

T.at(20, function(state)
  T.check("the item was removed", prototypes.item[ITEM.name] == nil)
  T.check_program("removed signals are stripped and the rest is kept", state.surface, { 0.5, 0 }, {
    schema_version = 1,
    scan_interval = 5,
    end_behavior = "halt",
    steps = { T.hold("uses the item"), T.circuit(T.above(A, 5), "unaffected") },
  })
end)

T.finish(21)
