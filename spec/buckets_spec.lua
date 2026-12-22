local buckets = require("scripts.lib.buckets")

describe("scripts.lib.buckets", function()
  it("staggers unit_numbers deterministically matching (tick + unit_number) % interval == 0", function()
    local b = buckets.new()
    for id = 1, 10 do
      buckets.add(b, id, 5)
    end

    local seen_counts = {}
    for tick = 0, 4 do
      local list = buckets.get_active_list(b, 5, tick)
      assert.are.equal(2, #list)
      for i = 1, #list do
        local id = list[i]
        assert.are.equal(0, (tick + id) % 5)
        seen_counts[id] = (seen_counts[id] or 0) + 1
      end
    end

    for id = 1, 10 do
      assert.are.equal(1, seen_counts[id])
    end
  end)

  it("supports O(1) remove and interval move without duplicates", function()
    local b = buckets.new()
    buckets.add(b, 10, 5)
    buckets.add(b, 15, 5)
    buckets.add(b, 20, 5)
    -- Duplicate add is a no-op
    buckets.add(b, 15, 5)

    local list = buckets.get_active_list(b, 5, 0)
    assert.are.equal(3, #list)

    buckets.remove(b, 15, 5)
    list = buckets.get_active_list(b, 5, 0)
    assert.are.equal(2, #list)

    buckets.move(b, 20, 5, 15)
    assert.are.equal(1, #buckets.get_active_list(b, 5, 0))
    assert.are.same({ 20 }, buckets.get_active_list(b, 15, 10))
  end)

  it("rebuilds buckets in deterministic ascending unit_number order", function()
    local sequencers = {
      [30] = { config = { scan_interval = 1 } },
      [10] = { config = { scan_interval = 1 } },
      [20] = { config = { scan_interval = 1 } },
    }
    local b = buckets.rebuild(sequencers)
    assert.are.same({ 10, 20, 30 }, buckets.get_active_list(b, 1, 0))
  end)

  it("uses the same fallback slot for add, remove, and move on unsupported intervals", function()
    local b = buckets.new()
    buckets.add(b, 42, 7)
    assert.are.same({ 42 }, buckets.get_active_list(b, 1, 0))

    buckets.remove(b, 42, 7)
    assert.are.same({}, buckets.get_active_list(b, 1, 0))

    buckets.add(b, 42, 7)
    buckets.move(b, 42, 7, 5)
    assert.are.same({}, buckets.get_active_list(b, 1, 0))
    assert.are.same({ 42 }, buckets.get_active_list(b, 5, 3))
  end)
end)
