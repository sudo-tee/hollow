local harness = require("tests.harness")

describe("workspace switcher sessions", function()
  local env
  local hollow
  local calls
  local select_opts

  local function pane(cwd, exited)
    return { id = 1, title = "sh", cwd = cwd, cols = 80, rows = 24, exited = exited == true }
  end

  local function open_switcher()
    hollow.ui.workspace.open_switcher()
    select_opts.on_mount()
    return select_opts
  end

  local function rows(source_name)
    local out = {}
    for _, item in ipairs(select_opts.items()) do
      if source_name == nil or item.source == source_name then
        out[#out + 1] = item
      end
    end
    return out
  end

  local function action_entry(name)
    for _, entry in ipairs(select_opts.actions) do
      if entry.name == name then
        return entry
      end
    end
    error("missing action " .. name)
  end

  local function action(name)
    return action_entry(name).fn
  end

  local function list_calls(domain)
    local out = {}
    for _, opts in ipairs(calls.list) do
      if opts.domain == domain then
        out[#out + 1] = opts
      end
    end
    return out
  end

  local function load_row(domain)
    for _, item in ipairs(rows("session_load")) do
      if item.domain == domain then
        return item
      end
    end
  end

  local function complete_list(domain, sessions)
    local pending = list_calls(domain)
    pending[#pending].on_complete({ success = true, domain = domain, sessions = sessions })
  end

  before_each(function()
    env = harness.boot_workspace_switcher()
    hollow = env.hollow
    hollow.config.set({
      default_domain = "main",
      domains = {
        main = { shell = "sh", persist = true },
        plain = { shell = "sh" },
        remote = { persist = true, host = { type = "ssh", destination = "box" } },
      },
    })
    harness.workspace_internal("sessions")._reset()
    calls = { list = {}, attach = {}, kill = {}, new = {}, notify = {}, confirm = {}, closed = 0 }
    hollow.term.list_sessions = function(opts)
      calls.list[#calls.list + 1] = opts
      return true
    end
    hollow.term.attach_session = function(id, opts)
      calls.attach[#calls.attach + 1] = { id = id, opts = opts }
      return true
    end
    hollow.term.kill_session = function(id, opts)
      calls.kill[#calls.kill + 1] = { id = id, opts = opts }
      return true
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
    hollow.ui.select.open = function(opts)
      select_opts = opts
    end
    hollow.ui.select.close = function()
      calls.closed = calls.closed + 1
    end
  end)

  it("lists local hosts on open and shows detached sessions", function()
    open_switcher()
    assert.equals(1, #list_calls("main"), "local persist domain should be listed")
    assert.equals(0, #list_calls("remote"), "SSH domain must not be listed on open")
    assert.equals(0, #list_calls("plain"), "non-persist domain should not be listed")

    complete_list("main", {
      {
        id = "aaaaaaaaaaaa",
        attached = false,
        open = false,
        name = "build",
        panes = { pane("/src") },
      },
      { id = "bbbb", attached = true, open = true, panes = { pane("/here") } },
      {
        id = "cccccccccccc",
        attached = false,
        open = false,
        panes = { pane("/x"), pane("/y", true) },
      },
    })
    local sessions = rows("session")
    assert.equals(2, #sessions, "sessions open in this window should be hidden")
    assert.equals("build", sessions[1].name, "named session should keep its name")
    assert.equals("/src", sessions[1].cwd, "first pane cwd should be shown")
    assert.equals("1 pane", sessions[1].session_badge, "pane count badge")
    assert.equals("session cccccccc", sessions[2].name, "unnamed session uses its id")
    assert.equals("2 panes, 1 exited", sessions[2].session_badge, "exited panes are counted")

    local loads = rows("session_load")
    assert.equals(1, #loads, "SSH domain should get a load row")
    assert.equals("remote", loads[1].domain, "load row should target the SSH domain")
  end)

  it("offers rename and close only for rows that support them", function()
    open_switcher()
    local rename = action_entry("rename")
    local close = action_entry("close")

    assert.is_true(rename.when({ is_open = true }))
    assert.is_false(rename.when({ source = "host", is_open = false }))
    assert.is_true(close.when({ is_open = true }))
    assert.is_false(close.when({ source = "host", is_open = false }))
    assert.is_true(close.when({ source = "session", session_id = "s1" }))
    assert.is_false(close.when({ source = "session", session_restore_all = true }))
    assert.equals("kill", close.desc({ source = "session", session_id = "s1" }))
  end)

  it("loads an SSH host only when its row is activated", function()
    open_switcher()
    local load = load_row("remote")
    action("select")(load)
    assert.equals(0, calls.closed, "load row should keep the switcher open")
    assert.equals(1, #list_calls("remote"), "activating the load row should list the host")
    assert.equals("Loading sessions…", load_row("remote").name, "row shows progress")

    list_calls("remote")[1].on_complete({ success = false, error = "unreachable" })
    local failed = load_row("remote")
    assert.equals("Sessions unavailable", failed.name, "failure should be shown")
    assert.equals("unreachable", failed.cwd, "failure reason should be shown")

    action("select")(failed)
    complete_list("remote", { { id = "r1", attached = false, open = false, panes = {} } })
    assert.equals(nil, load_row("remote"), "loaded host with sessions should drop its status row")
    assert.equals("r1", rows("session")[1].session_id, "remote session should be listed")

    open_switcher()
    assert.equals(2, #list_calls("remote"), "opening again must not reconnect a loaded SSH host")
  end)

  local function remember(entries)
    env.recorded.files["/tmp/hollow-test-data/sessions.json"] =
      hollow.json.encode({ version = 1, sessions = entries })
  end

  local function remembered_rows()
    local out = {}
    for _, item in ipairs(rows("session")) do
      if item.session_remembered then
        out[#out + 1] = item
      end
    end
    return out
  end

  it("shows remembered SSH sessions without contacting the host", function()
    remember({ { domain = "remote", id = "r1", name = "api" }, { domain = "remote", id = "r2" } })
    open_switcher()
    assert.equals(0, #list_calls("remote"), "remembered rows must not list the host")
    local remembered = remembered_rows()
    assert.equals(2, #remembered, "each remembered session gets a row")
    assert.equals("api", remembered[1].name, "remembered name is shown")
    assert.equals("not connected", remembered[1].session_badge, "rows say not connected")
    assert.equals("session r2", remembered[2].name, "unnamed rows use the id")
    local all = rows("session")[1]
    assert.equals(true, all.session_restore_all, "several rows offer restore all")
    assert.equals("Load sessions", load_row("remote").name, "the load row stays")
    assert.equals("0:RESTORE", select_opts.group_by(all), "restore all follows OPENED")
    assert.equals("0:RESTORE", select_opts.group_by(remembered[1]), "remembered rows follow OPENED")
    assert.equals(
      "1:remote",
      select_opts.group_by(load_row("remote")),
      "the load row stays under its domain"
    )
    assert.equals("RESTORE", select_opts.group_label("0:RESTORE"), "section is labelled")

    local restored
    hollow.term.restore_sessions = function(opts)
      restored = opts.domain
    end
    action("select")(all)
    assert.equals("remote", restored, "restore all restores that domain")
  end)

  it("reconnects a remembered session after listing its host", function()
    remember({ { domain = "remote", id = "r1" }, { domain = "remote", id = "r2" } })
    open_switcher()
    action("select")(remembered_rows()[1])
    assert.equals(1, #list_calls("remote"), "reconnecting lists the host first")
    assert.equals(0, #calls.attach, "attach waits for the list")
    assert.equals(0, #remembered_rows(), "rows hide while the host is loading")
    complete_list("remote", { { id = "r1", attached = false, open = false, panes = {} } })
    assert.equals(1, #calls.attach, "the listed session attaches")
    assert.equals("r1", calls.attach[1].id, "the chosen session attaches")
  end)

  it("asks before taking over a remembered session attached elsewhere", function()
    remember({ { domain = "remote", id = "r1" } })
    open_switcher()
    action("select")(remembered_rows()[1])
    complete_list("remote", { { id = "r1", attached = true, open = false, panes = {} } })
    assert.equals(0, #calls.attach, "take-over must not attach without asking")
    assert.equals(1, #calls.confirm, "take-over asks first")
  end)

  it("forgets a remembered session the host no longer has", function()
    remember({ { domain = "remote", id = "r1" } })
    open_switcher()
    action("select")(remembered_rows()[1])
    complete_list("remote", {})
    assert.equals(0, #calls.attach, "missing sessions are not attached")
    assert.equals(0, #hollow.term.remembered_sessions(), "missing sessions are forgotten")
    assert.equals(
      "Session r1 on remote has ended.",
      calls.notify[#calls.notify].message,
      "the user is told it ended"
    )
  end)

  it("keeps remembered rows when the host cannot be reached", function()
    remember({ { domain = "remote", id = "r1" } })
    open_switcher()
    action("select")(remembered_rows()[1])
    list_calls("remote")[1].on_complete({ success = false, error = "unreachable" })
    assert.equals(0, #calls.attach, "an unreachable host attaches nothing")
    assert.equals(1, #remembered_rows(), "the row comes back for a retry")
    assert.equals(
      "Could not reach remote: unreachable",
      calls.notify[#calls.notify].message,
      "the failure is reported"
    )
  end)

  it("retains distinct empty and all-open states", function()
    open_switcher()
    complete_list("main", {})
    assert.equals("No sessions", load_row("main").name, "empty result remains visible")
    action("select")(load_row("main"))
    complete_list("main", { { id = "s1", open = true, panes = {} } })
    assert.equals(
      "All sessions already open",
      load_row("main").name,
      "open sessions are not missing"
    )
  end)

  it("times out loading and ignores late replies after an explicit retry", function()
    open_switcher()
    action("select")(load_row("remote"))
    local first = list_calls("remote")[1]
    env.recorded.now_ms = env.recorded.now_ms + 16000
    select_opts.items()
    local failed = load_row("remote")
    assert.equals("Connection timed out", failed.cwd, "loading must terminate")
    action("select")(failed)
    first.on_complete({ success = true, sessions = { { id = "stale", panes = {} } } })
    assert.equals("loading", load_row("remote").load_state, "old callback cannot overwrite retry")
    complete_list("remote", {})
    assert.equals("No sessions", load_row("remote").name, "retry completes normally")
  end)

  it("attaches detached sessions and drops the row on success", function()
    open_switcher()
    complete_list("main", { { id = "s1", attached = false, open = false, panes = {} } })
    action("select")(rows("session")[1])
    assert.equals(1, calls.closed, "attaching should close the switcher")
    assert.equals(0, #calls.confirm, "detached sessions attach without asking")
    assert.equals("s1", calls.attach[1].id, "attach should target the session")
    assert.equals("main", calls.attach[1].opts.domain, "attach should target its domain")
    assert.equals(0, #rows("session"), "pending attach should hide the row")

    calls.attach[1].opts.on_complete({ success = true })
    assert.equals(0, #rows("session"), "attached session should stay hidden")
  end)

  it("recovers a selected on-disk session without prompting for takeover", function()
    local query
    hollow.term._resume_candidates = function(id, opts)
      assert.equals("s1", id)
      query = opts.on_complete
      return true
    end
    open_switcher()
    complete_list("main", { { id = "s1", state = "recoverable", attached = false } })
    local item = rows("session")[1]
    assert.equals("recoverable", item.session_badge)
    action("select")(item)
    assert.equals(0, #calls.confirm)
    assert.equals(0, #calls.attach)
    query({ success = false, outcome = "uncertain" })
    query({ success = true, candidates = {} })
    assert.equals(1, #calls.attach)
    assert.equals("s1", calls.attach[1].id)
    assert.equals("recover", calls.attach[1].opts.trace_intent)
    assert.is_nil(calls.attach[1].opts.resume_approvals)
  end)

  it("restores the row when an attach fails", function()
    open_switcher()
    complete_list("main", { { id = "s1", attached = false, open = false, panes = {} } })
    action("select")(rows("session")[1])
    calls.attach[1].opts.on_complete({ success = false, status = "session_open_failed" })
    assert.equals(1, #rows("session"), "failed attach should show the row again")
  end)

  it("asks before taking over a session attached elsewhere", function()
    open_switcher()
    complete_list("main", { { id = "s1", attached = true, open = false, panes = {} } })
    local item = rows("session")[1]
    assert.equals("attached elsewhere", item.session_badge, "row should be marked")
    action("select")(item)
    assert.equals(0, #calls.attach, "take-over must wait for confirmation")
    assert.equals(1, #calls.confirm, "take-over should ask first")
    calls.confirm[1].on_confirm(false)
    assert.equals(0, #calls.attach, "declining should not attach")

    action("select")(item)
    calls.confirm[2].on_confirm(true)
    assert.equals("s1", calls.attach[1].id, "confirming should attach")
  end)

  it("kills a session after confirmation and drops the row", function()
    open_switcher()
    complete_list("main", { { id = "s1", attached = false, open = false, panes = {} } })
    action("close")(rows("session")[1])
    assert.equals(0, #calls.kill, "kill must wait for confirmation")
    calls.confirm[1].on_confirm(true)
    assert.equals("s1", calls.kill[1].id, "kill should target the session")
    calls.kill[1].opts.on_complete({ success = true, domain = "main", session = "s1" })
    assert.equals(0, #rows("session"), "killed session should be dropped")
  end)

  it("reports a failed kill and re-lists the host", function()
    open_switcher()
    complete_list("main", { { id = "s1", attached = false, open = false, panes = {} } })
    action("close")(rows("session")[1])
    calls.confirm[1].on_confirm(true)
    calls.kill[1].opts.on_complete({ success = false, outcome = "uncertain", error = "timeout" })
    assert.equals(1, #calls.notify, "failed kill should notify")
    assert.is_true(
      calls.notify[1].message:find("refresh to check", 1, true) ~= nil,
      "uncertain kill should suggest a refresh"
    )
    assert.equals(2, #list_calls("main"), "failed kill should re-list the host")
  end)

  it("refreshes hosts and creates sessions in the row's domain", function()
    open_switcher()
    complete_list("main", { { id = "s1", attached = false, open = false, panes = {} } })
    action("refresh")()
    assert.equals(2, #list_calls("main"), "refresh should re-list local hosts")
    assert.equals(0, #list_calls("remote"), "refresh must not list unloaded SSH hosts")

    complete_list("main", { { id = "s1", attached = false, open = false, panes = {} } })
    local input
    hollow.ui.input.open = function(opts)
      input = opts
    end
    action("new")(rows("session")[1])
    input.on_confirm("fresh")
    assert.equals("fresh", calls.new[1].name, "new session should use the typed name")
    assert.equals("main", calls.new[1].domain, "new session should use the row's domain")
  end)

  it("adds no rows without persist domains", function()
    hollow.config.set({
      domains = {
        main = { shell = "sh", persist = false },
        remote = { persist = false, host = { type = "ssh", destination = "box" } },
      },
    })
    open_switcher()
    assert.equals(0, #calls.list, "nothing should be listed")
    assert.equals(0, #rows("session") + #rows("session_load"), "no session rows")
    for _, entry in ipairs(select_opts.actions) do
      assert.is_true(entry.name ~= "refresh", "refresh hint should be hidden")
    end
  end)

  it("creates in a captured domain from the category keyboard action and plus button", function()
    open_switcher()
    local input
    hollow.ui.input.open = function(value)
      input = value
    end
    local header = select_opts.group_item("1:remote")
    action("new")(header)
    input.on_confirm("from-keyboard")
    assert.equals("remote", calls.new[1].domain, "header action captures domain")
    select_opts.group_create("1:remote")
    input.on_confirm("from-plus")
    assert.equals("remote", calls.new[2].domain, "plus captures domain")
    assert.equals(0, #list_calls("remote"), "creation does not preemptively list SSH")
  end)
end)
