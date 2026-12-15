local harness = require("tests.harness")

describe("pane lifecycle events", function()
  local env
  local hollow

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
  end)

  it("adapts newly created panes and invalidates bar caches", function()
    hollow.ui.topbar.configure({})
    local created
    hollow.events.once("term:pane_created", function(event)
      created = event
    end)
    local state = env.state.get()
    state.ui.topbar_cache_dirty = false
    state.ui.bottombar_cache_dirty = false
    hollow._emit_builtin_event("term:pane_created", { pane_id = 101 })
    assert.equals(101, created.pane.id, "creation should include a full pane snapshot")
    assert.equals("/tmp/project", created.pane.cwd, "snapshot should include launch cwd")
    assert.is_true(state.ui.topbar_cache_dirty, "creation should invalidate topbar")
    assert.is_true(state.ui.bottombar_cache_dirty, "creation should invalidate bottombar")
  end)

  it("retains zero exit status and clears the running command without shell end hooks", function()
    hollow.htp._handle_emit("command_started", { command = "exec app" }, 101, 1000)
    local exited
    hollow.events.once("term:pane_exited", function(event)
      exited = event
    end)
    hollow._emit_builtin_event("term:pane_exited", { pane_id = 101, status = 0 })
    assert.equals(0, exited.status, "successful exit code must not be lost")
    assert.equals(101, exited.pane.id, "exit should include the exiting pane")
    assert.is_true(not exited.pane.busy, "exited pane must not remain busy")
    assert.equals(nil, exited.pane.running, "exit should clear running command")
  end)

  it("preserves signal and unknown exit statuses", function()
    local statuses = {}
    hollow.events.on("term:pane_exited", function(event)
      statuses[#statuses + 1] = { status = event.status }
    end)
    hollow._emit_builtin_event("term:pane_exited", { pane_id = 101, status = 137 })
    hollow._emit_builtin_event("term:pane_exited", { pane_id = 101 })
    assert.equals(137, statuses[1].status, "signal-derived exit code should be preserved")
    assert.equals(nil, statuses[2].status, "unknown status must not become success")
  end)

  it("keeps the final closed snapshot but releases tags and command state", function()
    hollow.term.add_pane_tag("build", 101)
    hollow.htp._handle_emit("command_started", { command = "build" }, 101, 1000)
    local closed
    hollow.events.once("term:pane_closed", function(event)
      closed = event
    end)
    hollow._emit_builtin_event("term:pane_closed", { pane_id = 101 })
    assert.equals(101, closed.pane.id, "close should include a final snapshot")
    assert.equals("build", closed.pane.tags[1], "final snapshot should retain old tags")
    assert.equals("build", closed.pane.running.command, "snapshot should retain old command")
    assert.equals(0, #hollow.term.get_pane_tags(101), "closed pane tags should be released")
    assert.is_true(not hollow.term.pane_by_id(101).busy, "closed command state must be released")
    env.host_api.pane_exists = function()
      return false
    end
    assert.equals(nil, hollow.term.pane_by_id(101), "closed pane should no longer resolve")
    assert.equals("/tmp/project", closed.pane.cwd, "saved snapshot must survive removal")
  end)
end)
