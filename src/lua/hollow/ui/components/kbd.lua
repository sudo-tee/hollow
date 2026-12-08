-- Two nodes: painted container and readable key text such as "Ctrl+r".
local chip = require("hollow.ui.components.chip")
local keycap = require("hollow.ui.keycap")
local props = require("hollow.ui.components.props")
local recipe = require("hollow.ui.recipes.kbd")

return function(value)
  local p = props.text(value, "key")
  return chip(recipe, p, keycap.label(p.key or ""))
end
