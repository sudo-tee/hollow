package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

describe("command history", function()
  local function fixture(opts)
    local env = harness.boot()
    local h = env.hollow
    local state = { h = h, recorded = env.recorded }
    h.ui.select.open = function(spec)
      state.picker = spec
    end
    h.ui.select.close = function()
      state.picker = nil
    end
    h.ui.notify.info = function() end
    state.finish = function(command)
      h._emit_builtin_event("term:command_finished", {
        pane_id = 101, command = command, status = 1, took_ms = 250,
      })
    end
    state.finish("before setup")
    assert.is_nil(h.action.command_history)
    require("hollow.command_history").setup(opts)
    return state
  end

  it("keeps newest commands first without executing them", function()
    local f = fixture({ limit = 2 })
    f.finish("first")
    f.finish("git status")
    f.finish("zig build test")
    f.h.action.command_history()
    local p = f.picker
    assert.are.equal(2, #p.items)
    assert.are.equal("zig build test", p.label(p.items[1]))
    assert.is_truthy(p.detail(p.items[1]):find("exit 1 · 250 ms", 1, true))
    f.finish("background")
    assert.is_false(p.actions[2].when(p.items[2]))
    p.actions[2].fn(p.items[1])
    assert.are.equal("zig build test", f.recorded.clipboard)
    assert.are.equal(0, #f.recorded.send_text)
  end)

  it("skips invalid input and drops commands when a filter fails", function()
    local f = fixture({ filter = function(command)
      if command == "error" then
        error("broken filter")
      end
      return command ~= "ignore"
    end })
    for _, value in ipairs({ "", " hidden", "a\nb", "ignore", "error", string.rep("a", 4097) }) do
      f.finish(value)
    end
    f.h.action.command_history()
    assert.is_nil(f.picker)
  end)

  it("focuses a live pane and prevents navigation after closure", function()
    local f = fixture()
    f.finish("make test")
    f.h.action.command_history()
    local p = f.picker
    p.actions[1].fn(p.items[1])
    assert.are.equal(101, f.recorded.focus_pane_by_id)
    f.h._emit_builtin_event("term:pane_closed", { pane_id = 101 })
    assert.is_false(p.actions[1].when(p.items[1]))
    assert.is_true(p.actions[2].when(p.items[1]))
    f.h.action.clear_command_history()
    assert.is_false(p.actions[2].when(p.items[1]))
  end)

  it("reconfigures without duplicate listeners", function()
    local f = fixture()
    f.finish("old")
    require("hollow.command_history").setup()
    f.finish("new")
    f.h.action.command_history()
    assert.are.equal(1, #f.picker.items)
    assert.are.equal("new", f.picker.label(f.picker.items[1]))
  end)
end)
