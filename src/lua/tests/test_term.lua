local harness = require("tests.harness")

describe("term test suite", function()
  local env
  local hollow
  local recorded

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
  end)

  describe("pane snapshots", function()
    it("returns the focused pane", function()
      local current_pane = hollow.term.current_pane()
      assert.equals(101, current_pane.id, "current_pane should return the focused pane")
      assert.equals(0, #current_pane.tags, "current_pane should expose pane tags")
    end)

    it("returns pane text", function()
      assert.equals(
        "line one\nline two",
        hollow.term.get_pane_text(101),
        "get_pane_text should return pane text"
      )
    end)

    it("includes saved resume metadata only when the host provides it", function()
      assert.is_nil(hollow.term.current_pane().resume)
      local original = env.host_api.get_pane_content
      env.host_api.get_pane_content = function()
        return { resume = { program = "nvim", cwd = "/work", time = 42 } }
      end
      local pane = hollow.term.current_pane()
      env.host_api.get_pane_content = original
      assert.same({ program = "nvim", cwd = "/work", time = 42 }, pane.resume)
      assert.is_nil(hollow.term.current_pane().resume)
    end)
  end)

  describe("pane tags", function()
    it("defaults to an empty list", function()
      assert.equals(
        0,
        #hollow.term.get_pane_tags(101),
        "get_pane_tags should default to an empty list"
      )
    end)

    it("attaches tags to panes", function()
      hollow.term.add_pane_tag("test-runner", 101)
      assert.equals(
        "test-runner",
        hollow.term.get_pane_tags(101)[1],
        "add_pane_tag should attach tags to panes"
      )
    end)

    it("deletes a single tag", function()
      hollow.term.add_pane_tag("test-runner", 101)
      hollow.term.add_pane_tag("build", 101)
      hollow.term.remove_pane_tag("build", 101)
      assert.equals(
        1,
        #hollow.term.get_pane_tags(101),
        "remove_pane_tag should delete a single tag"
      )
      assert.equals(
        "test-runner",
        hollow.term.pane_by_id(101).tags[1],
        "pane snapshots should include tags"
      )
    end)

    it("stores tags in the host so they are shared and survive reloads", function()
      hollow.term.set_pane_tags({ "zeta", " alpha ", "zeta" }, 101)
      assert.same({ "zeta", "alpha" }, recorded.host_tags[101], "tags are written to the host")
      recorded.host_tags[101] = { "from-cli", "beta" }
      assert.same(
        { "beta", "from-cli" },
        hollow.term.get_pane_tags(101),
        "host tags read back sorted"
      )
      hollow.term.add_pane_tag("beta", 101)
      hollow.term.remove_pane_tag("from-cli", 101)
      assert.same({ "beta" }, recorded.host_tags[101])
      hollow.term.set_pane_tags(nil, 101)
      assert.equals(nil, recorded.host_tags[101], "clearing removes the host entry")
      hollow.term.add_pane_tag("test-runner", 101)
    end)
  end)

  describe("domain snapshots", function()
    it("snapshots the focused pane domain", function()
      local current_domain = hollow.term.current_domain()
      assert.equals(
        "main",
        current_domain.name,
        "current_domain should snapshot the focused pane domain"
      )
      assert.equals(true, current_domain.is_active, "current_domain should mark the active domain")
    end)
  end)

  describe("workspace snapshots", function()
    it("forwards local persistent attachment state when available", function()
      local old = env.host_api.get_workspace_session_state
      for _, state in ipairs({ "attached", "taken", "disconnected" }) do
        env.host_api.get_workspace_session_state = function(index)
          assert.equals(0, index)
          return state
        end
        assert.equals(state, hollow.term.current_workspace().session_state)
      end
      env.host_api.get_workspace_session_state = nil
      assert.equals(nil, hollow.term.current_workspace().session_state)
      env.host_api.get_workspace_session_state = old
    end)
    it("exposes persistent session ids without changing ordinary snapshots", function()
      local old = env.host_api.get_workspace_session_id
      env.host_api.get_workspace_session_id = function(index)
        assert.equals(0, index, "session lookup uses native workspace index")
        return "session-123"
      end
      assert.equals("session-123", hollow.term.current_workspace().session_id)
      env.host_api.get_workspace_session_id = nil
      assert.equals(nil, hollow.term.current_workspace().session_id)
      env.host_api.get_workspace_session_id = function()
        return nil
      end
      assert.equals(nil, hollow.term.current_workspace().session_id)
      env.host_api.get_workspace_session_id = old
    end)

    it("respawns a pane through the host and reports refusals", function()
      assert.is_true(hollow.term.respawn_pane(), "active pane respawn is queued")
      assert.equals("active", recorded.respawn_pane)
      hollow.action.respawn_pane()
      assert.equals("active", recorded.respawn_pane, "action targets the active pane")
      assert.is_true(hollow.term.respawn_pane(101))
      assert.equals(101, recorded.respawn_pane)
      local old = env.host_api.respawn_pane
      env.host_api.respawn_pane = function()
        return false, "PaneAlive"
      end
      local ok, reason = hollow.term.respawn_pane(101)
      assert.is_true(not ok)
      assert.equals("PaneAlive", reason)
      env.host_api.respawn_pane = old
      assert.is_true(not pcall(hollow.term.respawn_pane, "101"))
    end)

    it("exposes the owner host id of persistent workspaces", function()
      local old = env.host_api.get_workspace_session_host
      env.host_api.get_workspace_session_host = function(index)
        assert.equals(0, index, "host lookup uses native workspace index")
        return "host-abc"
      end
      assert.equals("host-abc", hollow.term.current_workspace().session_host)
      env.host_api.get_workspace_session_host = nil
      assert.equals(nil, hollow.term.current_workspace().session_host)
      env.host_api.get_workspace_session_host = old
    end)

    it("snapshots workspace state", function()
      assert.equals(
        "main",
        hollow.term.current_workspace().name,
        "current_workspace should snapshot workspace state"
      )
      assert.equals(
        "main",
        hollow.term.current_workspace().domain,
        "current_workspace should expose its active domain"
      )
    end)

    it("forwards an optional workspace ID when setting its name", function()
      hollow.term.set_workspace_name("renamed", 41)
      assert.equals("renamed", recorded.set_workspace_name.name)
      assert.equals(41, recorded.set_workspace_name.workspace_id)
    end)

    it("forwards workspace ids when closing a workspace", function()
      hollow.term.close_workspace(41)
      assert.equals(41, recorded.close_workspace, "close_workspace should forward workspace ids")
    end)

    it("allows closing the active workspace", function()
      hollow.term.close_workspace()
      assert.equals(
        nil,
        recorded.close_workspace,
        "close_workspace should allow closing the active workspace"
      )
    end)
  end)

  describe("process helpers", function()
    it("infers the current domain for run_domain_process", function()
      local process_result = hollow.term.run_domain_process({ "echo", "ok" })
      assert.equals(
        "main",
        process_result.domain,
        "run_domain_process should infer the current domain"
      )
      assert.equals(
        "echo",
        recorded.domain_process.args[1],
        "run_domain_process should pass through arguments"
      )
    end)

    it("forwards opts to run_child_process", function()
      hollow.process.run_child_process({ "echo", "ok" }, { hide_window = true })
      assert.equals(
        true,
        recorded.child_process.opts.hide_window,
        "run_child_process should forward opts"
      )
    end)

    it("forwards opts to run_domain_process", function()
      hollow.term.run_domain_process({ "echo", "ok" }, "main", { hide_window = true })
      assert.equals(
        true,
        recorded.domain_process.opts.hide_window,
        "run_domain_process should forward opts"
      )
    end)
  end)

  describe("pane visibility", function()
    it("queues minimizing and restoring a floating frame", function()
      hollow.term.set_pane_minimized(101, true)
      assert.same({ id = 101, minimized = true }, recorded.set_pane_minimized)
      hollow.term.set_pane_minimized(101, false)
      assert.same({ id = 101, minimized = false }, recorded.set_pane_minimized)
      assert.has_error(function()
        hollow.term.set_pane_minimized(101, "true")
      end)
    end)

    it("forwards visibility without closing the pane", function()
      local previous = env.host_api.set_pane_visible
      env.host_api.set_pane_visible = function(id, visible)
        recorded.visibility = { id = id, visible = visible }
      end
      hollow.term.set_pane_visible(101, false)
      assert.equals(101, recorded.visibility.id, "visibility should target the existing pane")
      assert.equals(false, recorded.visibility.visible, "visibility should be forwarded")
      hollow.term.set_pane_visible(101, true)
      assert.equals(true, recorded.visibility.visible, "show should be forwarded")
      env.host_api.set_pane_visible = previous
    end)

    it("rejects malformed visibility arguments", function()
      assert.is_true(not pcall(hollow.term.set_pane_visible, "101", false))
      assert.is_true(not pcall(hollow.term.set_pane_visible, 101, "false"))
      assert.is_true(not pcall(hollow.term.set_pane_visible, -1, false))
      assert.is_true(not pcall(hollow.term.set_pane_visible, 101.5, false))
      assert.is_true(not pcall(hollow.term.set_pane_visible, 0 / 0, false))
      assert.is_true(not pcall(hollow.term.set_pane_visible, math.huge, false))
    end)
  end)

  describe("pane tab transfers", function()
    it("queues tab IDs and split options", function()
      assert.is_true(hollow.term.move_pane_to_tab(101, 202))
      assert.equals(101, recorded.move_pane_to_tab.pane_id)
      assert.equals(202, recorded.move_pane_to_tab.tab_id)
      assert.equals("vertical", recorded.move_pane_to_tab.direction)
      assert.equals(0.5, recorded.move_pane_to_tab.ratio)
      hollow.term.move_pane_to_tab(101, 203, { direction = "horizontal", ratio = 0.3 })
      assert.equals("horizontal", recorded.move_pane_to_tab.direction)
      assert.equals(0.3, recorded.move_pane_to_tab.ratio)
    end)

    it("rejects invalid IDs and options before queueing", function()
      for _, id in ipairs({ -1, 0, 1.5, math.huge, 0 / 0, "101" }) do
        assert.is_true(not pcall(hollow.term.move_pane_to_tab, id, 202))
        assert.is_true(not pcall(hollow.term.move_pane_to_tab, 101, id))
      end
      for _, ratio in ipairs({ -1, 0, 1, math.huge, 0 / 0, "0.5", false }) do
        assert.is_true(not pcall(hollow.term.move_pane_to_tab, 101, 202, { ratio = ratio }))
      end
      assert.is_true(not pcall(hollow.term.move_pane_to_tab, 101, 202, false))
      assert.is_true(not pcall(hollow.term.move_pane_to_tab, 101, 202, { direction = "left" }))
    end)
  end)

  describe("pane docks", function()
    it("docks, lists, and undocks panes", function()
      hollow.term.dock_pane(101, { edge = "right" })
      assert.equals(101, recorded.dock_pane.id, "dock targets the pane")
      assert.equals("right", recorded.dock_pane.edge, "dock forwards the edge")
      assert.equals("global", recorded.dock_pane.scope, "scope defaults to global")
      assert.equals(0.3, recorded.dock_pane.ratio, "ratio defaults to 0.3")
      local docks = hollow.term.docks()
      assert.equals(1, #docks, "docks lists the docked pane")
      assert.equals(101, docks[1].id, "docks returns pane snapshots")
      assert.equals("right", docks[1].dock.edge, "snapshot reports the dock edge")
      assert.equals("global", hollow.term.pane_by_id(101).dock.scope, "get_pane reports dock")
      hollow.term.undock_pane(101)
      assert.equals(101, recorded.undock_pane, "undock targets the pane")
      assert.equals(0, #hollow.term.docks(), "undocked panes leave the dock list")
      assert.equals(nil, hollow.term.pane_by_id(101).dock, "undocked panes have no dock")
    end)

    it("forwards scope and ratio and rejects bad arguments", function()
      hollow.term.dock_pane(101, { edge = "top", scope = "workspace", ratio = 0.4 })
      assert.equals("workspace", recorded.dock_pane.scope, "scope is forwarded")
      assert.equals(0.4, recorded.dock_pane.ratio, "ratio is forwarded")
      hollow.term.undock_pane(101)
      assert.is_true(not pcall(hollow.term.dock_pane, 101))
      assert.is_true(not pcall(hollow.term.dock_pane, 101, { edge = "diagonal" }))
      assert.is_true(not pcall(hollow.term.dock_pane, 101, { edge = "left", scope = "tab" }))
      assert.is_true(not pcall(hollow.term.dock_pane, 101, { edge = "left", ratio = 1 }))
      assert.is_true(not pcall(hollow.term.dock_pane, "101", { edge = "left" }))
      assert.is_true(not pcall(hollow.term.undock_pane, -1))
    end)

    it("split_pane forwards dock with an edge", function()
      hollow.term.split_pane({ edge = "bottom", dock = "workspace", command = "htop" })
      assert.equals("workspace", recorded.split_pane.dock, "dock should be forwarded")
      assert.is_true(not pcall(hollow.term.split_pane, { dock = "global" }))
      assert.is_true(not pcall(hollow.term.split_pane, { edge = "left", dock = "tab" }))
    end)

    it("split_pane forwards a global scratch dock and tags the created pane", function()
      hollow.term.split_pane({ edge = "bottom", dock = "global", ratio = 0.25, tag = "scratch" })
      assert.equals("bottom", recorded.split_pane.edge, "edge should be forwarded")
      assert.equals("global", recorded.split_pane.dock, "scope should be forwarded")
      assert.equals(0.25, recorded.split_pane.ratio, "ratio should be forwarded")
      assert.same({ "scratch" }, hollow.term.get_pane_tags(hollow.term.current_pane().id))
    end)
  end)

  describe("attach_session", function()
    local requests
    local old_attach

    before_each(function()
      requests = {}
      old_attach = env.host_api.attach_session
      env.host_api.attach_session = function(opts)
        requests[#requests + 1] = opts
      end
    end)

    after_each(function()
      env.host_api.attach_session = old_attach
    end)

    it("copies request fields and dispatches completion unchanged", function()
      local result
      local opts = {
        domain = "guest",
        name = "restored",
        session_id = "ignored",
        trace_intent = "restore",
        on_complete = function(value)
          result = value
        end,
      }
      hollow.term.attach_session("session-123", opts)
      assert.is_true(requests[1] ~= opts)
      assert.equals("ignored", opts.session_id)
      assert.equals("session-123", requests[1].session_id)
      assert.equals("guest", requests[1].domain)
      assert.equals("restored", requests[1].name)
      assert.equals("restore", requests[1].trace_intent)
      assert.equals(nil, result)
      local completion = { success = true, workspace_index = 2 }
      requests[1].on_complete(completion)
      assert.equals(completion, result)
      requests[1].on_complete({ success = false })
      assert.equals(false, result.success)
    end)

    it("accepts omitted options and the maximum id length", function()
      hollow.term.attach_session(string.rep("s", 128))
      assert.equals(string.rep("s", 128), requests[1].session_id)
      assert.equals(nil, requests[1].domain)
      assert.equals(nil, requests[1].on_complete)
    end)

    it("rejects invalid diagnostic intent without dispatching", function()
      assert.equals(
        false,
        (pcall(hollow.term.attach_session, "session-123", { trace_intent = "reclaim" }))
      )
      assert.equals(0, #requests)
    end)

    it("rejects invalid ids before native dispatch", function()
      for _, id in ipairs({ false, 1, {}, "", "bad\0id", string.rep("s", 129) }) do
        assert.equals(false, (pcall(hollow.term.attach_session, id)))
      end
      assert.equals(false, (pcall(hollow.term.attach_session)))
      assert.equals(0, #requests)
    end)

    it("rejects invalid options before native dispatch", function()
      for _, opts in ipairs({
        false,
        1,
        "guest",
        { domain = false },
        { name = 1 },
        { on_complete = true },
      }) do
        assert.equals(false, (pcall(hollow.term.attach_session, "session-123", opts)))
      end
      assert.equals(0, #requests)
    end)
  end)

  describe("session discovery", function()
    local requests
    local old_request

    before_each(function()
      requests = {}
      old_request = env.host_api.term_session_request
      env.host_api.term_session_request = function(fields, callback)
        requests[#requests + 1] = { fields = fields, callback = callback }
        return true
      end
    end)

    after_each(function()
      env.host_api.term_session_request = old_request
    end)

    it("lists sessions and flattens the native response", function()
      local result
      local queued = hollow.term.list_sessions({
        domain = "guest",
        on_complete = function(value)
          result = value
        end,
      })
      assert.is_true(queued)
      assert.equals("session_list", requests[1].fields.kind)
      assert.equals("guest", requests[1].fields.domain)
      requests[1].callback({
        success = true,
        status = "ok",
        payload = { domain = "guest", sessions = { { id = "s1", open = false } } },
      })
      assert.is_true(result.success)
      assert.equals("guest", result.domain)
      assert.equals("s1", result.sessions[1].id)
      assert.equals(nil, result.status)
    end)

    it("reports failure outcomes and admission errors", function()
      local result
      hollow.term.kill_session("s1", {
        on_complete = function(value)
          result = value
        end,
      })
      assert.equals("session_kill", requests[1].fields.kind)
      assert.equals("s1", requests[1].fields.session)
      assert.equals(nil, requests[1].fields.domain)
      requests[1].callback({
        success = false,
        status = "session_query_failed",
        error = "Disconnected",
        payload = { outcome = "uncertain", error = "Disconnected", session = "s1" },
      })
      assert.equals(false, result.success)
      assert.equals("uncertain", result.outcome)
      assert.equals("session_query_failed", result.status)
      requests[1].callback({ success = false, status = "invalid_domain", error = "UnknownDomain" })
      assert.equals("UnknownDomain", result.error)
      assert.equals(nil, result.outcome)
      hollow.term.kill_session(string.rep("s", 128))
      requests[2].callback({ success = true, payload = {} })
    end)

    it("rejects invalid arguments before native dispatch", function()
      assert.equals(false, (pcall(hollow.term.list_sessions)))
      for _, opts in ipairs({
        {},
        { on_complete = true },
        { on_complete = function() end, domain = "" },
      }) do
        assert.equals(false, (pcall(hollow.term.list_sessions, opts)))
      end
      for _, id in ipairs({ false, "", "bad\0id", string.rep("s", 129) }) do
        assert.equals(false, (pcall(hollow.term.kill_session, id)))
      end
      for _, opts in ipairs({ 1, { domain = 1 }, { on_complete = 1 } }) do
        assert.equals(false, (pcall(hollow.term.kill_session, "s1", opts)))
      end
      assert.equals(0, #requests)
    end)
  end)

  describe("split_pane", function()
    local split_result = nil

    it("calls on_complete with a success result", function()
      hollow.term.split_pane({
        direction = "vertical",
        on_complete = function(result)
          split_result = result
        end,
      })
      assert.is_true(
        split_result ~= nil and split_result.success == true,
        "split_pane on_complete should receive a success result"
      )
    end)

    it("accepts PTY edge placement and rejects incompatible floating mode", function()
      hollow.term.split_pane({
        edge = "right",
        ratio = 0.3,
        command = "lazygit",
        command_mode = "spawn",
      })
      assert.equals("right", recorded.split_pane.edge, "edge should be forwarded")
      assert.is_true(not pcall(hollow.term.split_pane, { edge = "right", floating = true }))
      assert.is_true(not pcall(hollow.term.split_pane, { edge = "diagonal" }))
    end)

    it("reports the created pane id", function()
      assert.is_true(
        type(split_result.pane_id) == "number",
        "split_pane on_complete should receive the created pane id"
      )
    end)

    it("tags the new pane before on_complete runs", function()
      local seen
      hollow.term.split_pane({
        tags = { "build", " logs " },
        on_complete = function(result)
          seen = hollow.term.get_pane_tags(result.pane_id)
        end,
      })
      assert.equals(nil, recorded.split_pane.tags, "tags are not forwarded to the host")
      assert.same({ "build", "logs" }, seen)

      local single
      hollow.term.split_pane({ tag = "lazygit" })
      single = hollow.term.get_pane_tags(hollow.term.current_pane().id)
      assert.same({ "lazygit" }, single)
    end)

    it("rejects invalid tag options", function()
      assert.is_true(not pcall(hollow.term.split_pane, { tag = "a", tags = { "b" } }))
      assert.is_true(not pcall(hollow.term.split_pane, { tags = "a" }))
      assert.is_true(not pcall(hollow.term.split_pane, { tags = { "" } }))
      assert.is_true(not pcall(hollow.term.split_pane, { tag = 3 }))
    end)
  end)
end)
