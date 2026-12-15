local clay = require("tests.clay_helpers")
local harness = require("tests.harness")

describe("select hints snapshot", function()
  it("preserves the rendered select with multiple hints", function()
    local ui = harness.boot().hollow.ui
    ui.select.open({
      prompt = "Choose",
      items = { "one", "two" },
      actions = {
        { name = "open", key = "<CR>", desc = "open", action = function() end },
        { name = "remove", key = "<C-d>", desc = "remove", action = function() end },
      },
    })
    local surface = require("hollow.state").get().ui.overlay_stack[1]._layout_surface
    local nodes =
      harness.snapshot_surface(surface, { width = 800, height = 600, cell_w = 8, cell_h = 19 })
    harness.fixture("src/lua/tests/fixtures/select_hints_snapshot.json", nodes)
  end)

  it("keeps the plain-text fallback for more than 32 hint runs", function()
    local ui = harness.boot().hollow.ui
    local actions = {}
    for i = 1, 12 do
      actions[i] = { name = "action" .. i, key = "x", desc = "item" .. i, action = function() end }
    end
    ui.select.open({ items = { "one" }, actions = actions })
    local surface = require("hollow.state").get().ui.overlay_stack[1]._layout_surface
    local nodes = surface:snapshot({ cell_w = 8, cell_h = 19 })
    for index, node in ipairs(nodes) do
      if node.id and node.id:match(":select:hints$") then
        assert.equals(1, node.children)
        assert.matches("Item12 x$", nodes[index + 1].text)
        return
      end
    end
    error("missing select hints")
  end)

  it("preserves a measured select viewport with scrollbar", function()
    local ui = harness.boot().hollow.ui
    local items = {}
    for i = 1, 30 do
      items[i] = "item " .. i
    end
    ui.select.open({ items = items })
    local surface = require("hollow.state").get().ui.overlay_stack[1]._layout_surface
    local ctx = { width = 800, height = 600, cell_w = 10, cell_h = 20 }
    surface:snapshot(ctx)
    surface.metrics["select:viewport"] = { width = 400, height = 48 }
    surface:invalidate()
    local selection_bg = ui.resolve_theme("select").selection_bg
    local top = clay.by_id(harness.snapshot_surface(surface, ctx))
    local viewport = top["test:select:viewport"]
    assert.matches("^test:select:scrollbar:", viewport.scrollbar_id)
    assert.is_true(math.abs(viewport.scrollbar_thumb_size - 2 / 30) < 1e-6)
    assert.is_nil(viewport.scrollbar_thumb_ratio)
    assert.equals("test:select:item:1", viewport.reveal)
    assert.equals("item 1", top[viewport.reveal].label)
    assert.equals(selection_bg, top[viewport.reveal].bg)
    assert.is_nil(top["test:select:item:30"])

    assert.is_true(ui.dispatch_overlay_key("end", 0))
    local bottom = clay.by_id(harness.snapshot_surface(surface, ctx))
    viewport = bottom["test:select:viewport"]
    assert.equals(1, viewport.scrollbar_thumb_ratio)
    assert.equals("test:select:item:30", viewport.reveal)
    assert.equals("item 30", bottom[viewport.reveal].label)
    assert.equals(selection_bg, bottom[viewport.reveal].bg)
    assert.is_nil(bottom["test:select:item:1"])
  end)
end)
