local harness = require("tests.harness")

describe("public UI kit", function()
  it("shares stable workspace colors", function()
    local ui = harness.boot().hollow.ui
    assert.same(ui.workspace_color("main"), ui.kit.workspace_color("main"))
    assert.same(ui.kit.workspace_color("main"), ui.kit.workspace_color("main"))
  end)

  it("uses the cell dimensions supplied by the layout", function()
    local ui = harness.boot().hollow.ui
    assert.same({ width = 10, height = 20 }, ui.kit.cell_size({ cell_w = 10, cell_h = 20 }))
  end)

  it("lets pickers extend mux refresh events without affecting other pickers", function()
    local kit = harness.boot().hollow.ui.kit
    local base = kit.mux_layout_events()
    local extended = kit.mux_layout_events("test:extra")
    assert.equals(#base + 1, #extended)
    assert.equals("test:extra", table.remove(extended))
    assert.same(base, extended)
    extended[1] = "test:override"
    assert.same(base, kit.mux_layout_events())
  end)
end)
