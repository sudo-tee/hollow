local builtins = require("hollow.actions.builtins")
local registry = require("hollow.actions.registry")
local workspace_moves = require("hollow.actions.workspace_moves")

local M = {}

M.workspace_move_destinations = workspace_moves.workspace_move_destinations

function M.setup(hollow, host_api)
  local register = registry.setup(hollow)
  builtins.setup(hollow, host_api, register)
  workspace_moves.setup(hollow, host_api, register)
end

return M
