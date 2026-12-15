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
end)
