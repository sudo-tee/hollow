local clay = require("tests.clay_helpers")
local harness = require("tests.harness")

describe("mux navigator viewport", function()
  it("adds a measured scrollbar without changing row labels or selection", function()
    local hollow = harness.boot().hollow
    local ui = hollow.ui
    local base = hollow.term.mux_tree()
    local original, panes = base[1].tabs[1].panes[1], {}
    for i = 1, 8 do
      local pane = {}
      for key, value in pairs(original) do
        pane[key] = value
      end
      pane.id, pane.title = i, "pane " .. i
      panes[i] = pane
    end
    base[1].tabs[1].panes = panes
    hollow.term.mux_tree = function()
      return base
    end
    ui.mux_navigator.open()
    local surface = require("hollow.state").get().ui.overlay_stack[1]._layout_surface
    local ctx = { width = 800, height = 600, cell_w = 10, cell_h = 20 }
    local function snapshot()
      return clay.by_id(harness.snapshot_surface(surface, ctx))
    end
    local unmeasured = snapshot()
    assert.is_nil(unmeasured["test:mux:viewport"].scrollbar_id)
    surface.metrics["mux:viewport"] = { width = 400, height = 48 }
    surface:invalidate()
    local measured = snapshot()
    local viewport = measured["test:mux:viewport"]
    assert.is_true(viewport.scroll)
    assert.matches("^test:mux%-navigator:scrollbar:", viewport.scrollbar_id)
    assert.equals(0.2, viewport.scrollbar_thumb_size)
    assert.equals("test:mux-navigator:item:workspace:41", viewport.reveal)
    assert.equals(ui.resolve_theme("select").selection_bg, measured[viewport.reveal].bg)
    assert.matches("main· 8 panes", measured[viewport.reveal].label, 1, true)
    assert.matches("Tab 1: shell", measured["test:mux-navigator:item:tab:201"].label, 1, true)
    for i = 1, #panes do
      local id = "test:mux-navigator:item:pane:" .. i
      assert.is_true(measured[id].list_item)
      assert.matches(("Pane %d: pane %d/tmp/project"):format(i, i), measured[id].label, 1, true)
      assert.equals(unmeasured[id].label, measured[id].label)
    end
  end)
end)
