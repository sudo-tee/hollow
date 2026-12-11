local harness = require("tests.harness")

describe("disabled Workspace Switcher plugin", function()
  it("keeps core workspace actions and Activity Center available", function()
    local env = harness.boot_workspace_switcher({
      load_defaults = true,
      activity_center = true,
      bundled = {
        workspace_switcher = { enabled = false },
        activity_center = { enabled = true },
      },
    })
    local hollow = env.hollow

    assert.is_nil(hollow.ui.workspace.open_switcher())
    assert.equals("workspace_switcher", hollow.keymap.get("<C-S-p>"))
    assert.is_function(hollow.action.create_workspace)
    assert.is_function(hollow.action.rename_workspace)
    assert.is_function(hollow.action.close_workspace)
    assert.is_table(hollow.ui.activity)
    assert.equals("activity_center", hollow.keymap.get("<leader>a"))
    local fallback
    local switched
    env.host_api.switch_workspace = function(index)
      switched = index
    end
    hollow.ui.select.open = function(opts)
      fallback = opts
    end
    hollow.action.workspace_switcher()
    assert.is_table(fallback)
    assert.equals("Workspaces", fallback.prompt)
    local workspaces = fallback.items()
    assert.equals(41, workspaces[1].id)
    fallback.actions[1].fn(workspaces[1])
    assert.equals(0, switched)

    hollow._emit_builtin_event("term:notification", {
      pane_id = 101,
      title = "Build",
      message = "Activity still works",
      level = "info",
    })
    assert.equals(1, #hollow.activity.list({ view = "history" }))
    assert.is_table(hollow.ui.notify.show("Toast still works"))
  end)
end)
