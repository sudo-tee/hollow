local harness = require("tests.harness")

describe("command palette snapshot", function()
  it("preserves palette and hint nodes", function()
    local ui = harness.boot().hollow.ui
    ui.command_palette.open({
      entries = {
        {
          name = "open",
          display_name = "Open",
          desc = "Open item",
          category = "general",
          category_label = "General",
          chords = { "<C-o>" },
        },
        {
          name = "close",
          display_name = "Close",
          desc = "Close item",
          category = "general",
          category_label = "General",
          chords = {},
        },
      },
    })
    local surface = require("hollow.state").get().ui.overlay_stack[1]._layout_surface
    local nodes =
      harness.snapshot_surface(surface, { width = 800, height = 600, cell_w = 8, cell_h = 19 })
    harness.fixture("src/lua/tests/fixtures/palette_snapshot.json", nodes)
  end)
end)
