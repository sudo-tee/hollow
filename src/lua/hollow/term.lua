local M = {}

function M.setup(hollow, host_api)
  local pane_tags = {}
  local command_states = {}
  local pending_runs = {}

  local function now_ms()
    local value = host_api.now_ms and host_api.now_ms() or 0
    return type(value) == "number" and value or 0
  end

  local function finish_run(pane_id, result, err)
    local run = pending_runs[pane_id]
    if run == nil then
      return
    end
    if err == nil then
      if not host_api.pane_exists(pane_id) or host_api.get_pane_pid(pane_id) ~= run.pid then
        err = "pane disappeared or was replaced"
      elseif now_ms() >= run.deadline then
        err = "command timed out; command was not cancelled"
      end
    end
    pending_runs[pane_id] = nil
    if err ~= nil then
      run.reject(err)
    else
      run.resolve(result)
    end
  end

  local function normalize_tag(tag, fn_name)
    if type(tag) ~= "string" then
      error(fn_name .. " expects a string tag")
    end
    local trimmed = tag:match("^%s*(.-)%s*$") or ""
    if trimmed == "" then
      error(fn_name .. " expects a non-empty tag")
    end
    return trimmed
  end

  -- Tags live in the app when the host provides them, so they survive config
  -- reloads and are shared with the command API (`hollow-cli --tag`).
  local function read_tags(pane_id)
    if host_api.get_pane_tags then
      return host_api.get_pane_tags(pane_id) or {}
    end
    local tags = {}
    for tag in pairs(pane_tags[pane_id] or {}) do
      tags[#tags + 1] = tag
    end
    return tags
  end

  local function write_tags(pane_id, tags)
    if host_api.set_pane_tags then
      host_api.set_pane_tags(pane_id, tags)
      return
    end
    local set = {}
    for _, tag in ipairs(tags) do
      set[tag] = true
    end
    pane_tags[pane_id] = next(set) ~= nil and set or nil
  end

  local function snapshot_tags(pane_id)
    local tags = read_tags(pane_id)
    table.sort(tags)
    return tags
  end

  local function resolve_pane_id(pane_id, fn_name)
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error(fn_name .. " expects pane_id to be a number or nil")
    end
    local target = pane_id
    if target == nil then
      target = host_api.current_pane_id and host_api.current_pane_id() or nil
    end
    if target == nil or not host_api.pane_exists(target) then
      error(fn_name .. " could not resolve a pane")
    end
    return target
  end

  local function set_pane_tags(tags, pane_id)
    local target = resolve_pane_id(pane_id, "hollow.term.set_pane_tags(tags, pane_id?)")
    if tags == nil then
      write_tags(target, {})
      return
    end
    if type(tags) ~= "table" then
      error("hollow.term.set_pane_tags(tags, pane_id?) expects tags to be a table or nil")
    end
    local normalized, seen = {}, {}
    for _, tag in ipairs(tags) do
      tag = normalize_tag(tag, "hollow.term.set_pane_tags(tags, pane_id?)")
      if not seen[tag] then
        seen[tag] = true
        normalized[#normalized + 1] = tag
      end
    end
    write_tags(target, normalized)
  end

  local function domain_snapshot(name)
    if type(name) ~= "string" or name == "" then
      return nil
    end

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

  local function pane_snapshot(pane_id)
    if pane_id == nil then
      return nil
    end
    if not host_api.pane_exists(pane_id) then
      command_states[pane_id] = nil
      return nil
    end

    local content = host_api.get_pane_content and host_api.get_pane_content(pane_id) or {}
    local pid = host_api.get_pane_pid(pane_id)
    local command_state = command_states[pane_id]
    if command_state ~= nil and command_state.pid ~= pid then
      command_state = nil
      command_states[pane_id] = nil
    end
    local running = command_state and command_state.running or nil
    local running_snapshot = running
        and {
          command = running.command,
          ms = math.max(0, now_ms() - running.started_at_ms),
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
      program_status = host_api.get_pane_program_status and host_api.get_pane_program_status(
        pane_id
      ) or {},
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
      tags = snapshot_tags(pane_id),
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

  local function workspace_snapshot(index)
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
    local pane = tab_id and pane_snapshot(host_api.get_tab_active_pane_id(tab_id)) or nil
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
      session_state = host_api.get_workspace_session_state
          and host_api.get_workspace_session_state(index)
        or nil,
      is_active = is_active,
    }
  end

  local function tab_snapshot(tab_id, index)
    if tab_id == nil then
      return nil
    end
    local panes = {}
    local pane_count = host_api.get_tab_pane_count(tab_id) or 0
    for i = 0, pane_count - 1 do
      local pane = pane_snapshot(host_api.get_tab_pane_id_at(tab_id, i))
      if pane ~= nil then
        panes[#panes + 1] = pane
      end
    end
    local pane = pane_snapshot(host_api.get_tab_active_pane_id(tab_id))
    return {
      id = tab_id,
      title = pane and pane.title or "",
      index = index + 1,
      is_active = tab_id == host_api.current_tab_id(),
      panes = panes,
      pane = pane,
    }
  end

  function hollow.term.current_tab()
    local tab_id = host_api.current_tab_id()
    if tab_id == nil then
      return nil
    end
    local index = host_api.get_tab_index_by_id(tab_id)
    if index == nil then
      return nil
    end
    return tab_snapshot(tab_id, index)
  end

  function hollow.term.current_pane()
    local pane_id = host_api.current_pane_id()
    return pane_snapshot(pane_id)
  end

  function hollow.term.pane_by_id(id)
    if type(id) ~= "number" then
      error("hollow.term.pane_by_id(id) expects a pane id")
    end
    return pane_snapshot(id)
  end

  function hollow.term.tabs()
    local tabs = {}
    local count = host_api.get_tab_count()
    for i = 0, count - 1 do
      local tab_id = host_api.get_tab_id_at(i)
      if tab_id ~= nil then
        tabs[#tabs + 1] = tab_snapshot(tab_id, i)
      end
    end
    return tabs
  end

  function hollow.term.workspaces()
    local workspaces = {}
    local count = host_api.get_workspace_count and host_api.get_workspace_count() or 0
    for i = 0, count - 1 do
      local ws = workspace_snapshot(i)
      if ws ~= nil then
        workspaces[#workspaces + 1] = ws
      end
    end
    return workspaces
  end

  -- Lookups must respect list providers replaced by config or plugins.
  local native_tabs, native_workspaces = hollow.term.tabs, hollow.term.workspaces

  local function by_id(items, id)
    for _, item in ipairs(items) do
      if item.id == id then
        return item
      end
    end
    return nil
  end

  --- Workspaces with their tabs and workspace-scoped `docks`; global docks
  --- are listed by `hollow.term.docks()`.
  function hollow.term.mux_tree()
    local workspaces = {}
    local docks = hollow.term.docks()
    local workspace_count = host_api.get_workspace_count()
    for workspace_index = 0, workspace_count - 1 do
      local workspace = workspace_snapshot(workspace_index)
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
          workspace.tabs[#workspace.tabs + 1] = tab_snapshot(tab_id, tab_index)
        end
      end
      workspaces[#workspaces + 1] = workspace
    end
    return workspaces
  end

  function hollow.term.current_workspace()
    local index = host_api.get_active_workspace_index and host_api.get_active_workspace_index() or 0
    return workspace_snapshot(index)
  end

  function hollow.term.workspace_by_id(id)
    if type(id) ~= "number" then
      error("hollow.term.workspace_by_id(id) expects a workspace id")
    end
    if hollow.term.workspaces ~= native_workspaces then
      return by_id(hollow.term.workspaces(), id)
    end
    local count = host_api.get_workspace_count and host_api.get_workspace_count() or 0
    for i = 0, count - 1 do
      local candidate = host_api.get_workspace_id and host_api.get_workspace_id(i) or (i + 1)
      if candidate == id then
        return workspace_snapshot(i)
      end
    end
    return nil
  end

  function hollow.term.current_domain()
    local pane_id = host_api.current_pane_id and host_api.current_pane_id() or nil
    if pane_id == nil or host_api.get_pane_domain == nil then
      return nil
    end
    return domain_snapshot(host_api.get_pane_domain(pane_id))
  end

  function hollow.term.set_workspace_name(name, workspace_id)
    if type(name) ~= "string" then
      error("hollow.term.set_workspace_name(name) expects a string")
    end
    if workspace_id ~= nil and type(workspace_id) ~= "number" then
      error("hollow.term.set_workspace_name(name, workspace_id) expects a number or nil")
    end
    host_api.set_workspace_name(name, workspace_id)
  end

  function hollow.term.set_workspace_default_cwd(cwd)
    if type(cwd) ~= "string" then
      error("hollow.term.set_workspace_default_cwd(cwd) expects a string")
    end
    host_api.set_workspace_default_cwd(cwd)
  end

  function hollow.term.new_workspace(opts)
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.new_workspace(opts) expects a table or nil")
    end
    if opts ~= nil and opts.cwd ~= nil and type(opts.cwd) ~= "string" then
      error("hollow.term.new_workspace(opts) expects opts.cwd to be a string")
    end
    if opts ~= nil and opts.domain ~= nil and type(opts.domain) ~= "string" then
      error("hollow.term.new_workspace(opts) expects opts.domain to be a string")
    end
    if opts ~= nil and opts.command ~= nil and type(opts.command) ~= "string" then
      error("hollow.term.new_workspace(opts) expects opts.command to be a string")
    end
    if opts ~= nil and opts.name ~= nil and type(opts.name) ~= "string" then
      error("hollow.term.new_workspace(opts) expects opts.name to be a string")
    end
    if opts ~= nil and opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
      error("hollow.term.new_workspace(opts) expects opts.on_complete to be a function")
    end
    host_api.new_workspace(opts)
  end

  function hollow.term.attach_session(session_id, opts)
    if
      type(session_id) ~= "string"
      or #session_id == 0
      or #session_id > 128
      or session_id:find("\0", 1, true)
    then
      error(
        "hollow.term.attach_session(session_id, opts) expects a non-empty session_id of at most 128 bytes without NUL"
      )
    end
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.attach_session(session_id, opts) expects opts to be a table or nil")
    end
    opts = opts or {}
    if opts.domain ~= nil and type(opts.domain) ~= "string" then
      error("hollow.term.attach_session(session_id, opts) expects opts.domain to be a string")
    end
    if opts.name ~= nil and type(opts.name) ~= "string" then
      error("hollow.term.attach_session(session_id, opts) expects opts.name to be a string")
    end
    if opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
      error(
        "hollow.term.attach_session(session_id, opts) expects opts.on_complete to be a function"
      )
    end
    if
      opts.trace_intent ~= nil
      and opts.trace_intent ~= "open"
      and opts.trace_intent ~= "restore"
      and opts.trace_intent ~= "recover"
    then
      error(
        "hollow.term.attach_session(session_id, opts) expects opts.trace_intent to be open, restore, or recover"
      )
    end
    if opts.resume_approvals ~= nil and opts.trace_intent ~= "recover" then
      error("hollow.term.attach_session: resume approvals require recovery")
    end
    local queued = host_api.attach_session({
      session_id = session_id,
      trace_intent = opts.trace_intent,
      domain = opts.domain,
      name = opts.name,
      on_complete = opts.on_complete,
      resume_approvals_json = opts.resume_approvals and hollow.json.encode(opts.resume_approvals),
    })
    if queued == false then
      error("hollow.term.attach_session: could not queue attachment")
    end
  end

  local function valid_session_id(session_id)
    return type(session_id) == "string"
      and #session_id > 0
      and #session_id <= 128
      and not session_id:find("\0", 1, true)
  end

  local function session_request(name, fields, opts, callback)
    if opts.domain ~= nil and (type(opts.domain) ~= "string" or opts.domain == "") then
      error(name .. " expects opts.domain to be a non-empty string")
    end
    fields.domain = opts.domain
    -- Results arrive as a command response; flatten it for Lua callers.
    return host_api.term_session_request(fields, function(response)
      local result = type(response.payload) == "table" and response.payload or {}
      result.success = response.success
      if not response.success then
        result.status = response.status
        result.error = result.error or response.error
      end
      callback(result)
    end)
  end

  function hollow.term.list_sessions(opts)
    local name = "hollow.term.list_sessions(opts)"
    if type(opts) ~= "table" or type(opts.on_complete) ~= "function" then
      error(name .. " expects opts.on_complete to be a function")
    end
    return session_request(name, { kind = "session_list" }, opts, opts.on_complete)
  end

  -- Explicit internal query: argv can contain secrets and isn't in list_sessions.
  function hollow.term._resume_candidates(session_id, opts)
    local name = "hollow.term._resume_candidates(session_id, opts)"
    if
      not valid_session_id(session_id)
      or type(opts) ~= "table"
      or type(opts.on_complete) ~= "function"
    then
      error(name .. " expects a session ID and an on_complete callback")
    end
    return session_request(
      name,
      { kind = "resume_candidates", session = session_id },
      opts,
      opts.on_complete
    )
  end

  function hollow.term.kill_session(session_id, opts)
    local name = "hollow.term.kill_session(session_id, opts)"
    if not valid_session_id(session_id) then
      error(name .. " expects a non-empty session_id of at most 128 bytes without NUL")
    end
    if opts ~= nil and type(opts) ~= "table" then
      error(name .. " expects opts to be a table or nil")
    end
    opts = opts or {}
    if opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
      error(name .. " expects opts.on_complete to be a function")
    end
    return session_request(
      name,
      { kind = "session_kill", session = session_id },
      opts,
      opts.on_complete or function() end
    )
  end

  function hollow.term.close_workspace(id)
    if id ~= nil and type(id) ~= "number" then
      error("hollow.term.close_workspace(id) expects a number or nil")
    end
    host_api.close_workspace(id)
  end

  function hollow.term.next_workspace()
    host_api.next_workspace()
  end

  function hollow.term.prev_workspace()
    host_api.prev_workspace()
  end

  function hollow.term.switch_workspace(index)
    if type(index) ~= "number" then
      error("hollow.term.switch_workspace(index) expects a number")
    end
    host_api.switch_workspace(index - 1)
  end

  function hollow.term.move_tab_to_workspace(tab_id, workspace_index)
    if type(tab_id) ~= "number" then
      error(
        "hollow.term.move_tab_to_workspace(tab_id, workspace_index) expects tab_id to be a number"
      )
    end
    if type(workspace_index) ~= "number" then
      error(
        "hollow.term.move_tab_to_workspace(tab_id, workspace_index) expects workspace_index to be a number"
      )
    end
    return host_api.move_tab_to_workspace(tab_id, workspace_index - 1)
  end

  function hollow.term.move_pane_to_workspace(pane_id, workspace_index)
    if type(pane_id) ~= "number" then
      error(
        "hollow.term.move_pane_to_workspace(pane_id, workspace_index) expects pane_id to be a number"
      )
    end
    if type(workspace_index) ~= "number" then
      error(
        "hollow.term.move_pane_to_workspace(pane_id, workspace_index) expects workspace_index to be a number"
      )
    end
    return host_api.move_pane_to_workspace(pane_id, workspace_index - 1)
  end

  function hollow.term.tab_by_id(id)
    if hollow.term.tabs ~= native_tabs or not host_api.get_tab_index_by_id then
      return by_id(hollow.term.tabs(), id)
    end
    if type(id) ~= "number" or id < 0 or id % 1 ~= 0 then
      return nil
    end
    local index = host_api.get_tab_index_by_id(id)
    if index == nil then
      return nil
    end
    return tab_snapshot(id, index)
  end

  function hollow.term.new_tab(opts)
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.new_tab(opts) expects a table or nil")
    end
    if opts ~= nil and opts.cwd ~= nil and type(opts.cwd) ~= "string" then
      error("hollow.term.new_tab(opts) expects opts.cwd to be a string")
    end
    if opts ~= nil and opts.domain ~= nil and type(opts.domain) ~= "string" then
      error("hollow.term.new_tab(opts) expects opts.domain to be a string")
    end
    if opts ~= nil and opts.command ~= nil and type(opts.command) ~= "string" then
      error("hollow.term.new_tab(opts) expects opts.command to be a string")
    end
    if opts ~= nil and opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
      error("hollow.term.new_tab(opts) expects opts.on_complete to be a function")
    end
    host_api.new_tab(opts)
    return nil
  end

  function hollow.term.get_pane_text(pane_id)
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.get_pane_text(pane_id) expects a number or nil")
    end
    local target = pane_id
    if target == nil then
      target = host_api.current_pane_id and host_api.current_pane_id() or nil
    end
    if target == nil or not host_api.get_pane_text then
      return ""
    end
    return host_api.get_pane_text(target)
  end

  function hollow.term.get_pane_tags(pane_id)
    return snapshot_tags(resolve_pane_id(pane_id, "hollow.term.get_pane_tags(pane_id?)"))
  end

  function hollow.term.set_pane_tags(tags, pane_id)
    set_pane_tags(tags, pane_id)
  end

  function hollow.term.add_pane_tag(tag, pane_id)
    local target = resolve_pane_id(pane_id, "hollow.term.add_pane_tag(tag, pane_id?)")
    tag = normalize_tag(tag, "hollow.term.add_pane_tag(tag, pane_id?)")
    local tags = read_tags(target)
    for _, existing in ipairs(tags) do
      if existing == tag then
        return
      end
    end
    tags[#tags + 1] = tag
    write_tags(target, tags)
  end

  function hollow.term.remove_pane_tag(tag, pane_id)
    local target = resolve_pane_id(pane_id, "hollow.term.remove_pane_tag(tag, pane_id?)")
    tag = normalize_tag(tag, "hollow.term.remove_pane_tag(tag, pane_id?)")
    local tags, kept = read_tags(target), {}
    for _, existing in ipairs(tags) do
      if existing ~= tag then
        kept[#kept + 1] = existing
      end
    end
    if #kept ~= #tags then
      write_tags(target, kept)
    end
  end

  function hollow.term.split_pane(direction, opts)
    if type(direction) == "table" then
      opts, direction = direction, direction.direction
    end

    if direction ~= nil and type(direction) ~= "string" then
      error("hollow.term.split_pane: direction must be a string")
    end
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.split_pane: opts must be a table")
    end

    local fields = {
      ratio = "number",
      domain = "string",
      cwd = "string",
      command_mode = "string",
      edge = "string",
      dock = "string",
      close_on_exit = "boolean",
      floating = "boolean",
      fullscreen = "boolean",
      x = "number",
      y = "number",
      width = "number",
      height = "number",
      command = "string",
    }

    local payload = { direction = direction }

    if opts ~= nil then
      for field, expected in pairs(fields) do
        if opts[field] ~= nil and type(opts[field]) ~= expected then
          error(("hollow.term.split_pane: opts.%s must be a %s"):format(field, expected))
        end
        payload[field] = opts[field]
      end
      if opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
        error("hollow.term.split_pane: opts.on_complete must be a function")
      end
      if opts.edge ~= nil then
        assert(
          opts.edge == "left" or opts.edge == "right" or opts.edge == "top" or opts.edge == "bottom",
          "hollow.term.split_pane: invalid opts.edge"
        )
        assert(
          opts.floating ~= true,
          "hollow.term.split_pane: edge and floating are mutually exclusive"
        )
      end
      if opts.dock ~= nil then
        assert(
          opts.dock == "global" or opts.dock == "workspace",
          'hollow.term.split_pane: opts.dock must be "global" or "workspace"'
        )
        assert(opts.edge ~= nil, "hollow.term.split_pane: opts.dock requires opts.edge")
      end
      payload.on_complete = opts.on_complete
      local tags = opts.tags
      if opts.tag ~= nil then
        if tags ~= nil then
          error("hollow.term.split_pane: use opts.tag or opts.tags, not both")
        end
        tags = { opts.tag }
      end
      if tags ~= nil then
        if type(tags) ~= "table" then
          error("hollow.term.split_pane: opts.tags must be a table of strings")
        end
        for _, tag in ipairs(tags) do
          normalize_tag(tag, "hollow.term.split_pane(opts.tags)")
        end
        -- Tag before the caller's callback so it can already find the pane by tag.
        local on_complete = opts.on_complete
        payload.on_complete = function(result)
          if
            type(result) == "table"
            and result.success
            and host_api.pane_exists(result.pane_id)
          then
            set_pane_tags(tags, result.pane_id)
          end
          if on_complete then
            return on_complete(result)
          end
        end
      end
    end

    host_api.split_pane(payload)
  end

  function hollow.term.focus_tab(id)
    if type(id) ~= "number" then
      error("hollow.term.focus_tab(id) expects a tab id")
    end
    if not host_api.switch_tab_by_id(id) then
      error("unknown tab id: " .. tostring(id))
    end
  end

  function hollow.term.focus_tab_by_index(index)
    if type(index) ~= "number" then
      error("hollow.term.focus_tab_by_index(index) expects a tab index")
    end
    host_api.switch_tab(index)
  end

  function hollow.term.close_tab(id)
    if type(id) ~= "number" then
      error("hollow.term.close_tab(id) expects a tab id")
    end
    if not host_api.close_tab_by_id(id) then
      error("unknown tab id: " .. tostring(id))
    end
  end

  function hollow.term.next_tab()
    host_api.next_tab()
  end

  function hollow.term.prev_tab()
    host_api.prev_tab()
  end

  function hollow.term.set_title(title, tab_id)
    if type(title) ~= "string" then
      error("hollow.term.set_title(title) expects a string")
    end
    local pane_id = nil
    if tab_id ~= nil then
      local tab = hollow.term.tab_by_id(tab_id)
      pane_id = tab and tab.pane and tab.pane.id or nil
    else
      pane_id = host_api.current_pane_id and host_api.current_pane_id() or nil
    end
    local previous = pane_id ~= nil and pane_snapshot(pane_id) or nil
    if tab_id ~= nil then
      if not host_api.set_tab_title_by_id(tab_id, title) then
        error("unknown tab id: " .. tostring(tab_id))
      end
    else
      host_api.set_tab_title(title)
    end

    if previous ~= nil and previous.title ~= title then
      hollow._emit_builtin_event("term:title_changed", {
        pane_id = previous.id,
        old_title = previous.title,
        new_title = title,
      })
    end
  end

  function hollow.term.set_pane_foreground_process(pane_id, process)
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error(
        "hollow.term.set_pane_foreground_process(pane_id, process) expects pane_id to be a number or nil"
      )
    end
    if process ~= nil and type(process) ~= "string" then
      error(
        "hollow.term.set_pane_foreground_process(pane_id, process) expects process to be a string or nil"
      )
    end

    local target =
      resolve_pane_id(pane_id, "hollow.term.set_pane_foreground_process(pane_id, process)")
    local previous = pane_snapshot(target)
    local old_process = previous and previous.foreground_process or ""
    local new_process = process or ""

    host_api.set_pane_foreground_process(target, process)

    if old_process ~= new_process then
      hollow._emit_builtin_event("term:foreground_process_changed", {
        pane_id = target,
        old_process = old_process,
        new_process = new_process,
      })
    end
  end

  -- Array entries retain numeric pane IDs across the native JSON bridge.
  function hollow.term._export_command_states()
    local entries = {}
    for pane_id, command_state in pairs(command_states) do
      if host_api.pane_exists(pane_id) and host_api.get_pane_pid(pane_id) == command_state.pid then
        entries[#entries + 1] = {
          pane_id = pane_id,
          pid = command_state.pid,
          running = command_state.running,
          last = command_state.last,
          at_prompt = command_state.at_prompt,
        }
      end
    end
    return entries
  end

  function hollow.term._restore_command_states(entries)
    command_states = {}
    for _, entry in ipairs(entries) do
      if
        host_api.pane_exists(entry.pane_id) and host_api.get_pane_pid(entry.pane_id) == entry.pid
      then
        command_states[entry.pane_id] = {
          pid = entry.pid,
          running = entry.running,
          last = entry.last,
          at_prompt = entry.at_prompt,
        }
      end
    end
  end

  local function command_started(pane_id, command, received_at_ms, received_cwd)
    if type(pane_id) ~= "number" or not host_api.pane_exists(pane_id) then
      return
    end

    command = type(command) == "string" and command or ""
    local pid = host_api.get_pane_pid(pane_id)
    local command_state = command_states[pane_id]
    if command_state ~= nil and command_state.pid ~= pid then
      command_state = nil
    end
    command_state = command_state or { pid = pid }
    command_state.at_prompt = false
    command_state.running = {
      command = command,
      cwd = type(received_cwd) == "string" and received_cwd or host_api.get_pane_cwd(pane_id),
      started_at_ms = type(received_at_ms) == "number" and received_at_ms or now_ms(),
    }
    command_states[pane_id] = command_state

    local run = pending_runs[pane_id]
    if run ~= nil then
      if run.started then
        finish_run(pane_id, nil, "command tracking interrupted by another command")
      else
        run.started = true
      end
    end

    hollow.term.set_pane_foreground_process(pane_id, command)
    hollow._emit_builtin_event("term:command_started", {
      pane_id = pane_id,
      command = command,
      cwd = command_state.running.cwd,
    })
  end

  local function command_finished(pane_id, status, received_at_ms)
    if type(pane_id) ~= "number" or not host_api.pane_exists(pane_id) then
      return
    end

    local pid = host_api.get_pane_pid(pane_id)
    local command_state = command_states[pane_id]
    if command_state ~= nil and command_state.pid ~= pid then
      command_state = nil
    end
    command_state = command_state or { pid = pid }
    local running = command_state.running
    local finished_at_ms = type(received_at_ms) == "number" and received_at_ms or now_ms()
    local took_ms = running and math.max(0, finished_at_ms - running.started_at_ms) or nil
    status = type(status) == "number" and status or nil
    command_state.running = nil
    command_state.last = {
      command = running and running.command or nil,
      status = status,
      took_ms = took_ms,
    }
    command_states[pane_id] = command_state

    local run = pending_runs[pane_id]
    if run ~= nil and run.started then
      run.result = {
        pane_id = pane_id,
        command = run.command,
        status = status,
        took_ms = took_ms,
      }
    end

    hollow.term.set_pane_foreground_process(pane_id, nil)
    hollow._emit_builtin_event("term:command_finished", {
      pane_id = pane_id,
      command = command_state.last.command,
      status = status,
      took_ms = took_ms,
    })
  end

  -- Completion is delivered at the following prompt so :next() can run again.
  local function prompt_ready(pane_id)
    if type(pane_id) ~= "number" or not host_api.pane_exists(pane_id) then
      return
    end
    local pid = host_api.get_pane_pid(pane_id)
    local command_state = command_states[pane_id]
    if command_state == nil or command_state.pid ~= pid then
      command_state = { pid = pid }
      command_states[pane_id] = command_state
    end
    command_state.at_prompt = command_state.running == nil
    local run = pending_runs[pane_id]
    if run ~= nil and run.result ~= nil and command_state.at_prompt then
      finish_run(pane_id, run.result)
    end
  end

  function hollow.term.run(command, opts)
    if type(command) ~= "string" or not command:match("%S") or command:find("%c") then
      error(
        "hollow.term.run(command, opts?) expects a non-empty single-line command without control characters"
      )
    end
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.run(command, opts?) expects opts to be a table")
    end
    opts = opts or {}
    if
      opts.pane_id ~= nil
      and (
        type(opts.pane_id) ~= "number"
        or opts.pane_id <= 0
        or opts.pane_id >= math.huge
        or opts.pane_id % 1 ~= 0
      )
    then
      error("pane_id must be a positive finite integer")
    end
    local timeout_ms = opts.timeout_ms == nil and 30000 or opts.timeout_ms
    if
      type(timeout_ms) ~= "number"
      or timeout_ms <= 0
      or timeout_ms >= math.huge
      or timeout_ms % 1 ~= 0
    then
      error("timeout_ms must be a positive finite integer")
    end

    return hollow.async.promise(function(resolve, reject)
      local ok, pane_id = pcall(resolve_pane_id, opts.pane_id, "hollow.term.run(command, opts?)")
      if not ok then
        reject(pane_id)
        return
      end
      local pane = pane_snapshot(pane_id)
      if pending_runs[pane_id] ~= nil then
        reject("a run is already pending for this pane")
        return
      end
      if not pane.at_prompt or pane.busy or pane.active_screen ~= "primary" then
        reject("pane is not at a known shell prompt; shell integration is required")
        return
      end

      local run = { command = command, pid = pane.pid, resolve = resolve, reject = reject }
      local deadline = now_ms() + timeout_ms
      run.deadline = deadline
      pending_runs[pane_id] = run
      command_states[pane_id].at_prompt = false
      local function poll()
        if pending_runs[pane_id] ~= run then
          return
        end
        if not host_api.pane_exists(pane_id) or host_api.get_pane_pid(pane_id) ~= run.pid then
          finish_run(pane_id, nil, "pane disappeared or was replaced")
        elseif now_ms() >= deadline then
          finish_run(pane_id, nil, "command timed out; command was not cancelled")
        else
          host_api.defer(poll, math.min(25, deadline - now_ms()))
        end
      end
      -- Register all tracking before input; native input may trigger callbacks.
      local sent, result = pcall(function()
        host_api.defer(poll, math.min(25, timeout_ms))
        return host_api.send_text_to_pane(pane_id, command .. "\r")
      end)
      if not sent or not result then
        finish_run(pane_id, nil, sent and "failed to send command to pane" or tostring(result))
      end
    end)
  end

  local MODS_CTRL = 0x02
  local MODS_ALT = 0x04
  local MODS_SHIFT = 0x01
  local MODS_SUPER = 0x08

  local function normalize_key_name(key)
    local lower = key:lower()
    if lower == "left" then
      return "arrow_left"
    end
    if lower == "right" then
      return "arrow_right"
    end
    if lower == "up" then
      return "arrow_up"
    end
    if lower == "down" then
      return "arrow_down"
    end
    if lower == "esc" then
      return "escape"
    end
    if lower == "cr" or lower == "return" then
      return "enter"
    end
    if lower == "bs" then
      return "backspace"
    end
    if lower == "tab" then
      return "tab"
    end
    if lower == "space" or key == " " then
      return "space"
    end
    if lower == "pageup" or lower == "pgup" then
      return "page_up"
    end
    if lower == "pagedown" or lower == "pgdn" or lower == "pgdown" then
      return "page_down"
    end
    if lower == "home" then
      return "home"
    end
    if lower == "end" then
      return "end"
    end
    if lower == "insert" or lower == "ins" then
      return "insert"
    end
    if lower == "delete" or lower == "del" then
      return "delete"
    end
    return lower
  end

  local function modifier_mask(token)
    local lower = token:lower()
    if lower == "ctrl" or lower == "c" then
      return MODS_CTRL
    end
    if lower == "alt" or lower == "a" or lower == "m" or lower == "meta" then
      return MODS_ALT
    end
    if lower == "shift" or lower == "s" then
      return MODS_SHIFT
    end
    if lower == "super" or lower == "d" or lower == "cmd" or lower == "w" then
      return MODS_SUPER
    end
    return 0
  end

  function hollow.term.send_key(combo, pane_id)
    if type(combo) ~= "string" then
      error("hollow.term.send_key(combo, pane_id?) expects a string combo")
    end

    local mods = 0
    local key

    if combo:sub(1, 1) == "<" and combo:sub(-1, -1) == ">" then
      local inner = combo:sub(2, -2)
      local parts = {}
      for part in inner:gmatch("[^-]+") do
        table.insert(parts, part)
      end
      if #parts == 0 then
        error("empty key chord")
      end
      key = normalize_key_name(table.remove(parts))
      for _, mod in ipairs(parts) do
        mods = mods + modifier_mask(mod)
      end
    else
      key = normalize_key_name(combo)
    end

    if pane_id ~= nil then
      if not host_api.send_key_to_pane(pane_id, key, mods) then
        error("failed to send key: " .. tostring(combo))
      end
      return
    end
    if not host_api.send_key_to_pane(host_api.get_current_pane_id(), key, mods) then
      error("failed to send key: " .. tostring(combo))
    end
  end

  function hollow.term.send_text(text, pane_id)
    if type(text) ~= "string" then
      error("hollow.term.send_text(text) expects a string")
    end
    local target = pane_id or (host_api.current_pane_id and host_api.current_pane_id())
    local content = target and host_api.get_pane_content and host_api.get_pane_content(target)
    if content and content.kind == "lua" then
      if not require("hollow.ui.widgets.pane")._send_input(target, text) then
        error("Lua pane is not ready: " .. tostring(target))
      end
      return
    end
    if pane_id ~= nil then
      if not host_api.send_text_to_pane(pane_id, text) then
        error("unknown pane id: " .. tostring(pane_id))
      end
      return
    end
    host_api.send_text(text)
  end

  function hollow.term.bell(pane_id)
    local target = resolve_pane_id(pane_id, "hollow.term.bell(pane_id?)")
    if not host_api.bell_pane(target) then
      error("unknown pane id: " .. tostring(target))
    end
  end

  function hollow.term.toggle_pane_maximized(pane_id, opts)
    if pane_id ~= nil and type(pane_id) == "table" then
      opts = pane_id
      pane_id = nil
    end
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.toggle_pane_maximized(pane_id?, opts?) expects pane_id to be a number")
    end
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.toggle_pane_maximized(pane_id?, opts?) expects opts to be a table")
    end
    local show_background = opts ~= nil and opts.show_background == true or false
    host_api.toggle_pane_maximized(pane_id, show_background)
  end

  --- Hide a pane while keeping its PTY and process running. Cannot hide the last visible pane.
  function hollow.term.set_pane_visible(pane_id, visible)
    if
      type(pane_id) ~= "number"
      or pane_id ~= pane_id
      or pane_id < 1
      or pane_id > 9007199254740991
      or pane_id % 1 ~= 0
      or type(visible) ~= "boolean"
    then
      error(
        "hollow.term.set_pane_visible(pane_id, visible) expects a positive integer pane id and a boolean"
      )
    end
    host_api.set_pane_visible(pane_id, visible)
  end

  local function check_pane_id(pane_id, name)
    if
      type(pane_id) ~= "number"
      or pane_id ~= pane_id
      or pane_id < 1
      or pane_id > 9007199254740991
      or pane_id % 1 ~= 0
    then
      error(("hollow.term.%s expects a positive integer pane id"):format(name))
    end
  end

  --- Minimize a floating pane's frame to a pill, or restore it.
  function hollow.term.set_pane_minimized(pane_id, minimized)
    check_pane_id(pane_id, "set_pane_minimized(pane_id, minimized)")
    if type(minimized) ~= "boolean" then
      error("hollow.term.set_pane_minimized: minimized must be a boolean")
    end
    host_api.set_pane_minimized(pane_id, minimized)
  end

  --- Queue a move into another tab in the same workspace, without restarting the pane.
  function hollow.term.move_pane_to_tab(pane_id, tab_id, opts)
    check_pane_id(pane_id, "move_pane_to_tab(pane_id, tab_id, opts)")
    check_pane_id(tab_id, "move_pane_to_tab: tab_id")
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.move_pane_to_tab: opts must be a table")
    end
    opts = opts or {}
    local direction = opts.direction == nil and "vertical" or opts.direction
    local ratio = opts.ratio == nil and 0.5 or opts.ratio
    if direction ~= "vertical" and direction ~= "horizontal" then
      error("hollow.term.move_pane_to_tab: direction must be vertical or horizontal")
    end
    if type(ratio) ~= "number" or not (ratio > 0 and ratio < 1) then
      error("hollow.term.move_pane_to_tab: ratio must be in (0, 1)")
    end
    return host_api.move_pane_to_tab(pane_id, tab_id, direction, ratio)
  end

  --- Move a pane into a window-edge dock that stays visible across tab switches.
  --- opts.edge is required; opts.scope is "global" (default) or "workspace";
  --- opts.ratio is the dock's share of the window (default 0.3).
  function hollow.term.dock_pane(pane_id, opts)
    check_pane_id(pane_id, "dock_pane(pane_id, opts)")
    if type(opts) ~= "table" then
      error("hollow.term.dock_pane(pane_id, opts) expects an opts table")
    end
    local edge, scope, ratio = opts.edge, opts.scope or "global", opts.ratio or 0.3
    if edge ~= "left" and edge ~= "right" and edge ~= "top" and edge ~= "bottom" then
      error("hollow.term.dock_pane: opts.edge must be left, right, top, or bottom")
    end
    if scope ~= "global" and scope ~= "workspace" then
      error('hollow.term.dock_pane: opts.scope must be "global" or "workspace"')
    end
    if type(ratio) ~= "number" or ratio <= 0 or ratio >= 1 then
      error("hollow.term.dock_pane: opts.ratio must be in (0, 1)")
    end
    host_api.dock_pane(pane_id, edge, scope, ratio)
  end

  --- Return a docked pane to the active tab as an edge split of the same size.
  function hollow.term.undock_pane(pane_id)
    check_pane_id(pane_id, "undock_pane(pane_id)")
    host_api.undock_pane(pane_id)
  end

  --- Snapshots of every docked pane (global docks first); each has a `dock` field.
  function hollow.term.docks()
    local result = {}
    local count = host_api.get_dock_pane_count and host_api.get_dock_pane_count() or 0
    for index = 0, count - 1 do
      local snapshot = pane_snapshot(host_api.get_dock_pane_id_at(index))
      if snapshot ~= nil then
        result[#result + 1] = snapshot
      end
    end
    return result
  end

  function hollow.term.set_pane_floating(pane_id, floating)
    if pane_id ~= nil and type(pane_id) == "table" then
      floating = pane_id.floating
      pane_id = pane_id.pane_id or pane_id.id
    end
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.set_pane_floating(pane_id, floating) expects pane_id to be a number")
    end
    if floating ~= nil and type(floating) ~= "boolean" then
      error("hollow.term.set_pane_floating(pane_id, floating) expects floating to be a boolean")
    end
    host_api.set_pane_floating(pane_id, floating ~= false)
  end

  function hollow.term.set_floating_pane_bounds(pane_id, opts)
    if type(pane_id) ~= "number" then
      error("hollow.term.set_floating_pane_bounds(pane_id, opts) expects pane_id to be a number")
    end
    if type(opts) ~= "table" then
      error("hollow.term.set_floating_pane_bounds(pane_id, opts) expects opts to be a table")
    end
    host_api.set_floating_pane_bounds(pane_id, opts.x, opts.y, opts.width, opts.height)
  end

  function hollow.term.move_pane(direction_or_opts, opts)
    local pane_id = nil
    local amount = nil
    local direction

    if type(direction_or_opts) == "table" then
      pane_id = direction_or_opts.pane_id or direction_or_opts.id
      direction = direction_or_opts.direction
      amount = direction_or_opts.amount
    else
      direction = direction_or_opts
      if opts ~= nil then
        if type(opts) ~= "table" then
          error("hollow.term.move_pane(direction, opts) expects opts to be a table")
        end
        pane_id = opts.pane_id or opts.id
        amount = opts.amount
      end
    end

    if type(direction) ~= "string" then
      error("hollow.term.move_pane(...) expects a direction string")
    end
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.move_pane(...) expects pane_id to be a number")
    end
    if amount ~= nil and type(amount) ~= "number" then
      error("hollow.term.move_pane(...) expects amount to be a number")
    end

    host_api.move_pane(pane_id, direction, amount or 0.08)
  end

  function hollow.term.close_pane(pane_id)
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.close_pane(pane_id?) expects pane_id to be a number")
    end
    if pane_id ~= nil and host_api.close_pane_by_id ~= nil then
      if not host_api.close_pane_by_id(pane_id) then
        error("unknown pane id: " .. tostring(pane_id))
      end
      return
    end
    host_api.close_pane()
  end

  function hollow.term.respawn_pane(pane_id)
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.respawn_pane(pane_id?) expects pane_id to be a number")
    end
    if host_api.respawn_pane == nil then
      return false, "unavailable"
    end
    return host_api.respawn_pane(pane_id)
  end

  function hollow.term.focus_pane(direction)
    if type(direction) ~= "string" then
      error("hollow.term.focus_pane(direction) expects a direction string")
    end
    host_api.focus_pane(direction)
  end

  function hollow.term.focus_pane_by_id(pane_id)
    if type(pane_id) ~= "number" then
      error("hollow.term.focus_pane_by_id(pane_id) expects a pane id")
    end
    if host_api.focus_pane_by_id == nil or not host_api.focus_pane_by_id(pane_id) then
      error("unknown pane id: " .. tostring(pane_id))
    end
  end

  function hollow.term.resize_pane(axis_or_direction, delta)
    if type(axis_or_direction) ~= "string" then
      error("hollow.term.resize_pane(axis_or_direction, delta) expects a string axis or direction")
    end
    if type(delta) ~= "number" then
      error("hollow.term.resize_pane(axis_or_direction, delta) expects a number delta")
    end

    local axis = axis_or_direction
    if axis_or_direction == "left" or axis_or_direction == "right" then
      axis = "horizontal"
    elseif axis_or_direction == "up" or axis_or_direction == "down" then
      axis = "vertical"
    end

    host_api.resize_pane(axis, delta)
  end

  function hollow.term.reload_config()
    if not host_api.reload_config() then
      error("hollow.term.reload_config() failed")
    end
  end

  function hollow.term.scroll(where)
    if type(where) ~= "string" then
      error("hollow.term.scroll(where) expects a string")
    end
    if where == "top" then
      host_api.scroll_active_top()
      return
    end
    if where == "bottom" then
      host_api.scroll_active_bottom()
      return
    end
    if where == "page-up" then
      host_api.scroll_active_page(-1)
      return
    end
    if where == "page-down" then
      host_api.scroll_active_page(1)
      return
    end
    error("unknown scroll target: " .. tostring(where))
  end

  function hollow.term.set_theme(name)
    if type(name) ~= "string" then
      error("hollow.term.set_theme(name) expects a string")
    end
    hollow.config.set({ theme = name })
  end

  return {
    domain_snapshot = domain_snapshot,
    pane_snapshot = pane_snapshot,
    workspace_snapshot = function(index)
      if hollow.term.workspaces ~= native_workspaces then
        return hollow.term.workspaces()[index + 1]
      end
      return workspace_snapshot(index)
    end,
    tab_snapshot = tab_snapshot,
    command_started = command_started,
    command_finished = command_finished,
    prompt_ready = prompt_ready,
    clear_running_command = function(pane_id)
      local command_state = command_states[pane_id]
      if command_state ~= nil then
        command_state.running = nil
        command_state.at_prompt = false
      end
      finish_run(pane_id, nil, "pane exited before command completion")
    end,
    forget_pane = function(pane_id)
      command_states[pane_id] = nil
      finish_run(pane_id, nil, "pane closed before command completion")
      -- The host also drops tags when the pane closes; this covers hosts
      -- without the tag bridge and keeps the Lua view consistent meanwhile.
      write_tags(pane_id, {})
    end,
  }
end

function hollow.term.run_domain_process(args, domain, opts)
  if type(args) ~= "table" then
    error("hollow.term.run_domain_process(args, domain?, opts?) expects args to be a table")
  end

  if domain == nil then
    local pane = hollow.term.current_pane()
    domain = pane and pane.domain or nil
  end

  if type(domain) ~= "string" or domain == "" then
    error("hollow.term.run_domain_process(args, domain?, opts?) could not resolve a domain")
  end

  return host_api.run_domain_process(domain, args, opts)
end

return M
