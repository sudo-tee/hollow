local icons = require("hollow.ui.icons")

local M = {}

--- Default top-edge pane buttons, drawn with `hollow.ui.icons` glyphs.
--- Labels and shortcut hints come from the built-in button IDs.
---@return HollowPaneControlButton[]
function M.defaults()
  return {
    { action = "split_right", icon = icons.split_right },
    { action = "split_down", icon = icons.split_down },
    { action = "float", icon = icons.window_float },
    { action = "zoom", icon = icons.window_zoom, alternate_icon = icons.window_unzoom },
    { action = "minimize", icon = icons.window_minimize },
    { action = "close", icon = icons.window_close },
  }
end

return M
