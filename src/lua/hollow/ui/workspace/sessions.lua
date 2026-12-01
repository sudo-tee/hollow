-- Persistent sessions shown in the workspace switcher. Local and WSL hosts
-- are listed whenever the switcher opens; SSH hosts only when asked, so
-- opening the switcher never starts remote traffic. Until then, SSH sessions
-- remembered from the last run are shown as "not connected" rows.
local M = {}

---@type Hollow
local hollow = _G.hollow

local domains = {}
local revision = 0
local resume = require("hollow.resume")
local util = require("hollow.util")

local function now()
  return util.host_now_ms(require("hollow.state").get().host_api)
end

local function timeout()
  return math.max(
    1000,
    math.min(
      300000,
      tonumber(require("hollow.state").get().ui.workspace_switcher.load_timeout_ms) or 15000
    )
  )
end

local function changed()
  revision = revision + 1
  hollow.events.emit("workspace:items_changed", { revision = revision })
end

local function local_kind(kind)
  return kind == "local" or kind == "wsl"
end

--- Persist domains that can own sessions, sorted, with their host kind.
local function persist_domains()
  local configured = hollow.config.get("domains")
  local pty = require("hollow.host.pty")
  local out = {}
  if type(configured) ~= "table" then
    return out
  end
  for name, config in pairs(configured) do
    if type(name) == "string" and type(config) == "table" and config.persist == true then
      local kind = pty.session_kind(name)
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

local function domain_state(name)
  domains[name] = domains[name] or { status = "idle", sessions = {}, pending = {} }
  return domains[name]
end

local resolve_wanted

--- List one domain's sessions. A list already in flight is not repeated.
function M.refresh(name)
  local entry = domain_state(name)
  if entry.status == "loading" then
    return
  end
  entry.status = "loading"
  entry.error = nil
  entry.started = now()
  entry.deadline = entry.started + timeout()
  entry.request = (entry.request or 0) + 1
  local request = entry.request
  local ok, queued, err = pcall(hollow.term.list_sessions, {
    domain = name,
    on_complete = function(result)
      if domains[name] ~= entry or entry.request ~= request or entry.status ~= "loading" then
        return
      end
      if result and result.success and type(result.sessions) == "table" then
        entry.status = "ready"
        entry.sessions = result.sessions
        entry.host = result.host
      else
        entry.status = "failed"
        entry.error = result and (result.error or result.status) or "unknown error"
      end
      changed()
      resolve_wanted(name, entry)
    end,
  })
  if not ok or not queued then
    entry.status = "failed"
    entry.error = tostring(ok and err or queued)
    resolve_wanted(name, entry)
  end
  changed()
end

--- True when some domain can list persistent sessions.
function M.enabled()
  return #persist_domains() > 0
end

--- Opening the switcher lists local hosts only; remote results stay cached.
function M.refresh_on_open()
  for _, domain in ipairs(persist_domains()) do
    if local_kind(domain.kind) then
      M.refresh(domain.name)
    end
  end
end

--- Re-list every host already loaded, plus local ones.
function M.refresh_all()
  for _, domain in ipairs(persist_domains()) do
    local entry = domains[domain.name]
    if local_kind(domain.kind) or (entry and entry.status ~= "idle") then
      M.refresh(domain.name)
    end
  end
end

function M.supports(name)
  for _, domain in ipairs(persist_domains()) do
    if domain.name == name then
      return true
    end
  end
  return false
end

function M.tick()
  for name, entry in pairs(domains) do
    if entry.status == "loading" and now() >= entry.deadline then
      entry.status, entry.error = "failed", "Connection timed out"
      changed()
      resolve_wanted(name, entry)
    end
  end
end

function M.status(name)
  return domains[name] and domains[name].status or "idle"
end

function M.loading()
  for _, entry in pairs(domains) do
    if entry.status == "loading" then
      return true
    end
  end
  return false
end

local function forget_row(domain, id)
  local entry = domains[domain]
  if not entry then
    return
  end
  for index = #entry.sessions, 1, -1 do
    if entry.sessions[index].id == id then
      table.remove(entry.sessions, index)
    end
  end
  changed()
end

local function first_cwd(session)
  local pane = type(session.panes) == "table" and session.panes[1] or nil
  return type(pane) == "table" and type(pane.cwd) == "string" and pane.cwd ~= "" and pane.cwd or nil
end

local function session_item(domain, session)
  local panes = type(session.panes) == "table" and #session.panes or 0
  local exited = 0
  for _, pane in ipairs(type(session.panes) == "table" and session.panes or {}) do
    if pane.exited then
      exited = exited + 1
    end
  end
  local badge = session.state == "recoverable" and "recoverable"
    or session.attached and "attached elsewhere"
    or (panes == 1 and "1 pane" or (panes .. " panes"))
  if exited > 0 then
    badge = badge .. ", " .. exited .. " exited"
  end
  local name = type(session.name) == "string" and session.name ~= "" and session.name
    or ("session " .. session.id:sub(1, 8))
  return {
    id = "session:" .. domain .. ":" .. session.id,
    name = name,
    cwd = first_cwd(session) or "Detached session",
    domain = domain,
    source = "session",
    is_open = false,
    is_active = false,
    has_bell = false,
    session_id = session.id,
    session_attached = session.attached == true,
    session_recoverable = session.state == "recoverable",
    session_badge = badge,
  }
end

local function status_item(domain, entry)
  local name, badge
  if entry.status == "loading" then
    name, badge = "Loading sessions…", "loading"
  elseif entry.status == "failed" then
    name, badge = "Sessions unavailable", "retry"
  elseif entry.status == "ready" then
    name = #entry.sessions == 0 and "No sessions" or "All sessions already open"
    badge = "refresh"
  else
    name, badge = "Load sessions", "remote"
  end
  return {
    id = "session-load:" .. domain,
    name = name,
    cwd = entry.status == "failed" and entry.error
      or (entry.status == "loading" and ("Connecting… " .. math.floor(
        (now() - entry.started) / 1000
      ) .. "s"))
      or ("Persistent sessions on " .. domain),
    domain = domain,
    source = "session_load",
    is_open = false,
    is_active = false,
    has_bell = false,
    session_badge = badge,
    load_state = entry.status,
  }
end

local remembered_items

local function remembered(domain)
  local ok, entries = pcall(function()
    return require("hollow.session_restore").remote_entries(domain)
  end)
  return ok and entries or {}
end

local function open_session_ids()
  local ids = {}
  for _, workspace in ipairs(hollow.term.workspaces and hollow.term.workspaces() or {}) do
    if type(workspace.session_id) == "string" then
      ids[workspace.session_id] = true
    end
  end
  return ids
end

local function remembered_item(domain, entry)
  return {
    id = "session-remembered:" .. domain .. ":" .. entry.id,
    name = entry.name or ("session " .. entry.id:sub(1, 8)),
    cwd = domain .. " · from last time; select to reconnect",
    domain = domain,
    source = "session",
    is_open = false,
    is_active = false,
    has_bell = false,
    session_id = entry.id,
    session_remembered = true,
    session_badge = "not connected",
  }
end

-- Remembered sessions of a host that is not listed, plus "Restore all".
remembered_items = function(items, domain, entry)
  local open = open_session_ids()
  local rows = {}
  for _, remembered_entry in ipairs(remembered(domain)) do
    if not open[remembered_entry.id] and not entry.pending[remembered_entry.id] then
      rows[#rows + 1] = remembered_item(domain, remembered_entry)
    end
  end
  if #rows > 1 then
    items[#items + 1] = {
      id = "session-restore-all:" .. domain,
      name = "Restore all " .. #rows .. " sessions",
      cwd = domain .. " · reconnect every session from last time",
      domain = domain,
      source = "session",
      is_open = false,
      is_active = false,
      has_bell = false,
      session_restore_all = true,
      session_badge = "restore",
    }
  end
  for _, row in ipairs(rows) do
    items[#items + 1] = row
  end
end

--- Switcher rows: detached sessions, then load/retry rows for hosts that are
--- not listed yet or failed.
function M.items()
  M.tick()
  local items = {}
  for _, domain in ipairs(persist_domains()) do
    local entry = domain_state(domain.name)
    if entry.status == "ready" then
      local before = #items
      for _, session in ipairs(entry.sessions) do
        if
          type(session) == "table"
          and type(session.id) == "string"
          and not session.open
          and not entry.pending[session.id]
        then
          items[#items + 1] = session_item(domain.name, session)
        end
      end
      if #items == before then
        items[#items + 1] = status_item(domain.name, entry)
      end
    elseif entry.status ~= "idle" or not local_kind(domain.kind) then
      if entry.status ~= "loading" and not local_kind(domain.kind) then
        remembered_items(items, domain.name, entry)
      end
      items[#items + 1] = status_item(domain.name, entry)
    end
  end
  return items
end

local function attach(item)
  local entry = domain_state(item.domain)
  entry.pending[item.session_id] = true
  changed()
  local opts = {
    domain = item.domain,
    trace_intent = item.session_recoverable and "recover" or nil,
    on_complete = function(result)
      entry.pending[item.session_id] = nil
      if result and result.success then
        forget_row(item.domain, item.session_id)
      elseif result and result.status == "session_not_found" then
        forget_row(item.domain, item.session_id)
      else
        changed()
      end
    end,
  }
  local ok
  if item.session_recoverable then
    ok = pcall(resume.recover, hollow, item.session_id, opts, entry.host)
  else
    ok = pcall(hollow.term.attach_session, item.session_id, opts)
  end
  if not ok then
    entry.pending[item.session_id] = nil
    changed()
  end
end

local function notify(message, level)
  hollow.ui.notify.show(message, { level = level or "info", title = "Session" })
end

--- Enter on a session row. Taking over another window's session asks first.
function M.activate(item)
  if item.source == "session_load" then
    M.refresh(item.domain)
    return false
  end
  if item.session_restore_all then
    require("hollow.session_restore").clear_notice()
    hollow.term.restore_sessions({ domain = item.domain })
    return true
  end
  if item.session_remembered then
    -- List first: the host decides whether it still exists or is attached
    -- elsewhere, and a take-over still asks.
    local entry = domain_state(item.domain)
    entry.wanted = item.session_id
    entry.pending[item.session_id] = true
    require("hollow.session_restore").clear_notice()
    notify("Connecting to " .. item.domain .. "…")
    M.refresh(item.domain)
    return true
  end
  if not item.session_attached then
    attach(item)
    return true
  end
  hollow.ui.confirm.open({
    title = "Take over session",
    prompt = item.name .. " is attached in another window. Take it over?",
    on_confirm = function(value)
      if value == true then
        attach(item)
      end
    end,
  })
  return true
end

resolve_wanted = function(domain, entry)
  local id = entry.wanted
  if id == nil or entry.status == "loading" then
    return
  end
  entry.wanted = nil
  entry.pending[id] = nil
  if entry.status ~= "ready" then
    notify("Could not reach " .. domain .. ": " .. tostring(entry.error), "warn")
    changed()
    return
  end
  for _, session in ipairs(entry.sessions) do
    if type(session) == "table" and session.id == id then
      if not session.open then
        M.activate(session_item(domain, session))
      end
      return
    end
  end
  pcall(function()
    require("hollow.session_restore").forget(domain, id)
  end)
  notify("Session " .. id:sub(1, 8) .. " on " .. domain .. " has ended.")
  changed()
end

--- Kill a session row after confirmation.
function M.kill(item)
  if item.session_restore_all then
    return
  end
  hollow.ui.confirm.open({
    title = "Kill session",
    prompt = "Kill " .. item.name .. " and every process in it?",
    on_confirm = function(value)
      if value ~= true then
        return
      end
      local queued, err = hollow.term.kill_session(item.session_id, {
        domain = item.domain,
        on_complete = function(result)
          if result and result.success then
            forget_row(item.domain, item.session_id)
            return
          end
          local reason = result and (result.remote or result.error) or "unknown error"
          if result and result.outcome == "uncertain" then
            reason = reason .. "; it may have ended, refresh to check"
          end
          hollow.ui.notify.show("Could not kill " .. item.name .. ": " .. tostring(reason), {
            level = "warn",
            title = "Session",
          })
          M.refresh(item.domain)
        end,
      })
      if not queued then
        hollow.ui.notify.show("Could not kill " .. item.name .. ": " .. tostring(err), {
          level = "warn",
          title = "Session",
        })
      end
    end,
  })
end

--- Test hook: drop cached host state.
function M._reset()
  domains = {}
  revision = 0
end

return M
