-- Run from repository root: luajit scripts/bench-pickers.lua [iterations]
-- CPU time for Lua event handling and snapshot construction, not native layout.
package.path = "scripts/?.lua;src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local bench = require("picker_bench")
local harness = require("tests.harness")

local iterations = bench.parse_iterations(arg[1])
local fixtures = bench.make_fixtures(100)

for _, picker in ipairs(bench.PICKERS) do
  local session = bench.open_session(harness, picker, fixtures)
  session.open()
  session.frame(1200)
  for _, scenario in ipairs(bench.SCENARIOS) do
    local step = session.make_step(scenario)
    for i = 1, 20 do
      step(i)
    end
    local samples = {}
    for sample = 1, 7 do
      collectgarbage("collect")
      local start = os.clock()
      for i = 1, iterations do
        step(i)
      end
      samples[sample] = (os.clock() - start) * 1000 / iterations
    end
    print(string.format("%-9s %-9s %.4f ms/step", picker, scenario, bench.median(samples)))
  end
  session.ui.overlay.clear()
end
