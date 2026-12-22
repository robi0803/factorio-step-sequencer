-- Sync Aquilo freezing / heating_energy from arithmetic-combinator after Space Age's data-updates.lua runs.
local base_arith = data.raw["arithmetic-combinator"] and data.raw["arithmetic-combinator"]["arithmetic-combinator"]
local seq = data.raw["arithmetic-combinator"] and data.raw["arithmetic-combinator"]["step-sequencer"]
if base_arith and seq and base_arith.heating_energy ~= nil then
  seq.heating_energy = base_arith.heating_energy
end
