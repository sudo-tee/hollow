local M = {}

function M.setup(hollow, host)
  -- IDs survive renames and reordering. Never keep snapshots or session handles.
  local recent = {}
  local limit = 32

  local function remember()
    -- workspace:changed also fires for renames of inactive workspaces.
    local index = host.get_active_workspace_index()
    if not index or index < 0 or index >= host.get_workspace_count() then
      return
    end
    local id = host.get_workspace_id(index)
    if not id or recent[1] == id then
      return
    end
    for i, previous in ipairs(recent) do
      if previous == id then
        table.remove(recent, i)
        break
      end
    end
    table.insert(recent, 1, id)
    recent[limit + 1] = nil
  end

  hollow.events.on("gui:ready", remember)
  hollow.events.on("config:reloaded", remember)
  hollow.events.on("workspace:changed", remember)

  hollow.action.register("last_workspace", {
    category = "workspace",
    desc = "Switch to last used workspace",
    run = function()
      remember()
      if #recent < 2 then
        return
      end
      local open = {}
      for index = 0, host.get_workspace_count() - 1 do
        local id = host.get_workspace_id(index)
        if id then
          open[id] = index
        end
      end
      while recent[2] do
        local target = open[recent[2]]
        if target then
          host.switch_workspace(target)
          return
        end
        table.remove(recent, 2)
      end
    end,
  })
end

return M
