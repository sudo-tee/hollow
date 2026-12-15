-- Run from repository root: luajit scripts/bench-picker-memory.lua [even steps per batch]
-- Lua heap only; see docs/renderer-bench.md for measurement boundaries.
package.path = "scripts/?.lua;src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local bench = require("picker_bench")
local harness = require("tests.harness")

local iterations = bench.parse_iterations(arg[1])
local fixtures = bench.make_fixtures(100)

local function heap()
  collectgarbage("collect")
  return collectgarbage("count")
end

print(string.format("Lua heap KiB; 100 entries, %d steps/cycles per batch, 7 batches", iterations))
for _, picker in ipairs(bench.PICKERS) do
  local session = bench.open_session(harness, picker, fixtures)
  session.open()
  session.frame(1200)
  for _, scenario in ipairs(bench.SCENARIOS) do
    local step = session.make_step(scenario)
    for i = 1, 20 do
      step(i)
    end
    local retained, uncollected, deltas = {}, {}, {}
    for sample = 1, 7 do
      retained[sample] = heap()
      collectgarbage("stop")
      local before = collectgarbage("count")
      step(sample % 2 == 1 and 1 or 2)
      uncollected[sample] = collectgarbage("count") - before
      collectgarbage("restart")
      before = heap()
      for i = 1, iterations do
        step(i)
      end
      deltas[sample] = heap() - before
    end
    print(
      string.format(
        "%-9s %-9s retained=%9.1f KiB  uncollected/step=%9.1f KiB  batch-delta=%+8.1f KiB",
        picker,
        scenario,
        bench.median(retained),
        bench.median(uncollected),
        bench.median(deltas)
      )
    )
  end
  session.ui.overlay.clear()
  local function cycle()
    session.open()
    session.frame(1200)
    session.ui.overlay.clear()
  end
  for _ = 1, 20 do
    cycle()
  end
  local deltas = {}
  for sample = 1, 7 do
    local before = heap()
    for _ = 1, iterations do
      cycle()
    end
    deltas[sample] = heap() - before
  end
  local parts = {}
  for i = 1, 7 do
    parts[i] = string.format("%+.1f", deltas[i])
  end
  print(
    string.format(
      "%-9s lifecycle batch-deltas KiB: %s (median %+.1f)",
      picker,
      table.concat(parts, ", "),
      bench.median(deltas)
    )
  )
end
