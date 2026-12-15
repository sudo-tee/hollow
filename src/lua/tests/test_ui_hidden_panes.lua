local clay = require("tests.clay_helpers")
local harness = require("tests.harness")

describe("UI hidden panes test suite", function()
  local env
  local hollow
  local recorded
  local host_api
  local on_key
  local hidden_panes
  local icons
  local hidden_id

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
    host_api = env.host_api
    on_key = env.get_key_handler()
    hidden_panes = require("hollow.ui.widgets.hidden_panes")
    icons = require("hollow.ui.icons")
    hollow.term.split_pane({
      command = "lazygit",
      command_mode = "spawn",
      on_complete = function(result)
        hidden_id = result.pane_id
      end,
    })
    hollow.term.focus_pane_by_id(101)
  end)

  local function ctx()
    return require("hollow.ui.shared").widget_ctx()
  end

  local function find_topbar_item(id)
    for _, item in ipairs(hollow.ui._topbar_state().items or {}) do
      if item.id == id then
        return item
      end
    end
    return nil
  end

  describe("topbar badge", function()
    it("is absent while every pane is visible", function()
      assert.equals(false, hidden_panes.topbar_button(ctx()), "no badge without hidden panes")
    end)

    it("counts the active tab's hidden panes", function()
      host_api.set_pane_visible(hidden_id, false)
      local button = hidden_panes.topbar_button(ctx())
      assert.is_true(button ~= false, "badge should appear for hidden panes")
      assert.equals(icons.pane_hidden .. " 1", button.render().text, "badge shows count")
    end)

    it("is part of the configured topbar and can be disabled", function()
      host_api.set_pane_visible(hidden_id, false)
      hollow.ui.topbar.configure({ cwd = false, key_legend = false, time = false })
      hollow._emit_builtin_event("term:pane_layout_changed", { pane_id = hidden_id })
      assert.is_true(
        find_topbar_item("hidden-panes-button") ~= nil,
        "default topbar should include the hidden panes badge"
      )
      hollow.ui.topbar.configure({ hidden_panes = false })
      hollow._emit_builtin_event("term:pane_layout_changed", { pane_id = hidden_id })
      assert.is_true(
        find_topbar_item("hidden-panes-button") == nil,
        "hidden_panes = false should remove the badge"
      )
      hollow.ui.topbar.configure({ hidden_panes = true })
    end)

    it("opens the navigator on the hidden filter when clicked", function()
      host_api.set_pane_visible(hidden_id, false)
      hidden_panes.topbar_button(ctx()).on_click()
      local text = clay.text(hollow.ui)
      assert.is_true(text:find("Hidden panes", 1, true) ~= nil, "hidden filter active")
      assert.is_true(text:find("(hidden)", 1, true) ~= nil, "hidden pane tagged")
      assert.is_true(text:find("1 hidden", 1, true) ~= nil, "tab row summarizes hidden pane count")
      hollow.ui.overlay.clear()
    end)
  end)

  describe("mux navigator", function()
    it("filters to hidden panes only", function()
      host_api.set_pane_visible(hidden_id, false)
      hollow.ui.mux_navigator.open({ filter = "hidden", max_height = 12 })
      local text = clay.text(hollow.ui)
      assert.is_true(text:find("lazygit", 1, true) ~= nil, "hidden pane listed")
      assert.is_true(text:find("Pane 1:", 1, true) == nil, "visible pane filtered out")
      hollow.ui.overlay.clear()
    end)

    it("shows then focuses a hidden pane on activation", function()
      host_api.set_pane_visible(hidden_id, false)
      recorded.focus_pane_by_id = nil
      hollow.ui.mux_navigator.open({ filter = "hidden", max_height = 12 })
      assert.is_true(on_key("enter", 0), "workspace row should activate")
      assert.equals(hidden_id, recorded.set_pane_visible.id, "reveals hidden pane")
      assert.equals(true, recorded.set_pane_visible.visible, "reveal shows the pane")
      assert.equals(hidden_id, recorded.focus_pane_by_id, "then focuses it")
    end)

    it("toggles visibility of the selected pane with v", function()
      hollow.term.focus_pane_by_id(101)
      hollow.ui.mux_navigator.open({ max_height = 12 })
      -- Rows: workspace, tab, pane 101, pane 102.
      on_key("arrow_down", 0)
      on_key("arrow_down", 0)
      on_key("arrow_down", 0)
      assert.is_true(on_key("v", 0), "v should be handled")
      assert.equals(hidden_id, recorded.set_pane_visible.id, "v targets selected pane")
      assert.equals(false, recorded.set_pane_visible.visible, "v hides a visible pane")
      assert.is_true(on_key("v", 0), "v should be handled again")
      assert.equals(true, recorded.set_pane_visible.visible, "v shows a hidden pane")
      hollow.ui.overlay.clear()
    end)
  end)

  describe("docks", function()
    it("count hidden docks and list them under a docks group", function()
      host_api.set_pane_visible(hidden_id, true)
      hollow.term.dock_pane(hidden_id, { edge = "right" })
      assert.equals(false, hidden_panes.topbar_button(ctx()), "visible docks add nothing")
      host_api.set_pane_visible(hidden_id, false)
      local button = hidden_panes.topbar_button(ctx())
      assert.is_true(button ~= false, "a hidden dock shows the badge")
      assert.equals(icons.pane_hidden .. " 1", button.render().text, "dock is counted")

      hollow.ui.mux_navigator.open({ filter = "hidden", max_height = 12 })
      local text = clay.text(hollow.ui)
      assert.is_true(text:find("Global docks", 1, true) ~= nil, "global dock group")
      assert.is_true(text:find("Docks", 1, true) ~= nil, "dock pseudo tab")
      assert.is_true(text:find("Dock right", 1, true) ~= nil, "dock pane label")
      recorded.focus_pane_by_id = nil
      assert.is_true(on_key("enter", 0), "dock group should activate")
      assert.equals(hidden_id, recorded.focus_pane_by_id, "activation focuses the dock")
      hollow.ui.overlay.clear()
      hollow.term.undock_pane(hidden_id)
    end)
  end)
end)
