local config = require("scripts.lib.config")

describe("scripts.lib.config", function()
  describe("default_config", function()
    it("creates a valid schema v1 config with signal-S and loop mode", function()
      local cfg = config.default_config()
      assert.are.equal(1, cfg.schema_version)
      assert.are.same({ type = "virtual", name = "signal-S" }, cfg.output_signal)
      assert.are.equal("loop", cfg.end_behavior)
      assert.are.equal(1, cfg.scan_interval)
      assert.is_nil(cfg.reset_condition)
      assert.are.same({}, cfg.steps)
    end)
  end)

  describe("migrate_and_sanitize_config", function()
    it("returns default config for non-table input", function()
      local cfg = config.migrate_and_sanitize_config(nil)
      assert.are.same(config.default_config(), cfg)
    end)

    it("preserves quality-aware signals and valid circuit/time/hold steps", function()
      local raw = {
        schema_version = 1,
        output_signal = { type = "item", name = "iron-plate", quality = "legendary" },
        end_behavior = "halt",
        scan_interval = 15,
        reset_condition = {
          left_signal = { type = "virtual", name = "signal-R" },
          left_wire = "red",
          comparator = ">=",
          right_type = "constant",
          right_constant = 1,
        },
        steps = {
          {
            label = "Load",
            trigger = {
              mode = "circuit",
              condition = {
                left_signal = { type = "item", name = "copper-plate", quality = "epic" },
                left_wire = "both",
                comparator = ">",
                right_type = "signal",
                right_signal = { type = "virtual", name = "signal-A" },
                right_wire = "green",
              },
            },
          },
          {
            label = "Wait",
            trigger = { mode = "time", duration_ticks = 300 },
          },
          {
            label = "Hold",
          },
        },
      }

      local clean = config.migrate_and_sanitize_config(raw)
      assert.are.same(raw, clean)
      -- Value isolation check
      raw.steps[1].label = "Mutated"
      assert.are.equal("Load", clean.steps[1].label)
    end)

    it("strips invalid/removed-mod signals without crashing", function()
      local removed = { ["modded-ore"] = true, ["modded-sig"] = true }
      local function is_valid(sig)
        return not removed[sig.name]
      end

      local raw = {
        schema_version = 1,
        output_signal = { type = "virtual", name = "modded-sig" },
        reset_condition = {
          left_signal = { type = "item", name = "modded-ore" },
          left_wire = "both",
          comparator = ">",
          right_type = "constant",
          right_constant = 0,
        },
        steps = {
          {
            label = "Broken left",
            trigger = {
              mode = "circuit",
              condition = {
                left_signal = { type = "item", name = "modded-ore" },
                left_wire = "both",
                comparator = "=",
                right_type = "constant",
                right_constant = 5,
              },
            },
          },
          {
            label = "Broken right",
            trigger = {
              mode = "circuit",
              condition = {
                left_signal = { type = "item", name = "iron-plate" },
                left_wire = "red",
                comparator = "<",
                right_type = "signal",
                right_signal = { type = "virtual", name = "modded-sig" },
                right_wire = "green",
              },
            },
          },
        },
      }

      local clean = config.migrate_and_sanitize_config(raw, is_valid)
      assert.is_nil(clean.output_signal)
      assert.is_nil(clean.reset_condition)
      assert.is_nil(clean.steps[1].trigger)
      assert.is_nil(clean.steps[2].trigger)
    end)

    it("rejects special virtual signals (each, anything, everything)", function()
      for _, name in ipairs({ "signal-each", "signal-anything", "signal-everything" }) do
        assert.is_nil(config.sanitize_signal({ type = "virtual", name = name }))
      end
    end)

    it("enforces max 32 steps, 64-char labels, and valid intervals", function()
      local steps = {}
      for i = 1, 40 do
        steps[i] = {
          label = string.rep("x", 80),
          trigger = { mode = "time", duration_ticks = -5 },
        }
      end

      local clean = config.migrate_and_sanitize_config({
        schema_version = 1,
        end_behavior = "bogus",
        scan_interval = 7,
        steps = steps,
      })

      assert.are.equal("loop", clean.end_behavior)
      assert.are.equal(1, clean.scan_interval)
      assert.are.equal(32, #clean.steps)
      assert.are.equal(64, #clean.steps[1].label)
      assert.are.equal(1, clean.steps[1].trigger.duration_ticks)
    end)
  end)

  describe("move_step", function()
    it("reorders steps and updates current_step to follow the moved row", function()
      local cfg = {
        steps = {
          { label = "A" },
          { label = "B" },
          { label = "C" },
        },
      }

      -- Move A (1) -> 3: order becomes B(1), C(2), A(3)
      local cur = config.move_step(cfg, 1, 1, 3)
      assert.are.equal(3, cur)
      assert.are.equal("B", cfg.steps[1].label)
      assert.are.equal("C", cfg.steps[2].label)
      assert.are.equal("A", cfg.steps[3].label)

      -- Move A (3) -> 2: order becomes B(1), A(2), C(3)
      cur = config.move_step(cfg, 3, 3, 2)
      assert.are.equal(2, cur)
      assert.are.equal("A", cfg.steps[2].label)
    end)
  end)

  describe("delete_step", function()
    it("clamps current_step to 1 and resets elapsed_ticks when deleting active step", function()
      local cfg = {
        steps = {
          { label = "A" },
          { label = "B" },
          { label = "C" },
        },
      }

      local cur, elapsed = config.delete_step(cfg, 2, 120, 2)
      assert.are.equal(1, cur)
      assert.are.equal(0, elapsed)
      assert.are.equal(2, #cfg.steps)
      assert.are.equal("C", cfg.steps[2].label)
    end)

    it("shifts current_step down and preserves elapsed_ticks when deleting an earlier row", function()
      local cfg = {
        steps = {
          { label = "A" },
          { label = "B" },
          { label = "C" },
        },
      }

      local cur, elapsed = config.delete_step(cfg, 3, 75, 1)
      assert.are.equal(2, cur)
      assert.are.equal(75, elapsed)
    end)

    it("sets current_step to 0 when deleting the last remaining step", function()
      local cfg = { steps = { { label = "Only" } } }
      local cur, elapsed = config.delete_step(cfg, 1, 50, 1)
      assert.are.equal(0, cur)
      assert.are.equal(0, elapsed)
      assert.are.equal(0, #cfg.steps)
    end)
  end)
end)
