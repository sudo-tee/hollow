local harness = require("tests.harness")

describe("HTP test suite", function()
  local env
  local hollow
  local recorded

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
  end)

  describe("HTP queries", function()
    it("handles the pane query", function()
      local ok_query, pane_query = hollow.htp._handle_query("pane", nil, 101)
      assert.is_true(ok_query, "built-in HTP pane query should succeed")
      assert.equals(101, pane_query.id, "HTP pane query should expose pane snapshots")
    end)

    it("handles the current_domain query", function()
      local ok_domain_query, domain_query = hollow.htp._handle_query("current_domain", nil, 101)
      assert.is_true(ok_domain_query, "built-in HTP current_domain query should succeed")
      assert.equals(
        "main",
        domain_query.name,
        "HTP current_domain query should expose domain snapshots"
      )
    end)

    it("handles the panes query", function()
      local ok_panes_query, panes_query = hollow.htp._handle_query("panes", nil, 101)
      assert.is_true(ok_panes_query, "built-in HTP panes query should succeed")
      assert.equals(101, panes_query[1].id, "HTP panes query should expose pane snapshots")
    end)

    it("filters the panes query by tag", function()
      hollow.term.add_pane_tag("test-runner", 101)
      local ok_tagged_panes_query, tagged_panes_query =
        hollow.htp._handle_query("panes", { tag = "test-runner" }, 101)
      assert.is_true(ok_tagged_panes_query, "HTP tagged panes query should succeed")
      assert.equals(101, tagged_panes_query[1].id, "HTP tagged panes query should filter by tag")
    end)

    it("includes docked panes in the tagged panes query", function()
      hollow.term.split_pane({ edge = "bottom", dock = "global", ratio = 0.25, tag = "scratch" })
      local docked_id = hollow.term.docks()[1].id
      local ok, tagged = hollow.htp._handle_query("panes", { tag = "scratch" }, 101)
      assert.is_true(ok, "HTP tagged panes query should succeed")
      assert.equals(1, #tagged, "docked pane should match its tag once")
      assert.equals(docked_id, tagged[1].id, "HTP panes query should include docks")
      hollow.term.undock_pane(docked_id)
    end)

    it("supports targeted tab lookups", function()
      local ok_tab_query, tab_query = hollow.htp._handle_query("tab", { id = 201 }, 101)
      assert.is_true(ok_tab_query, "built-in HTP tab query should succeed")
      assert.equals(201, tab_query.id, "HTP tab query should support targeted lookups")
    end)

    it("supports targeted workspace lookups", function()
      local ok_workspace_query, workspace_query =
        hollow.htp._handle_query("workspace", { id = 41 }, 101)
      assert.is_true(ok_workspace_query, "built-in HTP workspace query should succeed")
      assert.equals(41, workspace_query.id, "HTP workspace query should support targeted lookups")
    end)

    it("returns pane text", function()
      local ok_pane_text, pane_text = hollow.htp._handle_query("pane_text", { id = 101 }, 101)
      assert.is_true(ok_pane_text, "HTP pane_text should succeed")
      assert.equals("line one\nline two", pane_text, "HTP pane_text should return pane text")
    end)
  end)

  describe("HTP emits", function()
    it("syncs snapshot foreground state without replaying command lifecycle", function()
      local started = 0
      local listener = hollow.events.on("term:command_started", function()
        started = started + 1
      end)
      hollow.htp._handle_emit("session_foreground_process", { command = "nvim" }, 101)
      assert.equals("nvim", hollow.term.pane_by_id(101).foreground_process)
      assert.equals(0, started)
      hollow.htp._handle_emit("session_foreground_process", { command = "" }, 101)
      assert.equals("", hollow.term.pane_by_id(101).foreground_process)
      hollow.events.off(listener)
    end)

    it("dispatches move_pane", function()
      local ok_emit =
        hollow.htp._handle_emit("move_pane", { direction = "left", amount = 0.2 }, 101)
      assert.is_true(ok_emit, "built-in HTP emit handler should succeed")
      assert.equals("left", recorded.move_pane.direction, "HTP emit should dispatch term actions")
      assert.equals(0.2, recorded.move_pane.amount, "HTP emit should preserve payload values")
    end)

    it("dispatches set_pane_visible", function()
      assert.is_true(
        hollow.htp._handle_emit("set_pane_visible", { id = 101, visible = false }, 101),
        "HTP set_pane_visible should succeed"
      )
      assert.equals(101, recorded.set_pane_visible.id, "HTP set_pane_visible targets pane ids")
      assert.equals(false, recorded.set_pane_visible.visible, "HTP set_pane_visible hides")
      hollow.htp._handle_emit("set_pane_visible", { id = 101 }, 101)
      assert.equals(true, recorded.set_pane_visible.visible, "visible defaults to true")
    end)

    it("dispatches dock_pane and undock_pane", function()
      assert.is_true(
        hollow.htp._handle_emit("dock_pane", { id = 101, edge = "left", scope = "workspace" }, 101),
        "HTP dock_pane should succeed"
      )
      assert.equals("left", recorded.dock_pane.edge, "HTP dock_pane forwards the edge")
      assert.equals("workspace", recorded.dock_pane.scope, "HTP dock_pane forwards scope")
      assert.is_true(
        hollow.htp._handle_emit("undock_pane", { id = 101 }, 101),
        "HTP undock_pane should succeed"
      )
      assert.equals(101, recorded.undock_pane, "HTP undock_pane targets pane ids")
    end)

    it("dispatches close_pane", function()
      local ok_close_pane = hollow.htp._handle_emit("close_pane", { id = 101 }, 101)
      assert.is_true(ok_close_pane, "HTP close_pane should succeed")
      assert.equals(101, recorded.close_pane, "HTP close_pane should target pane ids")
    end)

    it("dispatches focus_pane", function()
      local ok_focus_pane = hollow.htp._handle_emit("focus_pane", { direction = "right" }, 101)
      assert.is_true(ok_focus_pane, "HTP focus_pane should succeed")
      assert.equals("right", recorded.focus_pane, "HTP focus_pane should forward direction")
    end)

    it("dispatches resize_pane", function()
      local ok_resize_pane =
        hollow.htp._handle_emit("resize_pane", { axis = "horizontal", delta = 5 }, 101)
      assert.is_true(ok_resize_pane, "HTP resize_pane should succeed")
      assert.equals("horizontal", recorded.resize_pane.axis, "HTP resize_pane should forward axis")
      assert.equals(5, recorded.resize_pane.amount, "HTP resize_pane should forward delta")
    end)

    it("dispatches send_text", function()
      local ok_send_text = hollow.htp._handle_emit("send_text", { text = "ls\n", id = 101 }, 101)
      assert.is_true(ok_send_text, "HTP send_text should succeed")
      assert.equals(
        "ls\n",
        recorded.send_text[#recorded.send_text],
        "HTP send_text should forward text to the pane"
      )
    end)

    it("dispatches bell", function()
      local ok_bell = hollow.htp._handle_emit("bell", { id = 101 }, 101)
      assert.is_true(ok_bell, "HTP bell should succeed")
      assert.equals(101, recorded.bell, "HTP bell should target pane ids")
    end)
  end)

  describe("command lifecycle emits", function()
    it("publishes command events and updates pane snapshots", function()
      local started_event
      local finished_event
      local custom_handler_called = false
      hollow.events.once("term:command_started", function(event)
        started_event = event
      end)
      hollow.events.once("term:command_finished", function(event)
        finished_event = event
      end)
      hollow.htp.on_emit("command_started", function(ctx)
        custom_handler_called = true
        assert.is_true(ctx.pane.busy, "custom HTP handler should see updated command state")
      end)

      recorded.now_ms = 5000
      local ok_start =
        hollow.htp._handle_emit("command_started", { command = "cargo test" }, 101, 5000)
      assert.is_true(ok_start, "command_started should succeed with custom HTP handler")
      assert.is_true(custom_handler_called, "custom command handler should still run")
      assert.equals(
        "cargo test",
        recorded.set_pane_foreground_process.process,
        "command start should preserve foreground process tracking"
      )
      assert.equals("cargo test", started_event.command, "start event should include command")
      assert.equals("/tmp/project", started_event.cwd, "start event should include cwd")
      assert.equals(101, started_event.pane.id, "start event should include pane snapshot")
      assert.is_true(started_event.pane.busy, "start event pane should be busy")
      assert.equals(
        "cargo test",
        started_event.pane.running.command,
        "pane snapshot should expose running command"
      )

      recorded.now_ms = 5250
      local running_pane = hollow.term.pane_by_id(101)
      assert.equals(250, running_pane.running.ms, "running duration should use monotonic time")

      recorded.now_ms = 6500
      local ok_finish = hollow.htp._handle_emit("command_ended", { exit_code = 7 }, 101, 6375)
      assert.is_true(ok_finish, "command_ended should be handled without a custom handler")
      assert.equals("cargo test", finished_event.command, "finish event should pair command")
      assert.equals(7, finished_event.status, "finish event should expose shell exit code")
      assert.equals(1375, finished_event.took_ms, "duration should use HTP receipt times")
      assert.is_true(not finished_event.pane.busy, "finished pane should no longer be busy")
      assert.equals(nil, finished_event.pane.running, "finished pane should clear running command")
      assert.equals(
        "cargo test",
        finished_event.pane.last.command,
        "snapshot should retain last command"
      )
      assert.equals(7, finished_event.pane.last.status, "snapshot should retain exit status")
      assert.equals(1375, finished_event.pane.last.took_ms, "snapshot should retain duration")
      assert.equals(
        nil,
        recorded.set_pane_foreground_process.process,
        "finish should clear foreground process"
      )
    end)
  end)

  describe("HTP pane tag emits", function()
    it("dispatches add_pane_tag", function()
      local ok_add_pane_tag = hollow.htp._handle_emit("add_pane_tag", { id = 101, tag = "ci" }, 101)
      assert.is_true(ok_add_pane_tag, "HTP add_pane_tag should succeed")
      assert.equals(
        "ci",
        hollow.term.get_pane_tags(101)[1],
        "HTP add_pane_tag should add a pane tag"
      )
    end)

    it("dispatches set_pane_tags", function()
      local ok_set_pane_tags =
        hollow.htp._handle_emit("set_pane_tags", { id = 101, tags = { "runner", "slow" } }, 101)
      assert.is_true(ok_set_pane_tags, "HTP set_pane_tags should succeed")
      assert.equals(
        "runner",
        hollow.term.get_pane_tags(101)[1],
        "HTP set_pane_tags should replace pane tags"
      )
      assert.equals(
        "slow",
        hollow.term.get_pane_tags(101)[2],
        "HTP set_pane_tags should keep all tags"
      )
    end)

    it("dispatches remove_pane_tag", function()
      hollow.term.set_pane_tags({ "runner", "slow" }, 101)
      local ok_remove_pane_tag =
        hollow.htp._handle_emit("remove_pane_tag", { id = 101, tag = "runner" }, 101)
      assert.is_true(ok_remove_pane_tag, "HTP remove_pane_tag should succeed")
      assert.equals(
        "slow",
        hollow.term.get_pane_tags(101)[1],
        "HTP remove_pane_tag should remove only the requested tag"
      )
    end)
  end)

  describe("HTP tab emits", function()
    it("dispatches close_tab", function()
      local ok_close_tab = hollow.htp._handle_emit("close_tab", { id = 201 }, 101)
      assert.is_true(ok_close_tab, "HTP close_tab should succeed")
      assert.equals(201, recorded.close_tab_by_id, "HTP close_tab should target tab ids")
    end)

    it("dispatches focus_tab", function()
      local ok_focus_tab = hollow.htp._handle_emit("focus_tab", { id = 201 }, 101)
      assert.is_true(ok_focus_tab, "HTP focus_tab should succeed")
      assert.equals(201, recorded.switch_tab_by_id, "HTP focus_tab should target tab ids")
    end)

    it("dispatches set_tab_title", function()
      local ok_set_tab_title =
        hollow.htp._handle_emit("set_tab_title", { id = 201, title = "editor" }, 101)
      assert.is_true(ok_set_tab_title, "HTP set_tab_title should succeed")
      assert.equals(
        "editor",
        recorded.set_tab_title_by_id.title,
        "HTP set_tab_title should forward title"
      )
    end)

    it("dispatches new_tab", function()
      local ok_new_tab = hollow.htp._handle_emit(
        "new_tab",
        { cwd = "/tmp/project", domain = "dev", command = "npm run dev" },
        101
      )
      assert.is_true(ok_new_tab, "HTP new_tab should succeed")
      assert.equals("/tmp/project", recorded.new_tab.cwd, "HTP new_tab should forward cwd")
      assert.equals("dev", recorded.new_tab.domain, "HTP new_tab should forward domain")
      assert.equals("npm run dev", recorded.new_tab.command, "HTP new_tab should forward command")
    end)
  end)

  describe("HTP workspace emits", function()
    it("dispatches new_workspace", function()
      local ok_new_workspace =
        hollow.htp._handle_emit("new_workspace", { cwd = "/tmp/project", name = "proj" }, 101)
      assert.is_true(ok_new_workspace, "HTP new_workspace should succeed")
      assert.equals("proj", recorded.new_workspace.name, "HTP new_workspace should forward payload")
    end)

    it("dispatches set_workspace_name", function()
      local ok_set_workspace_name =
        hollow.htp._handle_emit("set_workspace_name", { id = 41, name = "renamed" }, 101)
      assert.is_true(ok_set_workspace_name, "HTP set_workspace_name should succeed")
      assert.equals(
        "renamed",
        hollow.term.current_workspace().name,
        "HTP set_workspace_name should update the active workspace"
      )
    end)
  end)

  describe("HTP config emits", function()
    it("dispatches reload_config", function()
      local ok_reload_config = hollow.htp._handle_emit("reload_config", {}, 101)
      assert.is_true(ok_reload_config, "HTP reload_config should succeed")
      assert.equals(1, recorded.reload_config, "HTP reload_config should call the host bridge")
    end)

    it("dispatches set_theme", function()
      local ok_set_theme = hollow.htp._handle_emit("set_theme", { name = "tokyonight" }, 101)
      assert.is_true(ok_set_theme, "HTP set_theme should succeed")
      assert.equals(
        "tokyonight",
        hollow.config.get("theme"),
        "HTP set_theme should update config state"
      )
    end)

    it("dispatches scroll", function()
      local ok_scroll = hollow.htp._handle_emit("scroll", { to = "page-down" }, 101)
      assert.is_true(ok_scroll, "HTP scroll should succeed")
      assert.equals("page", recorded.scroll.kind, "HTP scroll should map to scroll actions")
      assert.equals(1, recorded.scroll.amount, "HTP scroll page-down should scroll one page")
    end)
  end)
end)
