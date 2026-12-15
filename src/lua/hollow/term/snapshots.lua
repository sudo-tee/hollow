local tags = require("hollow.term.tags")

local M = {}

local function by_id(items, id)
  for _, item in ipairs(items) do
    if item.id == id then
      return item
    end
  end
  return nil
end

function M.domain_snapshot(ctx, name)
  if type(name) ~= "string" or name == "" then
    return nil
  end

  local hollow = ctx.hollow
  local host_api = ctx.host_api
  local default_domain = hollow.config.get("default_domain")
  local current_pane_id = host_api.current_pane_id and host_api.current_pane_id() or nil
  local current_name = current_pane_id ~= nil
      and host_api.get_pane_domain
      and host_api.get_pane_domain(current_pane_id)
    or nil
  local domains = hollow.config.get("domains")
  local configured = type(domains) == "table" and domains[name] or nil

  if type(configured) == "string" then
    configured = { shell = configured }
  elseif type(configured) ~= "table" then
    configured = nil
  end

  local snapshot = {
    name = name,
    is_active = name == current_name,
    is_default = name == default_domain,
  }

  if configured ~= nil then
    for key, value in pairs(configured) do
      snapshot[key] = value
    end
  end

  return snapshot
end

function M.pane_snapshot(ctx, pane_id)
  if pane_id == nil then
    return nil
  end
  local host_api = ctx.host_api
  if not host_api.pane_exists(pane_id) then
    ctx.command_states[pane_id] = nil
    return nil
  end

  local content = host_api.get_pane_content and host_api.get_pane_content(pane_id) or {}
  local pid = host_api.get_pane_pid(pane_id)
  local command_state = ctx.command_states[pane_id]
  if command_state ~= nil and command_state.pid ~= pid then
    command_state = nil
    ctx.command_states[pane_id] = nil
  end
  local running = command_state and command_state.running or nil
  local running_snapshot = running
      and {
        command = running.command,
        ms = math.max(0, ctx.now_ms() - running.started_at_ms),
      }
    or nil
  local last = command_state and command_state.last or nil

  return {
    id = pane_id,
    kind = content.kind or "terminal",
    module = content.module,
    args = content.args,
    floating_bounds = content.floating_bounds,
    is_hidden = content.is_hidden == true,
    is_minimized = content.is_minimized == true,
    edge = content.edge,
    dock = content.dock,
    pid = pid,
    domain = host_api.get_pane_domain and host_api.get_pane_domain(pane_id) or nil,
    direction = host_api.get_pane_split_direction and host_api.get_pane_split_direction(pane_id)
      or nil,
    split_ratio = host_api.get_pane_split_ratio and host_api.get_pane_split_ratio(pane_id) or nil,
    active_screen = host_api.get_pane_active_screen and host_api.get_pane_active_screen(pane_id)
      or "primary",
    cwd = host_api.get_pane_cwd(pane_id),
    resume = content.resume,
    title = host_api.get_pane_title(pane_id),
    program_status = host_api.get_pane_program_status and host_api.get_pane_program_status(pane_id)
      or {},
    foreground_process = host_api.get_pane_foreground_process
        and host_api.get_pane_foreground_process(pane_id)
      or nil,
    busy = running ~= nil,
    at_prompt = command_state ~= nil and command_state.at_prompt == true,
    running = running_snapshot,
    last = last and {
      command = last.command,
      status = last.status,
      took_ms = last.took_ms,
    } or nil,
    tags = tags.snapshot_tags(ctx, pane_id),
    is_focused = host_api.pane_is_focused(pane_id),
    is_floating = host_api.pane_is_floating and host_api.pane_is_floating(pane_id) or false,
    is_maximized = host_api.pane_is_maximized and host_api.pane_is_maximized(pane_id) or false,
    has_bell = host_api.pane_has_bell and host_api.pane_has_bell(pane_id) or false,
    frame = {
      x = host_api.get_pane_x and host_api.get_pane_x(pane_id) or 0,
      y = host_api.get_pane_y and host_api.get_pane_y(pane_id) or 0,
      width = host_api.get_pane_width(pane_id),
      height = host_api.get_pane_height(pane_id),
    },
    size = {
      rows = host_api.get_pane_rows(pane_id),
      cols = host_api.get_pane_cols(pane_id),
      width = host_api.get_pane_width(pane_id),
      height = host_api.get_pane_height(pane_id),
    },
  }
end

function M.workspace_snapshot(ctx, index)
  local host_api = ctx.host_api
  local count = host_api.get_workspace_count and host_api.get_workspace_count() or 0
  if type(index) ~= "number" or index < 0 or index >= count then
    return nil
  end
  -- Inactive workspaces must not inherit the focused workspace's domain.
  local is_active = index
    == (host_api.get_active_workspace_index and host_api.get_active_workspace_index() or 0)
  local tab_id = host_api.get_workspace_tab_id_at(index, 0)
  if is_active then
    tab_id = host_api.current_tab_id()
  end
  local pane = tab_id and M.pane_snapshot(ctx, host_api.get_tab_active_pane_id(tab_id)) or nil
  return {
    id = host_api.get_workspace_id and host_api.get_workspace_id(index) or (index + 1),
    index = index + 1,
    name = host_api.get_workspace_name and host_api.get_workspace_name(index)
      or ("ws " .. tostring(index + 1)),
    domain = pane and pane.domain or nil,
    session_id = host_api.get_workspace_session_id and host_api.get_workspace_session_id(index)
      or nil,
    session_host = host_api.get_workspace_session_host and host_api.get_workspace_session_host(
      index
    ) or nil,
    session_state = host_api.get_workspace_session_state and host_api.get_workspace_session_state(
      index
    ) or nil,
    is_active = is_active,
  }
end

function M.tab_snapshot(ctx, tab_id, index)
  if tab_id == nil then
    return nil
  end
  local host_api = ctx.host_api
  local panes = {}
  local pane_count = host_api.get_tab_pane_count(tab_id) or 0
  for i = 0, pane_count - 1 do
    local pane = M.pane_snapshot(ctx, host_api.get_tab_pane_id_at(tab_id, i))
    if pane ~= nil then
      panes[#panes + 1] = pane
    end
  end
  local pane = M.pane_snapshot(ctx, host_api.get_tab_active_pane_id(tab_id))
  return {
    id = tab_id,
    title = pane and pane.title or "",
    index = index + 1,
    is_active = tab_id == host_api.current_tab_id(),
    panes = panes,
    pane = pane,
  }
end

function M.setup(ctx)
  local hollow = ctx.hollow
  local host_api = ctx.host_api
  local term = hollow.term

  function term.current_tab()
    local tab_id = host_api.current_tab_id()
    if tab_id == nil then
      return nil
    end
    local index = host_api.get_tab_index_by_id(tab_id)
    if index == nil then
      return nil
    end
    return M.tab_snapshot(ctx, tab_id, index)
  end

  function term.current_pane()
    local pane_id = host_api.current_pane_id()
    return M.pane_snapshot(ctx, pane_id)
  end

  function term.pane_by_id(id)
    if type(id) ~= "number" then
      error("hollow.term.pane_by_id(id) expects a pane id")
    end
    return M.pane_snapshot(ctx, id)
  end

  function term.tabs()
    local tabs = {}
    local count = host_api.get_tab_count()
    for i = 0, count - 1 do
      local tab_id = host_api.get_tab_id_at(i)
      if tab_id ~= nil then
        tabs[#tabs + 1] = M.tab_snapshot(ctx, tab_id, i)
      end
    end
    return tabs
  end

  function term.workspaces()
    local workspaces = {}
    local count = host_api.get_workspace_count and host_api.get_workspace_count() or 0
    for i = 0, count - 1 do
      local ws = M.workspace_snapshot(ctx, i)
      if ws ~= nil then
        workspaces[#workspaces + 1] = ws
      end
    end
    return workspaces
  end

  -- Lookups must respect list providers replaced by config or plugins.
  local native_tabs, native_workspaces = term.tabs, term.workspaces

  --- Workspaces with their tabs and workspace-scoped `docks`; global docks
  --- are listed by `hollow.term.docks()`.
  function term.mux_tree()
    local workspaces = {}
    local docks = term.docks()
    local workspace_count = host_api.get_workspace_count()
    for workspace_index = 0, workspace_count - 1 do
      local workspace = M.workspace_snapshot(ctx, workspace_index)
      workspace.tabs = {}
      workspace.docks = {}
      for _, pane in ipairs(docks) do
        if pane.dock.scope == "workspace" and pane.dock.workspace_id == workspace.id then
          workspace.docks[#workspace.docks + 1] = pane
        end
      end
      local tab_count = host_api.get_workspace_tab_count(workspace_index)
      for tab_index = 0, tab_count - 1 do
        local tab_id = host_api.get_workspace_tab_id_at(workspace_index, tab_index)
        if tab_id ~= nil then
          workspace.tabs[#workspace.tabs + 1] = M.tab_snapshot(ctx, tab_id, tab_index)
        end
      end
      workspaces[#workspaces + 1] = workspace
    end
    return workspaces
  end

  function term.current_workspace()
    local index = host_api.get_active_workspace_index and host_api.get_active_workspace_index() or 0
    return M.workspace_snapshot(ctx, index)
  end

  function term.workspace_by_id(id)
    if type(id) ~= "number" then
      error("hollow.term.workspace_by_id(id) expects a workspace id")
    end
    if term.workspaces ~= native_workspaces then
      return by_id(term.workspaces(), id)
    end
    local count = host_api.get_workspace_count and host_api.get_workspace_count() or 0
    for i = 0, count - 1 do
      local candidate = host_api.get_workspace_id and host_api.get_workspace_id(i) or (i + 1)
      if candidate == id then
        return M.workspace_snapshot(ctx, i)
      end
    end
    return nil
  end

  function term.tab_by_id(id)
    if term.tabs ~= native_tabs or not host_api.get_tab_index_by_id then
      return by_id(term.tabs(), id)
    end
    if type(id) ~= "number" or id < 0 or id % 1 ~= 0 then
      return nil
    end
    local index = host_api.get_tab_index_by_id(id)
    if index == nil then
      return nil
    end
    return M.tab_snapshot(ctx, id, index)
  end

  function term.current_domain()
    local pane_id = host_api.current_pane_id and host_api.current_pane_id() or nil
    if pane_id == nil or host_api.get_pane_domain == nil then
      return nil
    end
    return M.domain_snapshot(ctx, host_api.get_pane_domain(pane_id))
  end

  --- Snapshots of every docked pane (global docks first); each has a `dock` field.
  function term.docks()
    local result = {}
    local count = host_api.get_dock_pane_count and host_api.get_dock_pane_count() or 0
    for index = 0, count - 1 do
      local snapshot = M.pane_snapshot(ctx, host_api.get_dock_pane_id_at(index))
      if snapshot ~= nil then
        result[#result + 1] = snapshot
      end
    end
    return result
  end

  return {
    domain_snapshot = function(name)
      return M.domain_snapshot(ctx, name)
    end,
    pane_snapshot = function(pane_id)
      return M.pane_snapshot(ctx, pane_id)
    end,
    workspace_snapshot = function(index)
      if term.workspaces ~= native_workspaces then
        return term.workspaces()[index + 1]
      end
      return M.workspace_snapshot(ctx, index)
    end,
    tab_snapshot = function(tab_id, index)
      return M.tab_snapshot(ctx, tab_id, index)
    end,
  }
end

return M
