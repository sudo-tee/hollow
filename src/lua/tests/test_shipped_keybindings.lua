package.path = "src/lua/?.lua;src/lua/?/init.lua;src/lua/?.lua;" .. package.path
local harness = require("tests.harness")

describe("shipped keybindings", function()
  it("keeps copy mode and close tab on distinct keys", function()
    local env = harness.boot()
    dofile("conf/init.lua")
    local keymap = env.hollow.keymap
    keymap.apply_defaults()

    harness.assert_equal(keymap.get("<C-S-x>"), "copy_mode", "Ctrl+Shift+X must never close a tab")
    harness.assert_equal(keymap.get("<leader>x"), "close_tab", "leader x should close the tab")
  end)
end)
