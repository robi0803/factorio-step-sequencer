local time_format = require("scripts.lib.time_format")

describe("scripts.lib.time_format", function()
  it("converts ticks to friendly value + unit pairs", function()
    local v, u = time_format.ticks_to_value_unit(300)
    assert.are.equal(5, v)
    assert.are.equal(2, u) -- seconds

    v, u = time_format.ticks_to_value_unit(7200)
    assert.are.equal(2, v)
    assert.are.equal(3, u) -- minutes

    v, u = time_format.ticks_to_value_unit(15)
    assert.are.equal(15, v)
    assert.are.equal(1, u) -- ticks
  end)

  it("converts value + unit back to integer ticks >= 1", function()
    assert.are.equal(300, time_format.value_unit_to_ticks("5", 2))
    assert.are.equal(90, time_format.value_unit_to_ticks("1.5", 2))
    assert.are.equal(7200, time_format.value_unit_to_ticks(2, 3))
    assert.are.equal(1, time_format.value_unit_to_ticks(0, 2))
    assert.are.equal(1, time_format.value_unit_to_ticks("bad", 2))
  end)

  it("formats elapsed telemetry for timed and non-timed steps", function()
    assert.are.equal("2.5s / 5s", time_format.format_elapsed(150, 300))
    assert.are.equal("12t / 30t", time_format.format_elapsed(12, 30))
    assert.are.equal("23.8s", time_format.format_elapsed(1428, nil))
  end)
end)
