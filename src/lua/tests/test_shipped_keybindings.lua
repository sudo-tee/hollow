local harness = require("tests.harness")

describe("shipped keybindings", function()
  it("keeps copy mode and close tab on distinct keys", function()
    local env = harness.boot()
    dofile("conf/init.lua")
    local keymap = env.hollow.keymap
    keymap.apply_defaults()

    assert.equals("copy_mode", keymap.get("<C-S-x>"), "Ctrl+Shift+X must never close a tab")
    assert.equals("close_tab", keymap.get("<leader>x"), "leader x should close the tab")
  end)
end)
