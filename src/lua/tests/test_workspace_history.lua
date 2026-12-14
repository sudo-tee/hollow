package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

describe("last used workspace", function()
  it("toggles by ID, ignoring renames and skipping closed workspaces", function()
    local env = harness.boot()
    local host, hollow = env.host_api, env.hollow
    local ids, active, switches = { 41, 52, 63 }, 0, 0
    host.get_workspace_count = function()
      return #ids
    end
    host.get_workspace_id = function(index)
      return ids[index + 1]
    end
    host.get_active_workspace_index = function()
      return active
    end
    local function focus(index)
      active = index
      hollow._emit_builtin_event("workspace:changed", { workspace_index = index })
    end
    host.switch_workspace = function(index)
      switches = switches + 1
      focus(index)
    end

    hollow._emit_builtin_event("gui:ready", {})
    hollow.action.last_workspace()
    assert.are.equal(0, switches)
    focus(2)
    hollow._emit_builtin_event("workspace:changed", { workspace_index = 1 })
    hollow.action.last_workspace()
    assert.are.equal(0, active)
    hollow.action.last_workspace()
    assert.are.equal(2, active)

    focus(1)
    ids, active = { 52, 41 }, 0
    hollow.action.last_workspace()
    assert.are.equal(1, active)
    assert.are.equal(41, ids[active + 1])
    ids, active = { 41 }, 0
    hollow.action.last_workspace()
    assert.are.equal(3, switches)
  end)
end)
