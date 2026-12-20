local util = require("util")
local step_sequencer = require("prototypes.step-sequencer")

data:extend(step_sequencer.build_prototypes(data.raw, util.table.deepcopy))
