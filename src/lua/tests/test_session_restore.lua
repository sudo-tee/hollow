local harness = require("tests.harness")

local FILE = "/tmp/hollow-test-data/sessions.json"

describe("session restore", function()
  local env
  local hollow
  local restore
  local calls

  local function remembered(entries, active)
    env.recorded.files[FILE] =
      hollow.json.encode({ version = 1, sessions = entries, active = active })
  end

  local function ids()
    local out = {}
    for _, entry in ipairs(hollow.term.remembered_sessions()) do
      out[#out + 1] = entry.domain .. ":" .. entry.id
    end
    return table.concat(out, ",")
  end

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    restore = require("hollow.session_restore")
    hollow.config.set({
      default_domain = "main",
      domains = {
        main = { shell = "sh", persist = true },
        other = { shell = "sh", persist = true },
        plain = { shell = "sh" },
        off = { shell = "sh", persist = true, restore = false },
        remote = { persist = true, host = { type = "ssh", destination = "box" } },
      },
    })
    calls = { list = {}, attach = {}, new = {}, notify = {}, confirm = {} }
    hollow.term.list_sessions = function(opts)
      calls.list[#calls.list + 1] = opts
      return true
    end
    hollow.term.attach_session = function(id, opts)
      calls.attach[#calls.attach + 1] = { id = id, opts = opts }
    end
    hollow.term.new_workspace = function(opts)
      calls.new[#calls.new + 1] = opts
    end
    hollow.ui.notify.show = function(message, opts)
      calls.notify[#calls.notify + 1] = { message = message, opts = opts }
    end
    hollow.ui.confirm.open = function(opts)
      calls.confirm[#calls.confirm + 1] = opts
    end
  end)

  local function new_workspace(domain, id, host)
    hollow.term.workspaces = function()
      return { { domain = domain, session_id = id, session_host = host } }
    end
    hollow._emit_builtin_event("workspace:new", { workspace_index = 0 })
  end

  it("remembers sessions only in domains with restore enabled", function()
    new_workspace("main", "a", "host-1")
    new_workspace("plain", "b")
    new_workspace("off", "c")
    new_workspace("main", nil)
    new_workspace("main", "a", "host-1")
    assert.equals("main:a", ids(), "only one restorable entry should be kept")
    assert.equals("host-1", hollow.term.remembered_sessions()[1].host, "host should be kept")
  end)

  it("forgets ended sessions but keeps detached ones", function()
    new_workspace("main", "a")
    new_workspace("main", "b")
    hollow._emit_builtin_event("workspace:closed", { session_id = "a", session_ended = false })
    hollow._emit_builtin_event("workspace:closed", { session_id = "b", session_ended = true })
    assert.equals("main:a", ids(), "only the ended session should be forgotten")
  end)

  it("bounds the remembered list and drops the oldest", function()
    for index = 1, restore.max_entries + 3 do
      new_workspace("main", "s" .. index)
    end
    local entries = hollow.term.remembered_sessions()
    assert.equals(restore.max_entries, #entries, "list should be bounded")
    assert.equals("s4", entries[1].id, "oldest entries should be dropped")
  end)

  it("ignores a corrupt state file", function()
    env.recorded.files[FILE] = "{not json"
    assert.equals(0, #hollow.term.remembered_sessions(), "corrupt file should read as empty")
    new_workspace("main", "a")
    assert.equals("main:a", ids(), "a corrupt file should be replaced")
  end)

  it("forgets a session after a successful kill", function()
    local kill_callback
    env.host_api.term_session_request = function(_fields, callback)
      kill_callback = callback
      return true
    end
    new_workspace("main", "a")
    local seen
    hollow.term.kill_session("a", {
      on_complete = function(result)
        seen = result.success
      end,
    })
    kill_callback({ success = true, payload = { domain = "main" } })
    assert.equals(true, seen, "the caller callback should still run")
    assert.equals("", ids(), "killed session should be forgotten")
  end)

  it("reattaches local sessions at startup and forgets missing ones", function()
    remembered({
      { domain = "main", id = "live", host = "h" },
      { domain = "main", id = "gone", host = "h" },
      { domain = "main", id = "moved", host = "old" },
      { domain = "main", id = "busy", host = "h" },
    })
    assert.equals(true, hollow._session_startup("main"), "Lua should own the default session")
    assert.equals(1, #calls.list, "one list per domain")
    assert.equals("main", calls.list[1].domain, "list should target the domain")
    calls.list[1].on_complete({
      success = true,
      host = "h",
      sessions = {
        { id = "live", attached = false },
        { id = "moved", attached = false },
        { id = "busy", attached = true },
      },
    })
    assert.equals(1, #calls.attach, "only the unattached session should attach")
    assert.equals("live", calls.attach[1].id, "live session should attach")
    assert.equals("main", calls.attach[1].opts.domain, "attach should name the domain")
    assert.equals("main:live,main:moved,main:busy", ids(), "missing session should be forgotten")
    assert.equals(1, #calls.confirm, "attached session should prompt")

    calls.attach[1].opts.on_complete({ success = true, workspace_index = 1 })
    calls.confirm[1].on_confirm(true)
    assert.equals(2, #calls.attach, "confirmation should take over")
    assert.equals("busy", calls.attach[2].id, "attached session should be taken over")
    assert.equals("restore", calls.attach[1].opts.trace_intent)
    assert.equals("restore", calls.attach[2].opts.trace_intent)
    calls.attach[2].opts.on_complete({ success = true })
    assert.equals(0, #calls.new, "restored sessions must not create a fresh one")
  end)

  it("queries and approves trusted programs before recovering a remembered session", function()
    local query
    hollow.term._resume_candidates = function(id, opts)
      assert.equals("interrupted", id)
      assert.equals("main", opts.domain)
      query = opts.on_complete
      return true
    end
    remembered({ { domain = "main", id = "interrupted", host = "h" } })
    hollow._session_startup("main")
    calls.list[1].on_complete({
      success = true,
      host = "h",
      sessions = { { id = "interrupted", state = "recoverable" } },
    })
    assert.equals(0, #calls.attach)
    query({
      success = true,
      host = "h",
      candidates = {
        {
          pane = 1,
          record = "one",
          program = "opencode",
          argv = { "opencode", "--session", "ses_123" },
        },
        { pane = 2, record = "two", program = "sh", argv = { "sh" } },
      },
    })
    assert.equals(1, #calls.attach)
    assert.equals("interrupted", calls.attach[1].id)
    assert.equals("recover", calls.attach[1].opts.trace_intent)
    assert.same({
      { pane = 1, record = "one", argv = { "opencode", "--session", "ses_123" } },
    }, calls.attach[1].opts.resume_approvals)
    calls.attach[1].opts.on_complete({ success = true })
    assert.equals(0, #calls.new)
    assert.equals("main:interrupted", (ids()))
  end)

  it(
    "does not spawn a fallback workspace mid-loop when an earlier recovery fails synchronously",
    function()
      local original_attach = hollow.term.attach_session
      hollow.term._resume_candidates = function()
        return false
      end
      hollow.term.attach_session = function(id, opts)
        if id == "first" then
          error("queue full")
        end
        return original_attach(id, opts)
      end
      remembered({
        { domain = "main", id = "first", host = "h" },
        { domain = "main", id = "second", host = "h" },
      })
      hollow._session_startup("main", { fallback = true })
      calls.list[1].on_complete({
        success = true,
        host = "h",
        sessions = {
          { id = "first", state = "recoverable" },
          { id = "second", open = true },
        },
      })
      assert.equals(0, #calls.new, "later open session must prevent a fallback workspace")
    end
  )

  it("refocuses the last active session once every restore settles", function()
    new_workspace("main", "a")
    new_workspace("main", "b")
    new_workspace("main", "a")
    hollow._emit_builtin_event("workspace:changed", { workspace_index = 0 })
    local switched = {}
    hollow.term.switch_workspace = function(index)
      switched[#switched + 1] = index
    end
    hollow._session_startup("main")
    calls.list[1].on_complete({ success = true, sessions = { { id = "a" }, { id = "b" } } })
    hollow.term.workspaces = function()
      return {
        { index = 1, domain = "main", session_id = "a" },
        { index = 2, domain = "main", session_id = "b", is_active = true },
      }
    end
    calls.attach[1].opts.on_complete({ success = true })
    hollow._emit_builtin_event("workspace:changed", { workspace_index = 1 })
    assert.equals(0, #switched, "focus waits for every attach")
    calls.attach[2].opts.on_complete({ success = true })
    assert.equals(1, switched[1], "the last active session should be refocused")
  end)

  it("creates one fresh session once nothing survives", function()
    remembered({ { domain = "main", id = "gone" }, { domain = "main", id = "stale" } })
    assert.equals(true, hollow._session_startup("main"), "Lua should own the default session")
    calls.list[1].on_complete({ success = true, sessions = { { id = "stale" } } })
    calls.attach[1].opts.on_complete({ success = false, status = "session_not_found" })
    assert.equals(1, #calls.new, "one fresh session should be created")
    assert.equals("main", calls.new[1].domain, "fresh session should use the default domain")
    assert.equals("", ids(), "missing sessions should be forgotten")
  end)

  it("creates a fresh session when the user declines a take-over", function()
    remembered({ { domain = "main", id = "busy" } })
    hollow._session_startup("main")
    calls.list[1].on_complete({ success = true, sessions = { { id = "busy", attached = true } } })
    assert.equals(0, #calls.new, "no session should be created while prompting")
    calls.confirm[1].on_confirm(false)
    assert.equals(0, #calls.attach, "declining should not attach")
    assert.equals(1, #calls.new, "declining should fall back to a fresh session")
    assert.equals("main:busy", ids(), "declined sessions stay remembered")
  end)

  it("never creates after an uncertain attach or a failed list", function()
    remembered({ { domain = "main", id = "a" } })
    hollow._session_startup("main")
    calls.list[1].on_complete({ success = true, sessions = { { id = "a" } } })
    calls.attach[1].opts.on_complete({
      success = false,
      status = "session_open_failed",
      outcome = "uncertain",
    })
    assert.equals(0, #calls.new, "uncertain attach must not create")

    env = harness.boot()
    hollow = env.hollow
    hollow.config.set({ default_domain = "main", domains = { main = { persist = true } } })
    local lists, created, notices = {}, 0, 0
    hollow.term.list_sessions = function(opts)
      lists[#lists + 1] = opts
      return true
    end
    hollow.term.new_workspace = function()
      created = created + 1
    end
    hollow.ui.notify.show = function()
      notices = notices + 1
    end
    remembered({ { domain = "main", id = "a" } })
    hollow._session_startup("main")
    lists[1].on_complete({ success = false, status = "session_query_failed" })
    assert.equals(0, created, "failed list must not create")
    assert.equals(1, notices, "failed list should warn")
    assert.equals("main:a", ids(), "unreachable sessions stay remembered")
  end)

  it("leaves the default session to the app without remembered entries", function()
    remembered({ { domain = "other", id = "x" } })
    assert.equals(false, hollow._session_startup("main"), "app should create the default")
    calls.list[1].on_complete({ success = true, sessions = {} })
    assert.equals(0, #calls.new, "extra domains never create")
  end)

  it("offers remote sessions without contacting them at startup", function()
    remembered(
      { { domain = "remote", id = "r1" }, { domain = "remote", id = "r2" } },
      { domain = "remote", id = "r2" }
    )
    assert.equals(false, hollow._session_startup("main"), "remote entries never own startup")
    assert.equals(0, #calls.list, "remote hosts must not be contacted at startup")
    env.flush_deferred()
    assert.equals(1, #calls.notify, "a restore notice should be shown")
    local notice = calls.notify[1]
    assert.equals(0, notice.opts.ttl, "the notice should stay until acted on")
    assert.equals(
      "2 sessions on remote from last time are not connected.",
      notice.message,
      "notice should name the domain"
    )
    assert.equals("Reconnect", notice.opts.action.label, "the notice offers reconnecting")
    notice.opts.action.fn()
    assert.equals(0, #calls.confirm, "reconnecting needs no second prompt")
    assert.equals(1, #calls.list, "reconnect should list the remote domain")
    calls.list[1].on_complete({ success = true, sessions = { { id = "r1" }, { id = "r2" } } })
    assert.equals(2, #calls.attach, "remote sessions should attach on demand")
    assert.equals(0, #calls.new, "explicit restore never creates")
  end)

  it("exposes persistence operations and host kind through workspace core", function()
    remembered({
      { domain = "remote", id = "r1" },
      { domain = "main", id = "m1" },
    })
    assert.equals("ssh", (hollow.workspace.session_kind("remote")))
    assert.equals("local", (hollow.workspace.session_kind("main")))
    local remote = hollow.workspace.sessions.remote_entries("remote")
    assert.equals(1, #remote)
    assert.equals("r1", remote[1].id)
    hollow.workspace.sessions.forget("remote", "r1")
    assert.equals("main:m1", (ids()))
    hollow.workspace.sessions.clear_notice()
  end)

  it("skips the remote notice when the last focused session was local", function()
    remembered(
      { { domain = "main", id = "m1" }, { domain = "remote", id = "r1" } },
      { domain = "main", id = "m1" }
    )
    hollow._session_startup("main")
    env.flush_deferred()
    for _, notice in ipairs(calls.notify) do
      assert.equals(true, notice.opts.id ~= restore.notice_id, "no remote notice")
    end
    assert.equals(
      1,
      #calls.list,
      "only the local domain is listed; the remote one is not contacted"
    )
  end)

  it("keeps remembered names current on focus and rename", function()
    remembered({ { domain = "remote", id = "r1" } })
    local current = { domain = "remote", session_id = "r1", name = "old" }
    hollow.term.workspaces = function()
      return { current }
    end
    hollow._emit_builtin_event("workspace:changed", { workspace_index = 0 })
    assert.equals("old", hollow.term.remembered_sessions()[1].name, "focus records the name")
    hollow.term.current_workspace = function()
      return current
    end
    hollow.term.set_workspace_name("api")
    assert.equals("api", hollow.term.remembered_sessions()[1].name, "rename updates it")
  end)

  it("renames an inactive session without making it the focused session", function()
    remembered({
      { domain = "remote", id = "r1", name = "old" },
      { domain = "remote", id = "r2", name = "focused" },
    }, { domain = "remote", id = "r2" })
    local active = { id = 41, index = 1, is_active = true }
    local inactive = {
      id = 42,
      index = 2,
      domain = "remote",
      session_id = "r1",
      name = "old",
      is_active = false,
    }
    hollow.term.workspaces = function()
      return { active, inactive }
    end
    hollow.term.current_workspace = function()
      return active
    end

    hollow.term.set_workspace_name("api", inactive.id)
    local entries, focused = restore.entries()
    assert.equals("api", entries[1].name, "the selected session name is updated")
    assert.equals("r2", focused.id, "renaming does not change the remembered focus")

    inactive.name = "api"
    hollow._emit_builtin_event("workspace:changed", { workspace_index = 1 })
    entries, focused = restore.entries()
    assert.equals("api", entries[1].name, "the rename event keeps the new name")
    assert.equals("r2", focused.id, "an inactive change does not activate the session")
  end)

  it("remembers workspace names", function()
    hollow.term.workspaces = function()
      return { { domain = "remote", session_id = "r1", name = "api" } }
    end
    hollow._emit_builtin_event("workspace:new", { workspace_index = 0 })
    assert.equals("api", hollow.term.remembered_sessions()[1].name, "name should be kept")
  end)
end)
