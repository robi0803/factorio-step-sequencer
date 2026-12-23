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

    it("rejects special virtual signals (each, anything, everything, unknown, any-quality)", function()
      for _, name in ipairs({
        "signal-each",
        "signal-anything",
        "signal-everything",
        "signal-unknown",
        "signal-any-quality",
      }) do
        assert.is_nil(config.sanitize_signal({ type = "virtual", name = name }))
      end
    end)

    it("enforces max 32 steps, 32-char labels, and valid intervals", function()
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
      assert.are.equal(32, #clean.steps[1].label)
      assert.are.equal(1, clean.steps[1].trigger.duration_ticks)
    end)

    it("clamps oversized and non-finite duration_ticks to int32 max without crashing time_format", function()
      local time_format = require("scripts.lib.time_format")
      for _, raw_ticks in ipairs({ 3.6e24, math.huge, 2147483648, 2147483647 }) do
        local trig = config.sanitize_trigger({ mode = "time", duration_ticks = raw_ticks })
        assert.are.equal(2147483647, trig.duration_ticks)
        assert.is_string(time_format.format_elapsed(0, trig.duration_ticks))
      end
      for _, bad_ticks in ipairs({ 0, -5, 0 / 0, "bogus" }) do
        local trig = config.sanitize_trigger({ mode = "time", duration_ticks = bad_ticks })
        assert.are.equal(1, trig.duration_ticks)
      end
    end)

    it("truncates labels to 32 UTF-8 characters without splitting multi-byte codepoints", function()
      -- 35 Cyrillic 'Ж' (2 bytes each = 70 bytes) -> 32 characters (64 bytes)
      local cyr = string.rep("\208\150", 35)
      local clean_cyr = config.truncate_label(cyr)
      assert.are.equal(string.rep("\208\150", 32), clean_cyr)

      -- 34 CJK '中' (3 bytes each = 102 bytes) -> 32 characters (96 bytes)
      local cjk = string.rep("\228\184\173", 34)
      local clean_cjk = config.truncate_label(cjk)
      assert.are.equal(string.rep("\228\184\173", 32), clean_cjk)

      -- 33 4-byte emoji '🚀' (4 bytes each = 132 bytes) -> 32 characters (128 bytes)
      local emoji = string.rep("\240\159\154\128", 33)
      local clean_emoji = config.truncate_label(emoji)
      assert.are.equal(string.rep("\240\159\154\128", 32), clean_emoji)

      -- Sanitizer uses UTF-8-safe truncation
      local cfg = config.migrate_and_sanitize_config({
        schema_version = 1,
        steps = { { label = cjk } },
      })
      assert.are.equal(string.rep("\228\184\173", 32), cfg.steps[1].label)
    end)

    it("deterministically sanitizes sparse step arrays capped at MAX_STEPS", function()
      local clean = config.migrate_and_sanitize_config({
        schema_version = 1,
        steps = {
          [1] = { label = "First" },
          [3] = { label = "Third" },
          [33] = { label = "OutOfBounds" },
          [1000] = { label = "WayOut" },
        },
      })
      assert.are.equal(3, #clean.steps)
      assert.are.equal("First", clean.steps[1].label)
      assert.is_nil(clean.steps[2].label)
      assert.is_nil(clean.steps[2].trigger)
      assert.are.equal("Third", clean.steps[3].label)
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
