local props = require("hollow.ui.components.props")
local shared = require("hollow.ui.shared")
local ui = _G.hollow.ui
local M = {}

function M.open(opts)
  local handle, answered
  local nav = ui.list_nav(2)
  local function answer(allow)
    answered = true
    local ok = opts.answer(allow)
    handle.close()
    opts.after_answer(allow, ok)
  end

  handle = ui.modal({
    title = opts.title,
    theme = shared.widget_theme("confirm"),
    width = 60,
    backdrop = true,
    render = function(theme, _, ctx)
      return ui.components.dialog({
        title = opts.title,
        body = opts.body(),
        actions = {
          {
            id = opts.deny_id,
            text = opts.deny_text,
            kind = "primary",
            on_click = function()
              answer(false)
            end,
          },
          {
            id = opts.allow_id,
            text = opts.allow_text,
            kind = "destructive",
            on_click = function()
              answer(true)
            end,
          },
        },
        selected = nav.index,
        action_padding = { x = props.cell_w(ctx), y = math.floor(props.cell_h(ctx) * 0.2) },
        theme = theme,
      })
    end,
    keys = ui.keys(nav, {
      enter = function()
        answer(nav.index == 2)
      end,
      escape = function()
        handle.close()
      end,
      _else = function()
        return true
      end,
    }),
    on_unmount = function()
      opts.on_unmount(answered)
    end,
  })
  return handle
end

return M
