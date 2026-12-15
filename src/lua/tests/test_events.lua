local harness = require("tests.harness")

describe("events test suite", function()
  local env
  local hollow
  local recorded
  local state

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
    state = env.state
  end)

  describe("event listeners", function()
    local event_payload

    it("fires once listeners exactly once", function()
      hollow.ui.topbar.configure({})
      hollow.events.once("custom:event", function(payload)
        event_payload = payload
      end)
      hollow.events.emit("custom:event", { value = 42 })
      hollow.events.emit("custom:event", { value = 99 })
      assert.equals(42, event_payload.value, "once listeners should fire exactly once")
    end)
  end)

  describe("built-in events", function()
    it("preserves workspace closure flags for detach, end, and ordinary workspaces", function()
      for _, payload in ipairs({
        { name = "detached", session_id = "session", session_host = "host", session_ended = false },
        { name = "ended", session_id = "session", session_host = "host", session_ended = true },
        { name = "ordinary" },
      }) do
        local received
        hollow.events.once("workspace:closed", function(event)
          received = event
        end)
        hollow._emit_builtin_event("workspace:closed", payload)
        assert.equals(payload.name, received.name)
        assert.equals(payload.session_id, received.session_id)
        assert.equals(payload.session_host, received.session_host)
        assert.equals(payload.session_ended, received.session_ended)
      end
    end)

    it("cannot be emitted from Lua", function()
      for _, name in ipairs({
        "term:foreground_process_changed",
        "term:command_started",
        "term:command_finished",
        "term:pane_created",
        "term:pane_exited",
        "term:pane_respawned",
        "term:pane_closed",
      }) do
        local built_in_error = pcall(function()
          hollow.events.emit(name, {})
        end)
        assert.is_true(not built_in_error, name .. " should not be emitted from Lua")
      end
    end)

    it("adapts file-drop paths and pane", function()
      local file_drop_event
      hollow.events.once("window:files_dropped", function(payload)
        file_drop_event = payload
      end)
      hollow._emit_builtin_event("window:files_dropped", {
        paths = { "C:\\tmp\\one.txt", "C:\\tmp\\two files.txt" },
        pane_id = 101,
        x = 42,
        y = 24,
        text = 'C:\\tmp\\one.txt "C:\\tmp\\two files.txt"',
      })
      assert.equals(101, file_drop_event.pane.id, "file-drop event should expose pane snapshot")
      assert.equals(
        "C:\\tmp\\two files.txt",
        file_drop_event.paths[2],
        "file-drop event should expose original paths"
      )
      assert.equals(
        'C:\\tmp\\one.txt "C:\\tmp\\two files.txt"',
        file_drop_event.text,
        "file-drop event should expose default text"
      )
    end)
  end)

  describe("file-drop handler", function()
    it("receives pane and can consume drop", function()
      local received
      hollow.on_file_drop(function(payload)
        received = payload
        return false
      end)
      local handler = env.get_file_drop_handler()
      local result = handler({
        pane_id = 101,
        paths = { "C:\\tmp\\one.txt" },
        text = "C:\\tmp\\one.txt",
        x = 1,
        y = 2,
      })
      assert.is_true(result == false, "file-drop handler should return consume decision")
      assert.equals(101, received.pane.id, "file-drop handler should expose pane snapshot")
      hollow.on_file_drop(nil)
    end)

    it("can replace default insertion text", function()
      hollow.on_file_drop(function()
        return "/mnt/project/one.txt"
      end)
      local handler = env.get_file_drop_handler()
      local result = handler({
        pane_id = 101,
        paths = { "C:\\tmp\\one.txt" },
        text = "C:\\tmp\\one.txt",
        x = 1,
        y = 2,
      })
      assert.equals(
        "/mnt/project/one.txt",
        result,
        "file-drop handler should return replacement text"
      )
      hollow.on_file_drop(nil)
    end)
  end)

  describe("term:title_changed", function()
    local title_event

    it("exposes the previous and updated titles", function()
      hollow.term.set_title("shell", 201)
      hollow.events.once("term:title_changed", function(payload)
        title_event = payload
      end)
      hollow.term.set_title("editor", 201)
      assert.equals(
        "shell",
        title_event.old_title,
        "title_changed should expose the previous title"
      )
      assert.equals(
        "editor",
        title_event.new_title,
        "title_changed should expose the updated title"
      )
      assert.equals(101, title_event.pane.id, "title_changed should adapt pane snapshots")
    end)
  end)

  describe("term:foreground_process_changed", function()
    local process_event

    it("exposes the previous and updated processes", function()
      hollow.term.set_pane_foreground_process(101, "nvim")
      hollow.events.once("term:foreground_process_changed", function(payload)
        process_event = payload
      end)
      state.get().ui.topbar_cache_dirty = false
      state.get().ui.bottombar_cache_dirty = false
      hollow.term.set_pane_foreground_process(101, "zig build")
      assert.equals(
        "nvim",
        process_event.old_process,
        "foreground_process_changed should expose the previous process"
      )
      assert.equals(
        "zig build",
        process_event.new_process,
        "foreground_process_changed should expose the updated process"
      )
      assert.equals(
        101,
        process_event.pane.id,
        "foreground_process_changed should adapt pane snapshots"
      )
    end)

    it("invalidates bar caches", function()
      assert.equals(
        true,
        state.get().ui.topbar_cache_dirty,
        "foreground_process_changed should invalidate the topbar cache"
      )
      assert.equals(
        true,
        state.get().ui.bottombar_cache_dirty,
        "foreground_process_changed should invalidate the bottombar cache"
      )
    end)
  end)

  describe("term:bell", function()
    local bell_event

    it("fires when emitted by the host", function()
      hollow.events.once("term:bell", function(payload)
        bell_event = payload
      end)
      state.get().ui.topbar_cache_dirty = false
      state.get().ui.bottombar_cache_dirty = false
      hollow._emit_builtin_event("term:bell", { pane_id = 101 })
      assert.is_true(bell_event ~= nil, "term:bell should fire when emitted by the host")
      assert.equals(101, bell_event.pane.id, "term:bell payload should expose a pane snapshot")
    end)

    it("invalidates bar caches", function()
      assert.equals(
        true,
        state.get().ui.topbar_cache_dirty,
        "term:bell should invalidate the topbar cache"
      )
      assert.equals(
        true,
        state.get().ui.bottombar_cache_dirty,
        "term:bell should invalidate the bottombar cache"
      )
    end)
  end)

  describe("term:notification", function()
    it("adapts pane and notification metadata for in-app toasts", function()
      local event
      hollow.events.once("term:notification", function(payload)
        event = payload
      end)
      hollow._emit_builtin_event("term:notification", {
        pane_id = 101,
        title = "Build",
        message = "Tests passed",
        level = "success",
        id = "build",
        ttl_ms = 1200,
      })
      assert.equals(101, event.pane.id, "notification event should expose pane snapshot")
      assert.equals("Build", event.title, "notification event should preserve title")
      assert.equals("Tests passed", event.message, "notification event should preserve body")
      assert.equals("success", event.level, "notification event should preserve urgency level")
      assert.equals("build", event.id, "notification event should preserve protocol ID")
      assert.equals(1200, event.ttl_ms, "notification event should preserve lifetime")
    end)
  end)
end)
