---@type HollowWorkspaceNamespace
local M = {}

---@type Hollow
local hollow = _G.hollow
local host_api = assert(rawget(_G, "host_api"), "global host_api bridge is missing")
local async = require("hollow.async")
local json = require("hollow.json")
local util = require("hollow.util")

M.discovery = require("hollow.workspace.discovery")
M.prompts = require("hollow.ui.workspace.prompts")

function M.project_on_complete(cwd, domain)
  return require("hollow.workspace.project").on_complete(cwd, domain)
end

function M.set_color_resolver(resolver)
  require("hollow.ui.workspace_color").set(resolver)
end

--- Persistent sessions remembered across launches.
M.sessions = {}

function M.sessions.recover(session_id, opts, expected_host)
  return require("hollow.resume").recover(hollow, session_id, opts, expected_host)
end

--- Return remembered remote sessions for a domain without contacting its host.
function M.sessions.remote_entries(domain)
  return require("hollow.session_restore").remote_entries(domain)
end

--- Forget a remembered session. A nil domain matches every domain.
function M.sessions.forget(domain, id)
  return require("hollow.session_restore").forget(domain, id)
end

--- Clear the persistent-session restore notification.
function M.sessions.clear_notice()
  return require("hollow.session_restore").clear_notice()
end

--- Host kind that can own persistent sessions in `domain`, or nil.
function M.session_kind(domain)
  local pty = require("hollow.host.pty")
  return pty.session_kind(domain)
end

--- Persistent-session domains sorted by name, with their owning host kind.
function M.persist_domains()
  local configured = hollow.config.get("domains")
  local out = {}
  if type(configured) ~= "table" then
    return out
  end
  for name, config in pairs(configured) do
    if type(name) == "string" and type(config) == "table" and config.persist == true then
      local kind = M.session_kind(name)
      if kind ~= nil then
        out[#out + 1] = { name = name, kind = kind }
      end
    end
  end
  table.sort(out, function(a, b)
    return a.name < b.name
  end)
  return out
end

local function trim_string(value)
  if type(value) ~= "string" then
    return ""
  end
  return value:match("^%s*(.-)%s*$") or ""
end

local function normalize_base_dir(base_dir)
  base_dir = trim_string(base_dir)
  if base_dir == "" then
    return nil
  end
  if util.basename(base_dir) == ".hollow" then
    return util.basepath(base_dir)
  end
  return base_dir
end

local function shell_quote(value)
  value = trim_string(value)
  return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function strip_cwd_prefix(command, cwd)
  if type(command) ~= "string" or type(cwd) ~= "string" then
    return command
  end

  local prefix = "cd -- " .. shell_quote(cwd) .. " && "
  while command:sub(1, #prefix) == prefix do
    command = command:sub(#prefix + 1)
  end
  return command
end

local function normalize_command(command)
  if command == nil then
    return nil
  end
  if type(command) ~= "string" then
    return command
  end
  return trim_string(command) ~= "" and command or nil
end

---@param pane HollowWorkspaceBootstrapPane
---@return boolean
local function lua_module(pane)
  return pane.lua or (pane.kind == "lua" and pane.module) or nil
end

local function is_floating(pane)
  return pane.floating == true or pane.minimized == true or pane.split_from ~= nil
end

local function can_reuse_current_pane(pane)
  local current_pane = hollow.term.current_pane()
  if current_pane == nil or current_pane.kind == "lua" or lua_module(pane) then
    return false
  end
  if current_pane.is_floating and not is_floating(pane) then
    return false
  end
  if pane.cwd ~= nil and current_pane.cwd ~= pane.cwd then
    return false
  end
  if pane.domain ~= nil and current_pane.domain ~= pane.domain then
    return false
  end
  return true
end

---@param pane HollowWorkspaceBootstrapPane
local function send_startup_commands(pane)
  if pane.command ~= nil then
    hollow.term.send_text(pane.command .. "\r")
  end
end

local function normalize_tags(value)
  if value == nil then
    return nil
  end
  if type(value) == "string" then
    local trimmed = trim_string(value)
    return trimmed ~= "" and { trimmed } or nil
  end
  if type(value) ~= "table" then
    return nil
  end
  local tags = hollow
    .tbl(value)
    :filter_map(function(tag)
      local trimmed = trim_string(tag)
      return trimmed ~= "" and trimmed or nil
    end)
    :get()
  return #tags > 0 and tags or nil
end

local function normalize_relative_path(base_dir, value)
  value = trim_string(value)
  if value == "" then
    return nil
  end

  if value == "." then
    return normalize_base_dir(base_dir)
  end

  local normalized = util.normalize_path(value)
  if normalized == nil then
    return value
  end

  if
    normalized:match("^%a:[/\\]")
    or normalized:sub(1, 1) == "/"
    or normalized:sub(1, 2) == "\\\\"
  then
    return normalized
  end

  if base_dir == nil or base_dir == "" then
    return normalized
  end

  return util.join_path(base_dir, normalized)
end

---@param base_dir string|nil
---@param pane HollowWorkspaceBootstrapPane
---@return HollowWorkspaceBootstrapPane
local function clone_with_resolved_paths(base_dir, pane)
  local copy = util.clone_value(pane)
  copy.cwd = normalize_relative_path(base_dir, copy.cwd)
  copy.command = normalize_command(strip_cwd_prefix(copy.command, copy.cwd))
  copy.tags = normalize_tags(copy.tags or copy.tag)
  copy.tag = nil
  return copy
end

local function is_main_pane(value)
  return value == true
end

local function select_main_pane(current, pane_id, pane)
  if not is_main_pane(pane.main or pane.default) then
    return current
  end
  if current ~= nil then
    error("workspace spec may only mark one pane as main/default")
  end
  if pane_id == nil then
    error("workspace bootstrap could not resolve main/default pane")
  end
  return pane_id
end

local function pane_opts(pane, tab_layout)
  local opts = {}
  if pane.cwd ~= nil then
    opts.cwd = pane.cwd
  end
  if pane.domain ~= nil then
    opts.domain = pane.domain
  end
  if pane.command ~= nil then
    opts.command = pane.command
  end
  if pane.command_mode ~= nil then
    opts.command_mode = pane.command_mode
  end
  if pane.close_on_exit ~= nil then
    opts.close_on_exit = pane.close_on_exit == true
  end
  if pane.split_from ~= nil then
    opts.floating = false
  elseif pane.floating ~= nil or pane.minimized == true then
    opts.floating = is_floating(pane)
  end
  if pane.fullscreen ~= nil then
    opts.fullscreen = pane.fullscreen == true
  end
  if pane.x ~= nil then
    opts.x = pane.x
  end
  if pane.y ~= nil then
    opts.y = pane.y
  end
  if pane.width ~= nil then
    opts.width = pane.width
  end
  if pane.height ~= nil then
    opts.height = pane.height
  end
  if pane.size ~= nil and opts.ratio == nil then
    opts.ratio = pane.size
  end
  if pane.edge ~= nil then
    opts.edge = pane.edge
  else
    opts.direction = pane.direction or tab_layout
  end
  return opts
end

-- Edge panes wrap the tiled tree. Build floats last so ordinary splits
-- target the tiled tree instead of the most recently created floating frame.
local function ordered_tab_panes(panes)
  local tiled, edges, floating = {}, {}, {}
  for index, pane in ipairs(panes) do
    local entry = { index = index, pane = pane }
    if is_floating(pane) then
      floating[#floating + 1] = entry
    elseif pane.edge ~= nil and not lua_module(pane) then
      edges[#edges + 1] = entry
    else
      tiled[#tiled + 1] = entry
    end
  end
  for _, pane in ipairs(edges) do
    tiled[#tiled + 1] = pane
  end
  for _, pane in ipairs(floating) do
    tiled[#tiled + 1] = pane
  end
  return tiled
end

local function create_lua_leaf(pane, tab_layout, placement, name, resolve)
  local opts = pane_opts(pane, tab_layout)
  opts.module, opts.args, opts.title = lua_module(pane), pane.args, pane.title
  opts.edge, opts.direction = nil, pane.direction or tab_layout
  opts.ratio = pane.ratio or opts.ratio
  opts.on_complete = resolve
  local instance = hollow.ui.pane._create(opts, placement, name)
  if not instance then
    resolve({ success = false })
  end
end

-- Restore one dock leaf; an occupied slot (e.g. a global dock that an earlier
-- workspace already restored) is skipped rather than failing the bootstrap.
local function bootstrap_dock(leaf, base_dir, scope)
  if type(leaf) ~= "table" or leaf.edge == nil then
    return nil
  end
  local workspace = hollow.term.current_workspace()
  for _, docked in ipairs(hollow.term.docks()) do
    local dock = docked.dock
    if
      dock.edge == leaf.edge
      and dock.scope == scope
      and (scope == "global" or dock.workspace_id == (workspace and workspace.id))
    then
      return nil
    end
  end
  local pane = clone_with_resolved_paths(base_dir, leaf)
  local result = async.await(function(resolve)
    if lua_module(pane) then
      local opts = pane_opts(pane, nil)
      opts.module, opts.args, opts.title = lua_module(pane), pane.args, pane.title
      opts.direction, opts.dock, opts.on_complete = nil, scope, resolve
      if not hollow.ui.pane._create(opts, "split", nil) then
        resolve({ success = false })
      end
    else
      local opts = pane_opts(pane, nil)
      opts.dock, opts.on_complete = scope, resolve
      hollow.term.split_pane(opts)
    end
  end)
  if result == nil or result.success ~= true then
    hollow.log("workspace bootstrap dock failed edge=", leaf.edge, "scope=", scope)
    return nil
  end
  if pane.tags ~= nil then
    hollow.term.set_pane_tags(pane.tags, result.pane_id)
  end
  if pane.hidden == true then
    hollow.term.set_pane_visible(result.pane_id, false)
  end
  async.next_tick()
  return select_main_pane(nil, result.pane_id, pane)
end

---@param tab HollowWorkspaceBootstrapTab
---@param base_dir string|nil
---@param is_first_tab boolean
---@param reuse_existing boolean
---@param workspace_name string|nil
---@param minimized integer[]
---@return integer|nil
local function bootstrap_tab(tab, base_dir, is_first_tab, reuse_existing, workspace_name, minimized)
  local panes = ordered_tab_panes(type(tab.panes) == "table" and tab.panes or {})
  if #panes == 0 then
    return nil
  end

  local tab_start_ms = host_api.now_ms and host_api.now_ms() or nil

  local first = clone_with_resolved_paths(base_dir, panes[1].pane)
  local main_pane_id = nil
  local first_pane_id = nil
  local reuse_first_pane = is_first_tab and reuse_existing == true and can_reuse_current_pane(first)
  if lua_module(first) then
    local result = async.await(function(resolve)
      create_lua_leaf(
        first,
        tab.layout,
        is_first_tab and not reuse_existing and "workspace" or "tab",
        is_first_tab and (workspace_name or tab.name) or tab.name,
        resolve
      )
    end)
    if not result or not result.success then
      error("workspace bootstrap Lua pane failed")
    end
    first_pane_id = result.pane_id
    main_pane_id = select_main_pane(main_pane_id, first_pane_id, first)
    async.next_tick()
  elseif reuse_first_pane then
    if first.cwd ~= nil then
      hollow.term.set_workspace_default_cwd(first.cwd)
    end
    local current_pane = hollow.term.current_pane()
    first_pane_id = current_pane and current_pane.id or nil
    main_pane_id = select_main_pane(main_pane_id, first_pane_id, first)
    async.next_tick()
  else
    local create_start_ms = host_api.now_ms and host_api.now_ms() or nil
    local result = async.await(function(resolve)
      local create = is_first_tab and hollow.term.new_workspace or hollow.term.new_tab
      create({
        cwd = first.cwd,
        domain = first.domain,
        command = first.command,
        name = is_first_tab and tab.name or nil,
        on_complete = resolve,
      })
    end)
    local create_end_ms = host_api.now_ms and host_api.now_ms() or nil
    if create_start_ms ~= nil and create_end_ms ~= nil then
      hollow.log(
        "workspace bootstrap create waited_ms=",
        create_end_ms - create_start_ms,
        "first_tab=",
        is_first_tab == true
      )
    end
    if result == nil or result.success ~= true then
      error("workspace bootstrap " .. (is_first_tab and "new_workspace" or "new_tab") .. " failed")
    end
    local current_pane = hollow.term.current_pane()
    first_pane_id = current_pane and current_pane.id or nil
    main_pane_id = select_main_pane(main_pane_id, first_pane_id, first)
    async.next_tick()
  end

  if first.tags ~= nil then
    hollow.term.set_pane_tags(first.tags)
  end

  if reuse_first_pane then
    send_startup_commands(first)
  end

  -- Terminal new_tab/new_workspace doesn't accept split placement options.
  if first_pane_id ~= nil and not lua_module(first) and is_floating(first) then
    hollow.term.set_pane_floating(first_pane_id, true)
    if first.x ~= nil or first.y ~= nil or first.width ~= nil or first.height ~= nil then
      hollow.term.set_floating_pane_bounds(first_pane_id, first)
    end
    async.next_tick()
  end

  if not is_first_tab and trim_string(tab.name) ~= "" then
    hollow.term.set_title(tab.name)
  end

  -- Hide only after the whole tab exists: later splits target the active pane,
  -- and hiding a pane moves focus away from it.
  local hidden_pane_ids = {}
  local pane_ids = { [panes[1].index] = first_pane_id }
  if first.hidden == true and first_pane_id ~= nil then
    hidden_pane_ids[#hidden_pane_ids + 1] = first_pane_id
  elseif first.minimized == true and first_pane_id ~= nil then
    minimized[#minimized + 1] = first_pane_id
  end

  for index = 2, #panes do
    local entry = panes[index]
    local pane = clone_with_resolved_paths(base_dir, entry.pane)
    if pane.split_from ~= nil then
      hollow.term.focus_pane_by_id(assert(pane_ids[pane.split_from]))
    end
    hollow.log("Creating pane with options: ", pane)
    local opts = pane_opts(pane, tab.layout)

    local split_start_ms = host_api.now_ms and host_api.now_ms() or nil
    local result = async.await(function(resolve)
      if lua_module(pane) then
        create_lua_leaf(pane, tab.layout, "split", nil, resolve)
      else
        opts.on_complete = resolve
        hollow.term.split_pane(opts)
      end
    end)
    local split_end_ms = host_api.now_ms and host_api.now_ms() or nil
    if split_start_ms ~= nil and split_end_ms ~= nil then
      hollow.log(
        "workspace bootstrap split waited_ms=",
        split_end_ms - split_start_ms,
        "index=",
        index
      )
    end

    if result == nil or result.success ~= true then
      error("workspace bootstrap split_pane failed")
    end
    pane_ids[entry.index] = result.pane_id
    if pane.tags ~= nil then
      hollow.term.set_pane_tags(pane.tags, result.pane_id)
    end
    if pane.hidden == true then
      hidden_pane_ids[#hidden_pane_ids + 1] = result.pane_id
    elseif pane.minimized == true then
      minimized[#minimized + 1] = result.pane_id
    end
    main_pane_id = select_main_pane(main_pane_id, result.pane_id, pane)
    async.next_tick()
  end

  for _, pane_id in ipairs(hidden_pane_ids) do
    hollow.term.set_pane_visible(pane_id, false)
  end

  local tab_end_ms = host_api.now_ms and host_api.now_ms() or nil
  if tab_start_ms ~= nil and tab_end_ms ~= nil then
    hollow.log(
      "workspace bootstrap tab total_ms=",
      tab_end_ms - tab_start_ms,
      "panes=",
      #panes,
      "first_tab=",
      is_first_tab == true
    )
  end

  return main_pane_id
end

local function workspace_spec_name(spec, fallback)
  local value = trim_string(type(spec) == "table" and spec.name or nil)
  if value ~= "" then
    return value
  end
  return fallback
end

local function validate_spec(spec)
  if type(spec) ~= "table" then
    error("workspace spec must be a table")
  end
  if spec.tabs ~= nil and type(spec.tabs) ~= "table" then
    error("workspace spec tabs must be a table")
  end
  for _, key in ipairs({ "docks", "global_docks" }) do
    if spec[key] ~= nil and type(spec[key]) ~= "table" then
      error("workspace spec " .. key .. " must be a table")
    end
    for _, leaf in ipairs(spec[key] or {}) do
      local edge = type(leaf) == "table" and leaf.edge or nil
      if edge ~= "left" and edge ~= "right" and edge ~= "top" and edge ~= "bottom" then
        error("workspace spec " .. key .. " entries need edge left|right|top|bottom")
      end
    end
  end
  for _, tab in ipairs(spec.tabs or {}) do
    local panes = type(tab) == "table" and type(tab.panes) == "table" and tab.panes or {}
    for index, pane in ipairs(panes) do
      if type(pane) == "table" and pane.split_from ~= nil then
        local source = pane.split_from
        assert(
          type(source) == "number"
            and source % 1 == 0
            and source >= 1
            and source < index
            and type(panes[source]) == "table"
            and is_floating(panes[source])
            and pane.edge == nil,
          "workspace split_from must refer to an earlier floating pane in the same tab"
        )
      end
      if type(pane) == "table" and (pane.lua ~= nil or pane.kind == "lua") then
        local module = lua_module(pane)
        assert(
          type(module) == "string" and module ~= "" and not module:find("\0", 1, true),
          "workspace Lua leaf requires a factory name"
        )
        assert(pane.args == nil or type(pane.args) == "table", "workspace Lua args must be a table")
      end
    end
  end
end

---@param spec HollowWorkspaceBootstrapSpec
---@param opts? { base_dir?: string, name?: string, replace_current?: boolean }
---@return HollowWorkspaceSnapshot|nil
function M.bootstrap(spec, opts)
  opts = opts or {}
  validate_spec(spec)

  local tabs = spec.tabs or {}
  if #tabs == 0 then
    return nil
  end

  local base_dir = normalize_base_dir(opts.base_dir)
  local workspace_name = trim_string(opts.name)
  if workspace_name == "" then
    workspace_name = workspace_spec_name(spec, nil)
  end
  local existing_workspaces = hollow.term.workspaces()
  local previous_workspace = hollow.term.current_workspace()
  local reuse_existing = not (
    opts.replace_current == true
    and #existing_workspaces == 1
    and previous_workspace ~= nil
  )

  local function finish()
    if opts.replace_current == true and #existing_workspaces == 1 and previous_workspace ~= nil then
      local current_workspace = hollow.term.current_workspace()
      if current_workspace ~= nil and current_workspace.index ~= previous_workspace.index then
        hollow.term.switch_workspace(previous_workspace.index)
        hollow.term.close_workspace()
      end
    end
  end

  async.run(function()
    local main_pane_id = nil
    local minimized = {}
    for index, tab in ipairs(tabs) do
      local tab_main_pane_id =
        bootstrap_tab(tab, base_dir, index == 1, reuse_existing, workspace_name, minimized)
      if tab_main_pane_id ~= nil then
        if main_pane_id ~= nil then
          error("workspace spec may only mark one pane as main/default")
        end
        main_pane_id = tab_main_pane_id
      end
    end
    local tab_pane = hollow.term.current_pane()
    local docked = false
    for _, entry in ipairs({ { spec.docks, "workspace" }, { spec.global_docks, "global" } }) do
      for _, leaf in ipairs(entry[1] or {}) do
        docked = true
        local dock_main = bootstrap_dock(leaf, base_dir, entry[2])
        if dock_main ~= nil then
          if main_pane_id ~= nil then
            error("workspace spec may only mark one pane as main/default")
          end
          main_pane_id = dock_main
        end
      end
    end
    -- New docks take focus; keep it on the tab unless a dock is the main pane.
    if docked and main_pane_id == nil and tab_pane ~= nil then
      main_pane_id = tab_pane.id
    end
    if main_pane_id ~= nil then
      hollow.term.focus_pane_by_id(main_pane_id)
    end
    -- Keep the last tab's active pane available until dock creation has finished.
    for _, pane_id in ipairs(minimized) do
      hollow.term.set_pane_minimized(pane_id, true)
    end
    finish()
  end)

  return hollow.term.current_workspace()
end

---@param path string
---@return HollowWorkspaceBootstrapSpec
function M.load(path)
  if type(path) ~= "string" or path == "" then
    error("hollow.workspace.load(path) expects a path string")
  end
  local text = host_api.read_file(path)
  local spec = json.decode(text)
  validate_spec(spec)
  spec._path = path
  return spec
end

-- Read-only host integration. Loading never selects a pane backend or executes
-- commands from the spec; callers must explicitly choose bootstrap policy.
---@param host HollowAgentHost
---@param path string
---@param opts? { max_bytes?: integer }
---@return HollowPromise<HollowWorkspaceBootstrapSpec>
function M.load_host(host, path, opts)
  if type(host) ~= "table" or type(host.fs) ~= "table" or type(host.fs.read) ~= "function" then
    error("hollow.workspace.load_host(host, path) expects a ready host")
  end
  if type(path) ~= "string" or path == "" or path:find("\0", 1, true) then
    error("hollow.workspace.load_host(host, path) expects a nonempty NUL-free path")
  end
  if opts == nil then
    opts = {}
  end
  if type(opts) ~= "table" then
    error("load_host options must be a table")
  end
  local maximum = opts.max_bytes
  if maximum == nil then
    maximum = 1048576
  end
  if
    type(maximum) ~= "number"
    or maximum ~= maximum
    or maximum % 1 ~= 0
    or maximum < 1
    or maximum > 1048576
  then
    error("load_host max_bytes must be an integer from 1 to 1048576")
  end
  local resolve, reject
  local promise = async.promise(function(r, j)
    resolve, reject = r, j
  end)
  local settled, active, offset, chunks = false, nil, 0, {}
  local function fail(err)
    if settled then
      return
    end
    settled, chunks = true, nil
    reject(type(err) == "table" and err or { code = "io_error", message = tostring(err) })
  end
  function promise:cancel()
    if settled then
      return false
    end
    if active and active.cancel then
      pcall(active.cancel, active)
    end
    fail({ code = "cancelled", message = "workspace host load cancelled" })
    return true
  end
  local function read_page()
    if settled then
      return
    end
    -- One extra byte distinguishes an exactly-full file from truncation. Never
    -- accept a valid JSON prefix of an oversized file as a complete document.
    local limit = math.min(16384, maximum - offset + 1)
    local ok, request = pcall(host.fs.read, path, { offset = offset, limit = limit })
    if not ok then
      fail(request)
      return
    end
    if type(request) ~= "table" or type(request.next) ~= "function" then
      fail({ code = "io_error", message = "host read did not return a promise" })
      return
    end
    active = request
    request:next(function(page)
      active = nil
      if settled then
        return
      end
      if
        type(page) ~= "table"
        or type(page.bytes) ~= "string"
        or type(page.eof) ~= "boolean"
        or #page.bytes > limit
        or (#page.bytes == 0 and not page.eof)
      then
        fail({ code = "io_error", message = "invalid workspace host read page" })
        return
      end
      offset = offset + #page.bytes
      if offset > maximum then
        fail({ code = "resource_exhausted", message = "workspace file exceeds max_bytes" })
        return
      end
      chunks[#chunks + 1] = page.bytes
      if not page.eof then
        host_api.defer(read_page)
        return
      end
      local valid, spec = pcall(function()
        local value = json.decode(table.concat(chunks))
        validate_spec(value)
        value._path = path
        return value
      end)
      if not valid then
        fail({ code = "invalid_argument", message = tostring(spec) })
        return
      end
      settled, chunks = true, nil
      resolve(spec)
    end, fail)
  end
  host_api.defer(read_page)
  return promise
end

---@param path string
---@param opts? { base_dir?: string, name?: string, replace_current?: boolean }
---@return HollowWorkspaceSnapshot|nil
function M.load_and_bootstrap(path, opts)
  local spec = M.load(path)
  opts = opts or {}
  opts.base_dir = normalize_base_dir(opts.base_dir or util.basepath(path))
  opts.name = opts.name or workspace_spec_name(spec, util.basename(util.basepath(path) or path))
  return M.bootstrap(spec, opts)
end

local function export_leaf(pane)
  local leaf = {
    tags = pane.tags ~= nil and #pane.tags > 0 and util.clone_value(pane.tags) or nil,
    direction = pane.direction,
    size = pane.split_ratio,
    main = pane.is_focused == true or nil,
    floating = pane.is_floating == true or nil,
    minimized = pane.is_minimized == true or nil,
    hidden = pane.is_hidden == true or nil,
  }
  for key, value in pairs(pane.floating_bounds or {}) do
    leaf[key] = value
  end
  if pane.kind == "lua" then
    if not pane.module then
      return nil
    end
    leaf.lua = pane.module
    leaf.args = util.clone_value(pane.args or {})
    leaf.title = pane.title
    leaf.fullscreen = pane.is_maximized == true or nil
  else
    leaf.cwd = pane.cwd ~= "" and pane.cwd or nil
    leaf.domain = pane.domain
    leaf.command = normalize_command(strip_cwd_prefix(pane.foreground_process, pane.cwd))
    if not pane.is_floating then
      leaf.edge = pane.edge
    end
  end
  return leaf
end

local function export_dock(pane)
  local leaf = export_leaf(pane)
  if leaf == nil then
    return nil
  end
  leaf.direction, leaf.floating, leaf.fullscreen, leaf.minimized = nil, nil, nil, nil
  leaf.edge, leaf.size = pane.dock.edge, pane.dock.ratio
  return leaf
end

-- Remove leaves that cannot be exported (anonymous Lua panes) and collapse
-- their dividers. Keep the leftmost surviving leaf as each subtree's anchor.
local function export_floating_tree(node, leaves)
  if type(node) == "number" then
    local leaf = leaves[node]
    leaves[node] = nil
    return leaf and { anchor = leaf } or nil
  end
  local first = export_floating_tree(node.first, leaves)
  local second = export_floating_tree(node.second, leaves)
  if first and second then
    return {
      anchor = first.anchor,
      first = first,
      second = second,
      direction = node.direction,
      size = node.size,
    }
  end
  return first or second
end

local function append_floating_splits(panes, tree, source)
  if tree.second == nil then
    return
  end
  local second = tree.second.anchor
  second.split_from, second.direction, second.size = source, tree.direction, tree.size
  local second_index = #panes + 1
  panes[second_index] = second
  append_floating_splits(panes, tree.first, source)
  append_floating_splits(panes, tree.second, second_index)
end

local function export_tab_panes(tab)
  local leaves, trees, panes = {}, {}, {}
  for _, pane in ipairs(tab.panes or {}) do
    leaves[pane.id] = export_leaf(pane)
  end
  for _, pane in ipairs(tab.panes or {}) do
    if pane.is_floating and host_api.get_pane_content then
      local content = host_api.get_pane_content(pane.id, true)
      if content and content.floating_tree then
        trees[pane.id] = export_floating_tree(content.floating_tree, leaves)
      end
    end
  end
  for _, pane in ipairs(tab.panes or {}) do
    local tree = trees[pane.id]
    if tree then
      panes[#panes + 1] = tree.anchor
      append_floating_splits(panes, tree, #panes)
    else
      panes[#panes + 1] = leaves[pane.id]
    end
  end
  return panes
end

--- Workspace docks export under `docks`; global docks, which belong to the
--- window rather than the workspace, under `global_docks`.
---@return HollowWorkspaceBootstrapSpec
function M.export_current()
  local workspace = hollow.term.current_workspace()
  local tabs = {}
  for _, tab in ipairs(hollow.term.tabs()) do
    local panes = export_tab_panes(tab)
    if #panes > 0 then
      tabs[#tabs + 1] = { name = tab.title, panes = panes }
    end
  end
  local docks, global_docks = {}, {}
  for _, pane in ipairs(hollow.term.docks()) do
    local scope = pane.dock.scope
    if scope == "global" then
      global_docks[#global_docks + 1] = export_dock(pane)
    elseif workspace and pane.dock.workspace_id == workspace.id then
      docks[#docks + 1] = export_dock(pane)
    end
  end
  return {
    name = workspace and workspace.name or nil,
    tabs = tabs,
    docks = #docks > 0 and docks or nil,
    global_docks = #global_docks > 0 and global_docks or nil,
  }
end

---@param path string
---@return string
function M.export_to(path)
  if type(path) ~= "string" or path == "" then
    error("hollow.workspace.export_to(path) expects a path string")
  end
  local encoded = json.encode(M.export_current())
  host_api.write_file(path, encoded .. "\n")
  return path
end

---@param dir string|nil
---@return string|nil
function M.project_local_path(dir)
  dir = trim_string(dir)
  if dir == "" then
    local pane = hollow.term.current_pane()
    dir = trim_string(pane and pane.cwd)
  end
  if dir == "" then
    return nil
  end
  local path = util.join_path(dir, ".hollow", "workspace.json")
  local pane = hollow.term.current_pane()
  if pane and pane.domain ~= nil then
    local domain_name = pane.domain
    local config = hollow.config.snapshot()
    local domains = type(config.domains) == "table" and config.domains or {}
    local domain_cfg = domains[domain_name]
    local host = type(domain_cfg) == "table" and domain_cfg.host
    local distro = (type(host) == "table" and host.type == "wsl" and host.distro)
      or (type(domain_cfg) == "table" and domain_cfg.wsl_distro)
      or domain_name
    if distro then
      return util.linux_to_wsl_unc_path(path, distro) or path
    end
  end
  return path
end

local function default_layout_path(name)
  name = trim_string(name)
  if name == "" then
    return nil
  end

  if name:sub(-5) == ".json" or name:find("/", 1, true) or name:find("\\", 1, true) then
    return name
  end

  local config_path = host_api.default_config_path()
  if type(config_path) ~= "string" or config_path == "" then
    return nil
  end
  local config_dir = util.basepath(config_path)
  if config_dir == nil then
    return nil
  end
  local default_path = util.join_path(config_dir, "layouts", name .. ".json")
  hollow.log("Resolving default layout path: " .. default_path)
  return default_path
end

---@return string|nil
function M.resolve_auto_bootstrap_path()
  local config = hollow.config.snapshot()
  local workspace_cfg = type(config.workspace) == "table" and config.workspace or {}
  local mode = trim_string(workspace_cfg.auto_bootstrap)
  if mode ~= "always" then
    return nil
  end

  local project_path = M.project_local_path()
  if project_path ~= nil and host_api.path_exists(project_path) then
    return project_path
  end

  local default_layout = trim_string(workspace_cfg.default_layout)
  if default_layout ~= "" then
    local resolved = default_layout_path(default_layout)
    if resolved ~= nil and host_api.path_exists(resolved) then
      hollow.log("Auto-bootstrap default layout found: " .. resolved)
      return resolved
    end
  end

  return nil
end

---@return boolean
function M.auto_bootstrap()
  local path = M.resolve_auto_bootstrap_path()
  if path == nil then
    return false
  end

  M.load_and_bootstrap(path, { replace_current = true })
  return true
end

function M.auto_bootstrap_deferred()
  host_api.defer(function()
    M.auto_bootstrap()
  end)
end

local function active_pane_guard()
  local workspace = hollow.term.current_workspace()
  local pane = hollow.term.current_pane()
  return function()
    local current_workspace = hollow.term.current_workspace()
    local current_pane = hollow.term.current_pane()
    return workspace
      and current_workspace
      and workspace.id == current_workspace.id
      and pane
      and current_pane
      and pane.id == current_pane.id
  end
end

local function read_bootstrap_layout(path, descriptor, still_current)
  if path == nil or not still_current() then
    return nil
  end
  local connection, release = require("hollow.workspace.hosts").acquire(descriptor)
  local connected, host = pcall(connection.await, connection)
  if not connected then
    release()
    error(host)
  end

  local ok, layout = pcall(function()
    if still_current() then
      return M.load_host(host, path):await()
    end
  end)
  release()
  if ok then
    return layout
  end
  if type(layout) == "table" and layout.code == "not_found" then
    return nil
  end
  error(layout)
end

-- Guest project paths belong to the terminal domain's host, never the client.
---@param dir string|nil
---@param domain string|nil
---@return HollowPromise<boolean>
function M.bootstrap_project_async(dir, domain)
  local pane = hollow.term.current_pane()
  local config = hollow.config.snapshot()
  domain = domain or (pane and pane.domain) or config.default_domain
  local domain_cfg = (config.domains or {})[domain] or {}
  local descriptor = require("hollow.host.pty").descriptor(domain, domain_cfg.shell or config.shell)
  dir = trim_string(dir)
  if dir == "" then
    dir = trim_string(pane and pane.cwd)
  end
  local project_path = dir ~= "" and util.join_path(dir, ".hollow", "workspace.json") or nil
  local still_current = active_pane_guard()

  return async.promise(function(resolve, reject)
    async.run(function()
      local ok, result = pcall(function()
        local path = project_path
        local layout = read_bootstrap_layout(path, descriptor, still_current)
        if layout == nil then
          path = default_layout_path((config.workspace or {}).default_layout)
          layout = read_bootstrap_layout(path, nil, still_current)
        end
        if layout == nil or not still_current() then
          return false
        end
        M.bootstrap(layout, {
          base_dir = normalize_base_dir(util.basepath(path)),
          replace_current = false,
        })
        return true
      end)
      if ok then
        resolve(result)
      else
        reject(result)
      end
    end)
  end)
end

---@param dir string|nil
---@return boolean
function M.bootstrap_project(dir)
  local path = M.project_local_path(dir)
  if path == nil or not host_api.path_exists(path) then
    local config = hollow.config.snapshot()
    local workspace_cfg = type(config.workspace) == "table" and config.workspace or {}
    path = default_layout_path(workspace_cfg.default_layout)
    if path == nil or not host_api.path_exists(path) then
      return false
    end
  end

  M.load_and_bootstrap(path, { replace_current = false })
  return true
end

return M
