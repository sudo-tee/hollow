local clay = require("tests.clay_helpers")
local harness = require("tests.harness")

describe("activity snapshots", function()
  it("preserves list and detail hint nodes", function()
    local env = harness.boot_activity_center()
    local hollow = env.hollow
    local ui = hollow.ui
    local entries = {
      {
        id = "one",
        kind = "notification",
        title = "Example",
        message = "Details",
        pending = true,
        level = "info",
      },
    }
    hollow.activity.list = function()
      return entries
    end
    hollow.activity.running = function()
      return {}
    end
    hollow.activity.summary = function()
      return { count = 1 }
    end
    ui.activity.open()
    local surface = env.state.get().ui.overlay_stack[1]._layout_surface
    local function snapshot()
      return harness.snapshot_surface(
        surface,
        { width = 800, height = 600, cell_w = 8, cell_h = 19 }
      )
    end
    local snapshots = { snapshot() }
    ui.dispatch_overlay_key("v", 0)
    snapshots[2] = snapshot()
    harness.fixture("plugins/activity_center/tests/fixtures/activity_snapshot.json", snapshots)
  end)

  it("preserves list and details scrollbar paint", function()
    local env = harness.boot_activity_center()
    local hollow = env.hollow
    local ui = hollow.ui
    local entries = {}
    for i = 1, 30 do
      entries[i] = {
        id = i,
        kind = "notification",
        title = "Item " .. i,
        message = i == 1 and string.rep("word ", 3000) or "Details",
        pending = true,
        level = "info",
      }
    end
    hollow.activity.list = function()
      return entries
    end
    hollow.activity.running = function()
      return {}
    end
    hollow.activity.summary = function()
      return { count = #entries }
    end
    ui.activity.open({ height = 1000 })
    local surface = env.state.get().ui.overlay_stack[1]._layout_surface
    local ctx = { width = 800, height = 600, cell_w = 10, cell_h = 20 }
    local function assert_scrollbar(view)
      assert.is_true(view.scroll)
      assert.is_string(view.scrollbar_id)
      assert.is_true(view.scrollbar_thumb_size > 0 and view.scrollbar_thumb_size < 1)
      assert.is_string(view.scrollbar_thumb_color)
      assert.is_string(view.scrollbar_track_color)
      assert.not_equals(view.scrollbar_track_color, view.scrollbar_thumb_color)
    end
    surface:snapshot(ctx)
    surface.metrics["activity:viewport"] = { width = 400, height = 48 }
    surface:invalidate()
    local list = clay.by_id(harness.snapshot_surface(surface, ctx))
    local viewport = list["test:activity:viewport"]
    assert_scrollbar(viewport)
    assert.equals("test:activity:item:1", viewport.reveal)
    assert.is_nil(viewport.scrollbar_thumb_ratio)
    assert.matches("^Item 1 · word", list[viewport.reveal].label)
    assert.equals(ui.resolve_theme("select").selection_bg, list[viewport.reveal].bg)
    assert.equals("Item 2 · Details", list["test:activity:item:2"].label)
    assert.is_nil(list["test:activity:item:30"])

    ui.dispatch_overlay_key("v", 0)
    local details = clay.by_id(harness.snapshot_surface(surface, ctx))
    assert_scrollbar(details["test:activity:details"])
    assert.equals(20, details["test:activity:details"].children)
    assert.is_nil(details["test:activity:viewport"])
  end)
end)
