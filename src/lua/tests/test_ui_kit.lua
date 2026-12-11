package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

describe("public UI kit", function()
  it("exposes shared helpers and stable workspace colors", function()
    local ui = harness.boot().hollow.ui
    assert.is_table(ui.kit)
    for _, name in ipairs({
      "theme",
      "overlay_chrome",
      "bar_palette",
      "cell_size",
      "stylesheet",
      "hover",
      "highlight",
      "match",
      "printable_char",
      "tooltip",
    }) do
      assert.is_not_nil(ui.kit[name])
    end
    assert.is_table(ui.kit.icons)
    assert.same(ui.workspace_color("main"), ui.kit.workspace_color("main"))
    assert.same(ui.workspace_color("main"), ui.workspace_color("main"))
    assert.same({ width = 10, height = 20 }, ui.kit.cell_size({ cell_w = 10, cell_h = 20 }))
  end)
end)
