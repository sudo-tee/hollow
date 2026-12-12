package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

describe("find across pane screens", function()
  local function fixture()
    local env = harness.boot()
    local h = env.hollow
    local f = { reads = {}, focused = 1, flush = env.flush_deferred }
    local function pane(id)
      return { id = id, kind = "terminal", is_hidden = id == 3 }
    end
    h.term.mux_tree = function()
      return {
        { name = "web", tabs = { { index = 1, panes = { pane(1), { kind = "lua", id = 2 } } } }, docks = {} },
        { name = "api", tabs = { { index = 2, panes = { pane(3) } } }, docks = { pane(4) } },
      }
    end
    h.term.docks = function()
      return {
        { id = 4, kind = "terminal", dock = { scope = "workspace" } },
        { id = 5, kind = "terminal", dock = { scope = "global" } },
      }
    end
    h.term.get_pane_text = function(id)
      table.insert(f.reads, id)
      return id == 1 and "errorXlog" or "before\nERROR.log here\nanother error.log"
    end
    h.term.pane_by_id = function(id)
      if not f.closed then
        return pane(id)
      end
    end
    h.term.set_pane_visible = function(id, visible)
      f.revealed = visible and id
    end
    h.term.focus_pane_by_id = function(id)
      f.requested = id
    end
    h.term.current_pane = function()
      return pane(f.focused)
    end
    h.ui.input.open = function(opts)
      f.input = opts
    end
    h.ui.select.open = function(opts)
      f.picker = opts
      opts.on_mount()
    end
    h.ui.select.close = function()
      f.picker.on_unmount()
    end
    h.ui.find.open = function(opts)
      f.query = opts.query
    end
    h.ui.notify.warn = function(message)
      f.warning = message
    end
    h.action.find_panes()
    return f
  end

  it("matches literally once per terminal, including docks, and opens Find after focus", function()
    local f = fixture()
    f.input.on_confirm("error.log")
    assert.are.equal(0, #f.reads)
    f.flush()
    assert.are.same({ 1, 3, 4, 5 }, f.reads)
    local rows = f.picker.items()
    assert.are.equal(3, #rows)
    assert.are.equal("api / Tab 2 / Pane 3", f.picker.label(rows[1]))
    assert.are.equal("ERROR.log here", f.picker.detail(rows[1]))
    f.picker.actions[1].fn(rows[1])
    assert.are.equal(3, f.revealed)
    assert.are.equal(3, f.requested)
    assert.is_nil(f.query)
    f.focused = 3
    f.flush()
    assert.are.equal("error.log", f.query)
  end)

  it("cancels queued reads when dismissed", function()
    local f = fixture()
    f.input.on_confirm("api")
    f.picker.on_unmount()
    f.flush()
    assert.are.equal(0, #f.reads)
  end)

  it("does not open Find in the old pane if focus fails or a result disappears", function()
    for _, closed in ipairs({ true, false }) do
      local f = fixture()
      f.input.on_confirm("error.log")
      f.flush()
      f.closed = closed
      f.picker.actions[1].fn(f.picker.items()[1])
      f.flush()
      assert.is_nil(f.query)
      assert.is_truthy(f.warning)
    end
  end)

  it("ignores blank queries and rejects oversized inputs", function()
    local f = fixture()
    f.input.on_confirm("")
    assert.is_nil(f.picker)
    f.input.on_confirm(string.rep("x", 8193))
    assert.is_nil(f.picker)
    assert.is_truthy(f.warning)
  end)
end)
