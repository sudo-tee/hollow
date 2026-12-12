package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

describe("targeted terminal snapshots", function()
  it("respects replacement list providers for events and lookups", function()
    local h = harness.boot().hollow
    local ws, tab = { id = 900 }, { id = 901 }
    h.term.workspaces = function()
      return { ws }
    end
    h.term.tabs = function()
      return { tab }
    end
    assert.are.equal(ws, h.term.workspace_by_id(900))
    assert.are.equal(tab, h.term.tab_by_id(901))
    local received
    h.events.once("workspace:new", function(event)
      received = event.workspace
    end)
    h._emit_builtin_event("workspace:new", { workspace_index = 0 })
    assert.are.equal(ws, received)
  end)

  it("only reads details for the workspace requested by ID or event", function()
    local env = harness.boot()
    local host, hollow = env.host_api, env.hollow
    local reads = {}
    host.get_workspace_count = function()
      return 50
    end
    host.get_workspace_id = function(index)
      return 100 + index
    end
    host.get_workspace_name = function(index)
      table.insert(reads, index)
      return "project " .. index
    end
    local ws = hollow.term.workspace_by_id(149)
    assert.are.equal(50, ws.index)
    assert.is_nil(hollow.term.workspace_by_id(99))
    assert.are.same({ 49 }, reads)

    local changed
    hollow.events.once("workspace:changed", function(event)
      changed = event
    end)
    hollow._emit_builtin_event("workspace:changed", { workspace_index = 12 })
    assert.are.equal(13, changed.index)
    assert.are.equal(112, changed.workspace.id)
    assert.is_false(changed.workspace.is_active)
    assert.are.same({ 49, 12 }, reads)
  end)

  it("only enumerates panes in the requested tab", function()
    local env = harness.boot()
    local host, hollow = env.host_api, env.hollow
    local reads = {}
    host.get_tab_count = function()
      return 50
    end
    host.get_tab_id_at = function(index)
      return 200 + index
    end
    host.get_tab_index_by_id = function(id)
      return id == 242 and 42 or nil
    end
    host.get_tab_pane_count = function(id)
      table.insert(reads, id)
      return 0
    end
    local tab = hollow.term.tab_by_id(242)
    assert.are.equal(43, tab.index)
    assert.are.equal(242, tab.id)
    assert.is_nil(hollow.term.tab_by_id(999))
    assert.is_nil(hollow.term.tab_by_id(nil))
    assert.are.same({ 242 }, reads)
  end)
end)
