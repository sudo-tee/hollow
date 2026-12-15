local M = {}

function M.attach(ctx)
  local host_api = ctx.host_api
  local recorded = ctx.recorded
  local panes = ctx.panes
  local tabs = ctx.tabs
  local workspaces = ctx.workspaces
  local dock_order = ctx.dock_order
  local host_tags = ctx.host_tags
  local next_pane_id = 102

  local function current_active_pane_id()
    return tabs[1] and tabs[1].active_pane_id or 101
  end

  function host_api.pane_exists(pane_id)
    return panes[pane_id] ~= nil
  end

  function host_api.get_pane_pid(pane_id)
    return panes[pane_id].pid
  end

  function host_api.get_pane_domain(pane_id)
    return panes[pane_id].domain
  end

  function host_api.get_pane_tags(pane_id)
    local copy = {}
    for i, tag in ipairs(host_tags[pane_id] or {}) do
      copy[i] = tag
    end
    return copy
  end

  function host_api.set_pane_tags(pane_id, tags)
    if panes[pane_id] == nil then
      return false
    end
    local copy = {}
    for i, tag in ipairs(tags) do
      copy[i] = tag
    end
    host_tags[pane_id] = #copy > 0 and copy or nil
    return true
  end

  function host_api.get_pane_split_direction(pane_id)
    return panes[pane_id].split_direction
  end

  function host_api.get_pane_split_ratio(pane_id)
    return panes[pane_id].split_ratio
  end

  function host_api.get_pane_cwd(pane_id)
    return panes[pane_id].cwd
  end

  function host_api.get_pane_text(pane_id)
    return panes[pane_id].text
  end

  function host_api.get_pane_title(pane_id)
    return panes[pane_id].title
  end

  function host_api.get_pane_foreground_process(pane_id)
    return panes[pane_id].foreground_process or ""
  end

  function host_api.pane_is_focused(pane_id)
    return panes[pane_id].is_focused
  end

  function host_api.pane_is_floating(pane_id)
    return panes[pane_id].is_floating
  end

  function host_api.pane_is_maximized(pane_id)
    return panes[pane_id].is_maximized
  end

  function host_api.get_pane_content(pane_id)
    local pane = panes[pane_id]
    if not pane then
      return nil
    end
    return {
      kind = "terminal",
      is_hidden = pane.is_hidden == true,
      is_minimized = pane.is_minimized == true,
      floating_bounds = pane.floating_bounds,
      dock = pane.dock,
    }
  end

  function host_api.dock_pane(pane_id, edge, scope, ratio)
    recorded.dock_pane = { id = pane_id, edge = edge, scope = scope, ratio = ratio }
    local pane = panes[pane_id]
    if pane == nil then
      return
    end
    if pane.dock == nil then
      dock_order[#dock_order + 1] = pane_id
      -- Like the native mux, a docked pane leaves its tab.
      for _, tab in ipairs(tabs) do
        for index, id in ipairs(tab.pane_ids) do
          if id == pane_id then
            table.remove(tab.pane_ids, index)
            break
          end
        end
      end
    end
    pane.dock = {
      edge = edge,
      scope = scope,
      workspace_id = scope == "workspace" and workspaces[1].id or nil,
      ratio = ratio,
    }
  end

  function host_api.move_pane_to_tab(pane_id, tab_id, direction, ratio)
    recorded.move_pane_to_tab = {
      pane_id = pane_id,
      tab_id = tab_id,
      direction = direction,
      ratio = ratio,
    }
    return true
  end

  function host_api.undock_pane(pane_id)
    recorded.undock_pane = pane_id
    if panes[pane_id] == nil or panes[pane_id].dock == nil then
      return
    end
    panes[pane_id].dock = nil
    local current = host_api.current_tab_id()
    for _, tab in ipairs(tabs) do
      if tab.id == current then
        tab.pane_ids[#tab.pane_ids + 1] = pane_id
      end
    end
    for index, id in ipairs(dock_order) do
      if id == pane_id then
        table.remove(dock_order, index)
        break
      end
    end
  end

  function host_api.get_dock_pane_count()
    return #dock_order
  end

  function host_api.get_dock_pane_id_at(index)
    return dock_order[index + 1]
  end

  function host_api.set_pane_visible(pane_id, visible)
    recorded.set_pane_visible = { id = pane_id, visible = visible }
    if panes[pane_id] ~= nil then
      panes[pane_id].is_hidden = not visible
    end
  end

  function host_api.set_pane_minimized(pane_id, minimized)
    recorded.set_pane_minimized = { id = pane_id, minimized = minimized }
    if panes[pane_id] and panes[pane_id].is_floating then
      panes[pane_id].is_minimized = minimized
      if minimized then
        panes[pane_id].is_focused = false
      end
    end
  end

  function host_api.pane_has_bell(pane_id)
    return panes[pane_id].has_bell or false
  end

  function host_api.set_pane_bell(pane_id, value)
    panes[pane_id].has_bell = value == true
  end

  function host_api.get_pane_x(pane_id)
    return panes[pane_id].x
  end

  function host_api.get_pane_y(pane_id)
    return panes[pane_id].y
  end

  function host_api.get_pane_width(pane_id)
    return panes[pane_id].width
  end

  function host_api.get_pane_height(pane_id)
    return panes[pane_id].height
  end

  function host_api.get_pane_rows(pane_id)
    return panes[pane_id].rows
  end

  function host_api.get_pane_cols(pane_id)
    return panes[pane_id].cols
  end

  function host_api.current_pane_id()
    return current_active_pane_id()
  end

  function host_api.get_tab_count()
    return #tabs
  end

  function host_api.get_tab_id_at(index)
    return tabs[index + 1] and tabs[index + 1].id or nil
  end

  function host_api.get_tab_index_by_id(tab_id)
    for index, tab in ipairs(tabs) do
      if tab.id == tab_id then
        return index - 1
      end
    end
    return nil
  end

  function host_api.get_tab_pane_count(tab_id)
    for _, tab in ipairs(tabs) do
      if tab.id == tab_id then
        return #tab.pane_ids
      end
    end
    return 0
  end

  function host_api.get_tab_pane_id_at(tab_id, index)
    for _, tab in ipairs(tabs) do
      if tab.id == tab_id then
        return tab.pane_ids[index + 1]
      end
    end
    return nil
  end

  function host_api.get_tab_active_pane_id(tab_id)
    for _, tab in ipairs(tabs) do
      if tab.id == tab_id then
        return tab.active_pane_id
      end
    end
    return nil
  end

  function host_api.current_tab_id()
    return tabs[1].id
  end

  function host_api.get_workspace_count()
    return #workspaces
  end

  function host_api.get_workspace_tab_count(workspace_index)
    if workspaces[workspace_index + 1] == nil then
      return 0
    end
    return #tabs
  end

  function host_api.get_workspace_tab_id_at(workspace_index, tab_index)
    if workspaces[workspace_index + 1] == nil then
      return nil
    end
    return tabs[tab_index + 1] and tabs[tab_index + 1].id or nil
  end

  function host_api.get_workspace_name(index)
    return workspaces[index + 1] and workspaces[index + 1].name or nil
  end

  function host_api.get_workspace_id(index)
    return workspaces[index + 1] and workspaces[index + 1].id or nil
  end

  function host_api.get_active_workspace_index()
    return 0
  end

  function host_api.set_workspace_name(name, workspace_id)
    local workspace
    if workspace_id ~= nil then
      for _, candidate in ipairs(workspaces) do
        if candidate.id == workspace_id then
          workspace = candidate
          break
        end
      end
    else
      workspace = workspaces[(host_api.get_active_workspace_index() or 0) + 1]
    end
    if workspace then
      workspace.name = name
    end
    recorded.set_workspace_name = { name = name, workspace_id = workspace_id }
  end

  function host_api.new_workspace(_opts)
    recorded.new_workspace = _opts
    if _opts ~= nil and type(_opts.on_complete) == "function" then
      _opts.on_complete({ success = true, workspace_index = 1 })
    end
    return nil
  end

  function host_api.close_workspace(index)
    recorded.close_workspace = index
    return nil
  end

  function host_api.next_workspace()
    return nil
  end

  function host_api.prev_workspace()
    return nil
  end

  function host_api.switch_workspace(_index)
    return nil
  end

  function host_api.new_tab(_opts)
    recorded.new_tab_calls = recorded.new_tab_calls + 1
    recorded.new_tab = _opts
    if _opts ~= nil and type(_opts.on_complete) == "function" then
      _opts.on_complete({ success = true, tab_id = 201 })
    end
  end

  function host_api.close_tab()
    return nil
  end

  function host_api.close_pane()
    recorded.close_pane = "active"
    return nil
  end

  function host_api.close_pane_by_id(pane_id)
    recorded.close_pane = pane_id
    return panes[pane_id] ~= nil
  end

  function host_api.respawn_pane(pane_id)
    recorded.respawn_pane = pane_id or "active"
    return true
  end

  function host_api.next_tab()
    return nil
  end

  function host_api.prev_tab()
    return nil
  end

  function host_api.set_tab_title(title)
    recorded.set_tab_title = title
    panes[101].title = title
  end

  function host_api.set_tab_title_by_id(tab_id, title)
    recorded.set_tab_title_by_id = { tab_id = tab_id, title = title }
    if tab_id ~= 201 then
      return false
    end
    panes[101].title = title
    return true
  end

  function host_api.set_pane_foreground_process(pane_id, process)
    recorded.set_pane_foreground_process = { pane_id = pane_id, process = process }
    if panes[pane_id] ~= nil then
      panes[pane_id].foreground_process = process
    end
  end

  function host_api.split_pane(_opts)
    recorded.split_pane = _opts
    recorded.split_pane_calls = recorded.split_pane_calls or {}
    recorded.split_pane_calls[#recorded.split_pane_calls + 1] = _opts

    local pane_id = next_pane_id
    next_pane_id = next_pane_id + 1
    local active_pane_id = current_active_pane_id()
    local active_pane = panes[active_pane_id] or panes[101]
    panes[pane_id] = {
      pid = 4242 + pane_id,
      domain = _opts.domain or active_pane.domain,
      cwd = _opts.cwd or active_pane.cwd,
      text = "",
      tags = {},
      title = "shell",
      is_focused = true,
      is_floating = _opts.floating == true,
      is_maximized = _opts.fullscreen == true,
      x = active_pane.x,
      y = active_pane.y,
      width = active_pane.width,
      height = active_pane.height,
      rows = active_pane.rows,
      cols = active_pane.cols,
      foreground_process = _opts.command,
      floating_bounds = _opts.floating
          and { x = _opts.x, y = _opts.y, width = _opts.width, height = _opts.height }
        or nil,
      split_direction = _opts.direction or "vertical",
      split_ratio = _opts.ratio or 0.5,
    }

    tabs[1].pane_ids[#tabs[1].pane_ids + 1] = pane_id
    tabs[1].active_pane_id = pane_id
    if panes[active_pane_id] ~= nil then
      panes[active_pane_id].is_focused = false
    end
    panes[pane_id].is_focused = true
    if _opts.dock ~= nil then
      host_api.dock_pane(pane_id, _opts.edge, _opts.dock, _opts.ratio or 0.5)
    end

    if type(_opts.on_complete) == "function" then
      _opts.on_complete({ success = true, pane_id = pane_id })
    end
    return nil
  end

  function host_api.set_workspace_default_cwd(cwd)
    recorded.workspace_default_cwd = cwd
  end

  function host_api.focus_pane(_direction)
    recorded.focus_pane = _direction
    return nil
  end

  function host_api.focus_pane_by_id(pane_id)
    recorded.focus_pane_by_id = pane_id
    if panes[pane_id] == nil then
      return false
    end
    for _, pane in pairs(panes) do
      pane.is_focused = false
    end
    tabs[1].active_pane_id = pane_id
    panes[pane_id].is_focused = true
    return true
  end

  function host_api.toggle_pane_maximized(_pane_id, _show_background)
    return nil
  end

  function host_api.set_pane_floating(pane_id, floating)
    if panes[pane_id] then
      panes[pane_id].is_floating = floating
    end
  end

  function host_api.set_floating_pane_bounds(pane_id, x, y, width, height)
    if panes[pane_id] then
      panes[pane_id].floating_bounds = { x = x, y = y, width = width, height = height }
    end
  end

  function host_api.move_pane(pane_id, direction, amount)
    recorded.move_pane = {
      pane_id = pane_id,
      direction = direction,
      amount = amount,
    }
  end

  function host_api.resize_pane(_axis, _amount)
    recorded.resize_pane = { axis = _axis, amount = _amount }
    return nil
  end

  function host_api.switch_tab_by_id(tab_id)
    recorded.switch_tab_by_id = tab_id
    return true
  end

  function host_api.close_tab_by_id(tab_id)
    recorded.close_tab_by_id = tab_id
    return true
  end

  function host_api.send_text(text)
    recorded.send_text[#recorded.send_text + 1] = text
    return true
  end

  function host_api.send_text_to_pane(pane_id, text)
    if panes[pane_id] == nil then
      return false
    end
    recorded.send_text[#recorded.send_text + 1] = text
    return true
  end

  function host_api.bell_pane(pane_id)
    if panes[pane_id] == nil then
      return false
    end
    recorded.bell = pane_id
    return true
  end
end

return M
