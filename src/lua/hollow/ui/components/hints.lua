-- One row plus a description and a two-node key chip per hint ("Rename [Ctrl+r]").
-- Plain mode uses one column and one text node.
local c = require("hollow.ui.components")
local common = require("hollow.ui.recipes.common")
local keycap = require("hollow.ui.keycap")
local props = require("hollow.ui.components.props")
local shared = require("hollow.ui.shared")

return function(value)
  local opts, list = props.split(value)
  local separator = opts.separator == nil and "   " or opts.separator
  local function paint(style)
    return opts.theme and shared.resolve_tokens(style, opts.theme) or style
  end
  local function description(hint)
    return keycap.description(hint[2])
  end
  if opts.plain then
    local parts = c.each(list, function(hint)
      return description(hint) .. " " .. keycap.label(hint[1])
    end)
    local text = table.concat(parts, separator)
    if opts.trailing_separator and #parts > 0 then
      text = text .. separator
    end
    opts.style = opts.style and paint(opts.style)
    return c.column({ c.text(text, paint(opts.description_style), { wrap = "none" }) }, opts)
  end
  local description_style = paint(opts.description_style or common.muted)
  local separated = opts.separator_style ~= nil
  local children = c.each(list, function(hint, index)
    local prefix = index > 1 and not separated and separator or ""
    return {
      c.when(index > 1 and separated, function()
        return c.text(separator, paint(opts.separator_style), { wrap = "none" })
      end),
      c.text(prefix .. description(hint) .. " ", description_style, { wrap = "none" }),
      c.kbd({ key = hint[1], theme = opts.theme, style = opts.key_style }),
    }
  end)
  children[#children + 1] = c.when(opts.trailing_separator and #list > 0, function()
    return c.text(separator, description_style, { wrap = "none" })
  end)
  opts.style = opts.style and paint(opts.style)
  return c.row(children, opts)
end
