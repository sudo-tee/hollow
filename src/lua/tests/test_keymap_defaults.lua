local harness = require("tests.harness")

describe("default keybindings", function()
  it("keeps copy mode and close tab on distinct keys", function()
    local env = harness.boot()
    dofile("conf/init.lua")
    local keymap = env.hollow.keymap
    keymap.apply_defaults()

    assert.equals("copy_mode", keymap.get("<C-S-x>"))
    assert.equals("close_tab", keymap.get("<leader>x"))
  end)

  it("reports aliases without changing priority or warning on user overrides", function()
    local hollow = harness.boot().hollow
    local keymap, messages = hollow.keymap, {}
    hollow.log = function(message)
      table.insert(messages, message)
    end

    keymap.set("<C-t>", "user_action")
    keymap.default("<C-t>", "new_tab")
    keymap.default("<C-S-x>", "close_tab")
    keymap.default("<C-S-X>", "copy_mode")
    keymap.default("<C-S-x>", "close_tab")
    keymap.default("<C-S-x>", "copy_mode_exit", { mode = "copy_mode" })
    keymap.default("<leader>g<CR>", "first")
    keymap.default("<leader>g<Return>", "second")
    keymap.default("gg", "top")
    keymap.default("gg", "other")
    keymap.apply_defaults()

    assert.are.equal("user_action", keymap.get("<C-t>"))
    assert.are.equal("close_tab", keymap.get("<C-S-X>"))
    assert.are.equal("copy_mode_exit", keymap.get("<C-S-x>", { mode = "copy_mode" }))
    assert.are.equal("first", keymap.get("<leader>g<Return>"))
    assert.are.equal("top", keymap.get("gg"))
    assert.are.equal(3, #messages)
    assert.is_truthy(messages[1]:find("close_tab", 1, true))
    assert.is_truthy(messages[1]:find("copy_mode", 1, true))
  end)
end)
