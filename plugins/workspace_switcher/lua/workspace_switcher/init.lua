local hollow = require("hollow")
local widget = require("hollow.bundled.workspace_switcher.workspace_switcher.widget")
local M = {}

function M.setup(opts)
  local ui = hollow.ui
  ui.workspace.register(widget, opts)

  hollow.action.register("workspace_switcher", {
    run = function()
      ui.workspace.open_switcher()
    end,
    desc = "Open workspace switcher",
    category = "workspace",
  })
  hollow.action.register("create_workspace", {
    run = function()
      ui.workspace.create()
    end,
    desc = "Create workspace from prompt",
    category = "workspace",
  })
  hollow.action.register("rename_workspace", {
    run = function(workspace)
      ui.workspace.rename(workspace)
    end,
    desc = "Rename current workspace",
    category = "workspace",
  })
  hollow.action.register("close_workspace", {
    run = function(workspace)
      ui.workspace.close(workspace)
    end,
    desc = "Close current workspace",
    category = "workspace",
  })
  hollow.keymap.default("<C-S-p>", "workspace_switcher")
end

return M
