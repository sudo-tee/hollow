local harness = require("tests.harness")

describe("empty state snapshots", function()
  it("preserves empty select, mux, and activity views", function()
    local hollow = harness.boot_activity_center().hollow
    local ui = hollow.ui
    local stack = require("hollow.state").get().ui.overlay_stack
    local ctx = { width = 800, height = 600, cell_w = 8, cell_h = 19 }
    local function snapshot()
      return harness.snapshot_surface(stack[#stack]._layout_surface, ctx)
    end
    ui.select.open({ items = {} })
    local snapshots = { snapshot() }
    ui.overlay.clear()
    ui.mux_navigator.open()
    ui.dispatch_overlay_key("slash", 0)
    for _ = 1, 3 do
      ui.dispatch_overlay_key("z", 0)
    end
    snapshots[2] = snapshot()
    ui.overlay.clear()
    hollow.activity.list = function()
      return {}
    end
    hollow.activity.running = function()
      return {}
    end
    hollow.activity.summary = function()
      return { count = 0 }
    end
    ui.activity.open()
    snapshots[3] = snapshot()
    harness.fixture("src/lua/tests/fixtures/empty_snapshots.json", snapshots)
  end)
end)
