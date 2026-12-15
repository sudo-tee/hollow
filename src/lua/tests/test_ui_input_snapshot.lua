local harness = require("tests.harness")

describe("input overlay snapshots", function()
  it("preserves titled and untitled input overlays", function()
    local ui = harness.boot().hollow.ui
    local stack = require("hollow.state").get().ui.overlay_stack
    local function snapshot()
      local surface = stack[#stack]._layout_surface
      return harness.snapshot_surface(
        surface,
        { width = 800, height = 600, cell_w = 10, cell_h = 20 }
      )
    end
    ui.input.open({ prompt = "Rename", default = "workspace" })
    local snapshots = { snapshot() }
    ui.input.close()
    ui.input.open({ default = "value" })
    snapshots[2] = snapshot()
    harness.fixture("src/lua/tests/fixtures/input_snapshots.json", snapshots)
  end)
end)
