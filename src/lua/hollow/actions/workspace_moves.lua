local M = {}

function M.is_persistent_workspace(workspace)
  return workspace.session_id ~= nil or workspace.session_state ~= nil
end

function M.supports_workspace_move(source, target, kind)
  if not M.is_persistent_workspace(source) and not M.is_persistent_workspace(target) then
    return true
  end
  return kind == "tab"
    and M.is_persistent_workspace(source)
    and M.is_persistent_workspace(target)
    and source.session_state == "attached"
    and target.session_state == "attached"
    and source.domain ~= nil
    and source.domain ~= ""
    and source.domain == target.domain
    and source.session_host ~= nil
    and source.session_host ~= ""
    and source.session_host == target.session_host
end

function M.workspace_move_destinations(hollow, source, kind)
  local destinations = {}
  if source then
    for _, workspace in ipairs(hollow.term.workspaces()) do
      if workspace.id ~= source.id and M.supports_workspace_move(source, workspace, kind) then
        destinations[workspace.id] = true
      end
    end
  end
  return destinations
end

local function action_tab(hollow, opts)
  if type(opts) == "table" and opts.tab_id ~= nil then
    return hollow.term.tab_by_id(opts.tab_id), true
  end
  return hollow.term.current_tab()
end

local function pane_for_move(hollow, pane_id)
  if pane_id ~= nil then
    return hollow.term.pane_by_id(pane_id)
  end
  return hollow.term.current_pane()
end

local function pane_still_in_tab(hollow, pane_id, tab_id)
  local tab = hollow.term.tab_by_id(tab_id)
  for _, pane in ipairs(tab and tab.panes or {}) do
    if pane.id == pane_id then
      return true
    end
  end
  return false
end

local function pick_workspace_for_move(hollow, kind, fn, always_prompt)
  local palette = hollow.ui.command_palette
  local source = hollow.term.current_workspace()
  if not source then
    return
  end
  local restriction = kind == "tab"
      and "Persistent tab moves require attached sessions on the same domain and host."
    or "Moving a single pane to or from a persistent workspace is not supported; move its tab instead."
  if M.is_persistent_workspace(source) and not M.supports_workspace_move(source, source, kind) then
    hollow.ui.notify.warn(restriction)
    return
  end
  local destinations = M.workspace_move_destinations(hollow, source, kind)
  local entries = {}
  for _, entry in ipairs(palette.build_workspace_entries()) do
    if destinations[entry.workspace_id] then
      entries[#entries + 1] = entry
    end
  end
  local function move(item)
    if not item then
      return
    end
    -- Picker entries are snapshots; resolve IDs again before queueing a move.
    local current_source = hollow.term.workspace_by_id(source.id)
    local target = hollow.term.workspace_by_id(item.workspace_id)
    if not current_source or not target or target.id == source.id then
      hollow.ui.notify.warn(
        "Workspace move canceled: the source or destination is no longer available."
      )
      return
    end
    if not M.supports_workspace_move(current_source, target, kind) then
      hollow.ui.notify.warn(restriction)
      return
    end
    if not fn(target.index) then
      hollow.ui.notify.error("Could not queue the workspace move.")
    end
  end
  if #entries == 0 then
    hollow.ui.notify.warn("No compatible destination workspace is available. " .. restriction)
    return
  end
  if #entries == 1 and not always_prompt then
    move(entries[1])
    return
  end
  palette.open({
    prompt = "Target workspace",
    entries = entries,
    on_confirm = move,
  })
end

local function pick_domain_and_run(hollow, fn)
  local palette = hollow.ui.command_palette
  local entries = palette.build_domain_entries()
  if #entries == 0 then
    fn(nil)
    return
  end
  if #entries == 1 then
    fn(entries[1])
    return
  end
  palette.open({
    prompt = "Target domain",
    entries = entries,
    on_confirm = function(item)
      if item and item.domain_name then
        fn(item)
      end
    end,
  })
end

local function persistent_domain(hollow, domain)
  local domains = hollow.config.get("domains")
  local config = type(domains) == "table" and domains[domain] or nil
  return type(config) == "table" and config.persist == true
end

local function free_global_edge(hollow, preferred)
  local taken = {}
  for _, pane in ipairs(hollow.term.docks()) do
    if pane.dock and pane.dock.scope == "global" then
      taken[pane.dock.edge] = true
    end
  end
  for _, edge in ipairs({ preferred, "right", "bottom", "left", "top" }) do
    if not taken[edge] then
      return edge
    end
  end
end

--- Run `open` when `domain` can join the current workspace. Otherwise offer
--- a new workspace on it, or a global dock pane for an ordinary domain.
local function open_in_domain(hollow, domain, edge, open)
  local workspace = hollow.term.current_workspace()
  local own = type(workspace) == "table"
    and type(workspace.session_id) == "string"
    and (workspace.domain or hollow.config.get("default_domain"))
  local persistent = persistent_domain(hollow, domain)
  if domain == nil or (own and domain == own) or (not own and not persistent) then
    open()
    return
  end
  local buttons = {
    {
      text = own and "New workspace" or "New session workspace",
      value = "workspace",
      style = "primary",
    },
  }
  local dock_edge = own and not persistent and free_global_edge(hollow, edge)
  if dock_edge then
    buttons[#buttons + 1] = { text = "Global dock", value = "dock" }
  end
  buttons[#buttons + 1] = { text = "Cancel", value = false, style = "secondary" }
  hollow.ui.confirm.open({
    title = "Open on " .. domain,
    prompt = own
        and ("This workspace is a session on " .. own .. "; panes on " .. domain .. " cannot join it.")
      or (domain .. " keeps its panes in session workspaces."),
    buttons = buttons,
    on_confirm = function(value)
      if value == "workspace" then
        hollow.term.new_workspace({ domain = domain })
      elseif value == "dock" then
        hollow.term.split_pane(
          nil,
          { domain = domain, dock = "global", edge = dock_edge, ratio = 0.3 }
        )
      end
    end,
  })
end

local function open_domain_tab(hollow, host_api, opts)
  return function(item)
    if item then
      open_in_domain(hollow, item.domain_name, "right", function()
        host_api.new_tab({
          domain = item.domain_name,
          insert_at_end = opts and opts.insert_at_end,
        })
      end)
    end
  end
end

local function nonempty(value)
  return value and value ~= "" and value or nil
end

function M.setup(hollow, host_api, register)
  register("split_vertical_in_domain", {
    run = function()
      pick_domain_and_run(hollow, function(item)
        open_in_domain(hollow, item.domain_name, "right", function()
          hollow.term.split_pane("vertical", { domain = item.domain_name })
        end)
      end)
    end,
    desc = "Split pane vertically with a domain",
    category = "pane",
  })

  register("split_horizontal_in_domain", {
    run = function()
      pick_domain_and_run(hollow, function(item)
        open_in_domain(hollow, item.domain_name, "bottom", function()
          hollow.term.split_pane("horizontal", { domain = item.domain_name })
        end)
      end)
    end,
    desc = "Split pane horizontally with a domain",
    category = "pane",
  })

  hollow.ui._open_domain_menu = function(anchor, anchor_id)
    local palette = hollow.ui.command_palette
    local entries = palette.build_domain_entries()
    local open = open_domain_tab(hollow, host_api, { insert_at_end = true })
    if #entries == 1 then
      open(entries[1])
    elseif #entries > 1 and anchor then
      local items = {}
      for _, entry in ipairs(entries) do
        local item = entry
        items[#items + 1] = {
          label = item.name,
          action = function()
            local domains = hollow.config.get("domains")
            if domains and domains[item.domain_name] then
              open(item)
            end
          end,
        }
      end
      hollow.ui.menu({ anchor = anchor, items = items, anchor_id = anchor_id })
    end
  end

  register("new_tab_in_domain", {
    run = function(opts)
      pick_domain_and_run(hollow, open_domain_tab(hollow, host_api, opts))
    end,
    desc = "Create new tab with a domain",
    category = "tab",
  })

  register("move_tab_to_workspace", {
    run = function(opts)
      local tab, targeted = action_tab(hollow, opts)
      if not tab then
        return
      end
      pick_workspace_for_move(hollow, "tab", function(index)
        if targeted and host_api.get_tab_index_by_id(tab.id) == nil then
          return false
        end
        return host_api.move_tab_to_workspace(tab.id, index - 1)
      end, targeted)
    end,
    desc = "Move current tab to workspace",
    category = "tab",
  })

  register("move_pane_to_tab", {
    run = function(pane_id)
      local palette = hollow.ui.command_palette
      local pane = pane_for_move(hollow, pane_id)
      local current_tab = hollow.term.current_tab()
      if not pane or not current_tab or pane.dock then
        return
      end
      local entries = {}
      for _, tab in ipairs(hollow.term.tabs()) do
        if tab.id ~= current_tab.id then
          local target = tab.pane
          local title = nonempty(tab.title)
            or nonempty(target and target.foreground_process)
            or nonempty(target and target.cwd and hollow.util.basename(target.cwd))
            or nonempty(target and target.title)
            or "Tab"
          entries[#entries + 1] = {
            name = ("%d: %s"):format(tab.index, title),
            tab_id = tab.id,
          }
        end
      end
      if #entries == 0 then
        return
      end
      palette.open({
        prompt = "Move pane to tab",
        entries = entries,
        on_confirm = function(item)
          if not item then
            return
          end
          palette.open({
            prompt = "Split destination tab",
            entries = {
              { name = "Side by side", direction = "vertical" },
              { name = "Top and bottom", direction = "horizontal" },
            },
            on_confirm = function(split)
              if
                split and (pane_id == nil or pane_still_in_tab(hollow, pane.id, current_tab.id))
              then
                hollow.term.move_pane_to_tab(pane.id, item.tab_id, {
                  direction = split.direction,
                })
              end
            end,
          })
        end,
      })
    end,
    desc = "Move current pane to another tab",
    category = "pane",
  })

  register("move_pane_to_workspace", {
    run = function(pane_id)
      local pane = pane_for_move(hollow, pane_id)
      if not pane then
        return
      end
      if pane.dock then
        hollow.ui.notify.warn("Undock the pane before moving it to another workspace.")
        return
      end
      local tab = pane_id ~= nil and hollow.term.current_tab()
      pick_workspace_for_move(hollow, "pane", function(index)
        if pane_id ~= nil and (not tab or not pane_still_in_tab(hollow, pane.id, tab.id)) then
          return false
        end
        return hollow.term.move_pane_to_workspace(pane.id, index)
      end, pane_id ~= nil)
    end,
    desc = "Move current pane to workspace",
    category = "pane",
  })
end

return M
