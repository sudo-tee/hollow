--- Text input dialog built on the builder API.
---
--- Usage:
--- ```lua
--- hollow.ui.input.open({
---   prompt = "Enter name:",
---   default = "world",
---   on_confirm = function(value)
---     print("hello " .. value)
---   end,
--- })
--- ```
local props = require("hollow.ui.components.props")
local shared = require("hollow.ui.shared")
---@type HollowUi
local ui = _G.hollow.ui

ui.input = ui.input or {}

---@param opts HollowUiInputOptions|nil
function ui.input.open(opts)
  opts = opts or {}

  local base_theme = shared.widget_theme("input", opts.theme)

  local input = ui.text_input({
    initial = opts.default,
  })

  ---@type HollowUiModalHandle
  local m

  local function confirm()
    m.close()
    ui.fire(opts.on_confirm, input.value)
  end

  local function cancel()
    m.close()
    ui.fire(opts.on_cancel)
  end

  local actions = opts.confirm_label
    and {
      { id = "input:cancel", text = "Cancel", on_click = cancel },
      { id = "input:confirm", text = opts.confirm_label, kind = "primary", on_click = confirm },
    }
  local backdrop = opts.backdrop
  if backdrop == nil then
    backdrop = base_theme.backdrop
  end

  m = ui.modal({
    title = opts.prompt or "Text input",
    theme = base_theme,
    render = function(theme, _, ctx)
      local focused = not actions or ctx.focus_id == nil or ctx.focus_id == "input"
      return require("hollow.ui.components.dialog")({
        title = opts.prompt,
        body = require("hollow.ui.components.input")({
          behavior = input,
          theme = theme,
          focused = focused,
          placeholder = opts.placeholder,
          padding = actions and { x = props.cell_w(ctx), y = math.floor(props.cell_h(ctx) * 0.35) }
            or nil,
          style = actions and {
            border = focused and theme.panel_border or theme.divider,
            radius = theme.radius,
          } or nil,
        }),
        actions = actions or nil,
        theme = theme,
        ctx = ctx,
      })
    end,
    width = opts.width or (actions and 44 or nil),
    height = opts.height,
    chrome = opts.chrome,
    align = opts.align or "center",
    backdrop = backdrop,
    theme_backdrop = opts.backdrop == nil,
    keys = ui.keys(input, {
      enter = confirm,
      escape = cancel,
    }),
  })
end

function ui.input.close()
  ui.overlay.pop()
end
