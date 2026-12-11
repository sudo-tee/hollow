local harness = require("tests.harness")

describe("disabled Activity Center plugin", function()
  it("leaves core activity behavior and other defaults available", function()
    local env = harness.boot_activity_center({
      load_defaults = true,
      bundled = { activity_center = { enabled = false } },
    })
    local hollow = env.hollow

    assert.is_nil(hollow.ui.activity)
    assert.is_nil(hollow.action.activity_center)
    assert.is_nil(hollow.action.notification_history)
    assert.is_nil(hollow.keymap.get("<leader>a"))
    assert.is_nil(hollow.keymap.get("<C-S-.>"))
    assert.is_nil(hollow.keymap.get("<leader>h"))
    assert.equals("workspace_switcher", hollow.keymap.get("<C-S-p>"))

    hollow.activity.setup({ audible = true })
    env.host_api.play_activity_sound = function()
      env.recorded.activity_sounds = (env.recorded.activity_sounds or 0) + 1
    end
    hollow._emit_builtin_event("window:blurred", {})
    hollow._emit_builtin_event("term:notification", {
      pane_id = 101,
      title = "Build",
      message = "Still recorded",
      level = "info",
    })
    assert.equals(1, #hollow.activity.list({ view = "history" }))
    assert.is_table(hollow.ui.notify.show("Toast remains available"))

    hollow._emit_builtin_event("term:bell", { pane_id = 101 })
    assert.equals(2, env.recorded.activity_sounds)
    for _, item in ipairs(hollow.ui._topbar_state().items) do
      assert.is_not_equal("attention-button", item.id)
    end
    assert.is_not_nil(require("hollow.program_status").badge({
      { program_status = { { state = "blocked" } } },
    }))
  end)
end)
