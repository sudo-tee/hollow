local shared = require("hollow.ui.shared")
local M = {}
local resolver

function M.get(name)
  return shared.workspace_colors(name, resolver)
end

-- The legacy workspace configuration forwards its color hook here.
function M.set(callback)
  resolver = callback
end

return M
