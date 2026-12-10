local activity = require("hollow.bundled.activity_center.activity_center.widget")
local attention = require("hollow.bundled.activity_center.activity_center.attention")
local hollow = require("hollow")
local M = {}

function M.setup()
  local ui = hollow.ui
  ui.topbar.register("right", "activity_center", function()
    return ui.kit.tooltip(attention.topbar_button(), {}, "Activity Center", "activity_center")
  end)
  ui.activity = activity
  ui.lua_repl.register_signature(
    activity.open,
    "fun(opts?: HollowUiActivityOptions): HollowUiModalHandle|nil"
  )

  hollow.action.register("activity_center", {
    run = function()
      ui.activity.open()
    end,
    desc = "Open activity inbox and running programs",
    category = "general",
  })
  hollow.action.register("notification_history", {
    run = function()
      ui.activity.open({ view = "history" })
    end,
    desc = "Open session notification and activity history",
    category = "general",
  })

  hollow.keymap.default("<leader>a", "activity_center", { desc = "activity center" })
  hollow.keymap.default("<C-S-.>", "activity_center", { desc = "activity center" })
  hollow.keymap.default("<leader>h", "notification_history", { desc = "notification history" })
end

return M
