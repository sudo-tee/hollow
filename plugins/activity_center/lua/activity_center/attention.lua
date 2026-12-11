local hollow = require("hollow")
local ui = hollow.ui
local kit = ui.kit
local icons = kit.icons
-- Keep the original sheet name for existing topbar style overrides.
local styles = kit.stylesheet.define("topbar", {
  attention_button = {
    padding = { left = 4, right = 4 },
    radius = 4,
    hover = { bg = "tab_hover_bg" },
  },
})

local M = {}
local severity = { info = 1, success = 1, warn = 2, error = 3 }

function M.topbar_button()
  local style = styles(kit.bar_palette()).attention_button
  style.id = "attention-button"
  return ui.bar.custom({
    id = "attention-button",
    style = style,
    render = function()
      local summary = hollow.activity.summary()
      local pending = summary.count > 0
      local program_level
      if pending then
        for _, entry in ipairs(hollow.activity.list({ view = "inbox", activity_kind = "program" })) do
          if (severity[entry.level] or 0) > (severity[program_level] or 0) then
            program_level = entry.level
          end
        end
      end
      local selected_level = program_level or summary.level
      local level = pending and severity[selected_level] and selected_level or nil
      return ui.span(
        pending and (icons.bell .. " " .. summary.count) or icons.bell_outline,
        kit.program_status.attention_style(level)
      )
    end,
    on_click = function()
      ui.activity.open()
    end,
  })
end

return M
