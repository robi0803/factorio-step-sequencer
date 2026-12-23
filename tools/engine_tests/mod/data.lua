-- run.lua is written by run.py. The migration group adds an item here, then reloads the save without it.
if require("run").add_item then
  data:extend({
    {
      type = "item",
      name = "engine-test-item",
      icon = "__base__/graphics/icons/iron-plate.png",
      icon_size = 64,
      stack_size = 10,
    },
  })
end
