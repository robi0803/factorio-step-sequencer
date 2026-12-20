local evaluator = require("scripts.lib.evaluator")

local function make_reader(signals)
  return function(sig, wire)
    local key = sig.name .. "@" .. (sig.quality or "normal")
    local entry = signals[key]
    if not entry then
      return 0
    end
    if wire == "red" then
      return entry.red or 0
    elseif wire == "green" then
      return entry.green or 0
    else
      return (entry.red or 0) + (entry.green or 0)
    end
  end
end

local function circuit_step(sig_name, cmp, val, opts)
  opts = opts or {}
  return {
    trigger = {
      mode = "circuit",
      condition = {
        left_signal = { type = opts.sig_type or "virtual", name = sig_name, quality = opts.quality },
        left_wire = opts.wire or "both",
        comparator = cmp,
        right_type = opts.right_signal and "signal" or "constant",
        right_constant = (not opts.right_signal) and val or nil,
        right_signal = opts.right_signal,
        right_wire = opts.right_wire,
      },
    },
    next_step = opts.next_step,
  }
end

describe("scripts.lib.evaluator", function()
  it("loops linearly 1 -> 2 -> 3 -> 1 and advances at most one step per tick", function()
    local signals = { ["signal-A@normal"] = { red = 1 } }
    local read = make_reader(signals)
    local state = {
      config = {
        end_behavior = "loop",
        scan_interval = 1,
        steps = {
          circuit_step("signal-A", ">", 0),
          circuit_step("signal-A", ">", 0),
          circuit_step("signal-A", ">", 0),
        },
      },
      current_step = 1,
      elapsed_ticks = 0,
    }

    -- Even though all 3 steps are immediately true, only 1 transition happens per tick
    assert.is_true(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(2, state.current_step)
    assert.are.equal(0, state.elapsed_ticks)

    assert.is_true(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(3, state.current_step)

    assert.is_true(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(1, state.current_step)
  end)

  it("halts at step 0 in halt mode and restarts on global reset_condition", function()
    local signals = { ["signal-A@normal"] = { red = 1 }, ["signal-R@normal"] = { green = 0 } }
    local read = make_reader(signals)
    local state = {
      config = {
        end_behavior = "halt",
        scan_interval = 1,
        reset_condition = {
          left_signal = { type = "virtual", name = "signal-R" },
          left_wire = "green",
          comparator = ">",
          right_type = "constant",
          right_constant = 0,
        },
        steps = {
          circuit_step("signal-A", "=", 1),
          circuit_step("signal-A", "=", 1),
        },
      },
      current_step = 1,
      elapsed_ticks = 0,
    }

    evaluator.evaluate_tick(state, true, read) -- 1 -> 2
    assert.are.equal(2, state.current_step)

    evaluator.evaluate_tick(state, true, read) -- 2 -> 0 (halted)
    assert.are.equal(0, state.current_step)

    -- Remains halted when reset is false
    assert.is_false(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(0, state.current_step)

    -- Global reset wakes halted sequencer to Step 1 and holds while true
    signals["signal-R@normal"].green = 1
    assert.is_true(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(1, state.current_step)
    assert.are.equal(0, state.elapsed_ticks)

    -- While reset stays true, does NOT advance to step 2 even though step 1 trigger is true
    assert.is_false(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(1, state.current_step)
    assert.are.equal(0, state.elapsed_ticks)
  end)

  it("evaluates red, green, both wires, signal-vs-signal, and quality signals", function()
    local signals = {
      ["iron-plate@legendary"] = { red = 4, green = 6 },
      ["iron-plate@normal"] = { red = 100, green = 0 },
      ["signal-B@normal"] = { red = 1, green = 9 },
    }
    local read = make_reader(signals)
    local state = {
      config = {
        end_behavior = "loop",
        scan_interval = 1,
        steps = {
          -- Both wires legendary iron (4+6=10) > green signal-B (9)
          circuit_step("iron-plate", ">", nil, {
            sig_type = "item",
            quality = "legendary",
            wire = "both",
            right_signal = { type = "virtual", name = "signal-B" },
            right_wire = "green",
          }),
          -- Red-only legendary iron (4) >= 5 -> false
          circuit_step("iron-plate", ">=", 5, {
            sig_type = "item",
            quality = "legendary",
            wire = "red",
          }),
        },
      },
      current_step = 1,
      elapsed_ticks = 0,
    }

    assert.is_true(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(2, state.current_step)

    assert.is_false(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(2, state.current_step)
    assert.are.equal(1, state.elapsed_ticks)
  end)

  it("handles timed steps, scan_interval increments, hold states, and no_power freeze", function()
    local read = make_reader({})
    local state = {
      config = {
        end_behavior = "loop",
        scan_interval = 5,
        steps = {
          { trigger = { mode = "time", duration_ticks = 12 } },
          {}, -- nil trigger = hold
        },
      },
      current_step = 1,
      elapsed_ticks = 0,
    }

    -- Powered tick 1: elapsed 5 < 12
    assert.is_false(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(5, state.elapsed_ticks)

    -- Unpowered tick: freezes elapsed_ticks
    assert.is_false(evaluator.evaluate_tick(state, false, read))
    assert.are.equal(5, state.elapsed_ticks)

    -- Powered tick 2: elapsed 10 < 12
    assert.is_false(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(10, state.elapsed_ticks)

    -- Powered tick 3: elapsed 15 >= 12 -> advance to step 2 (hold)
    assert.is_true(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(2, state.current_step)
    assert.are.equal(0, state.elapsed_ticks)

    -- Hold step never advances
    assert.is_false(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(2, state.current_step)
    assert.are.equal(5, state.elapsed_ticks)
  end)

  it("supports forward, backward, and self-transition next_step jumps", function()
    local read = make_reader({ ["signal-X@normal"] = { red = 1 } })
    local state = {
      config = {
        end_behavior = "loop",
        scan_interval = 1,
        steps = {
          circuit_step("signal-X", "=", 1, { next_step = 3 }),
          {},
          circuit_step("signal-X", "=", 1, { next_step = 3 }), -- self-transition
        },
      },
      current_step = 1,
      elapsed_ticks = 10,
    }

    assert.is_true(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(3, state.current_step)
    assert.are.equal(0, state.elapsed_ticks)

    -- Self-transition resets elapsed_ticks without changing emitted step
    state.elapsed_ticks = 42
    assert.is_false(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(3, state.current_step)
    assert.are.equal(0, state.elapsed_ticks)
  end)

  it("sets current_step to 0 when step table is empty", function()
    local read = make_reader({})
    local state = {
      config = { end_behavior = "loop", scan_interval = 1, steps = {} },
      current_step = 1,
      elapsed_ticks = 10,
    }

    assert.is_true(evaluator.evaluate_tick(state, true, read))
    assert.are.equal(0, state.current_step)
    assert.are.equal(0, state.elapsed_ticks)
  end)
end)
