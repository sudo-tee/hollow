package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

local function overlay_segments(hollow)
  local overlay = hollow.ui._overlay_state()[1]
  if overlay.clay then
    hollow.ui._layout_prepare(1200, 900, 8, 19)
    return hollow
      .tbl(hollow.ui._layout_tree)
      :filter(function(node)
        return node.kind == 2
      end)
      :get()
  end
  return hollow
    .tbl(overlay.rows)
    :flat_map(function(row)
      return row.segments or {}
    end)
    :get()
end

local function overlay_text(hollow)
  return hollow
    .tbl(overlay_segments(hollow))
    :map(function(node)
      return node.text or ""
    end)
    :join("")
end

local function bell_colors(hollow)
  local colors = {}
  for _, segment in ipairs(overlay_segments(hollow)) do
    if (segment.text or ""):find("󰂚", 1, true) then
      colors[#colors + 1] = segment.fg
    end
  end
  return colors
end

describe("program status in navigation overlays", function()
  local env, hollow, tree, working, blocked, failed

  before_each(function()
    env = harness.boot_workspace_switcher({ activity_center = true })
    hollow = env.hollow
    working = { { state = "working", progress = 25 } }
    blocked = { { state = "blocked", kind = "permission", attention = true } }
    failed = { { state = "error", attention = true } }
    local function pane(id, status)
      return { id = id, title = "shell", cwd = "/tmp/project", program_status = status }
    end
    tree = {
      {
        id = 41,
        index = 1,
        name = "main",
        is_active = true,
        tabs = {
          { id = 11, index = 1, title = "build", panes = { pane(101, working) } },
          {
            id = 12,
            index = 2,
            title = "tests",
            panes = { pane(102, blocked), pane(103, failed) },
          },
        },
      },
    }
    hollow.term.mux_tree = function()
      return tree
    end
  end)

  after_each(function()
    hollow.ui.overlay.clear()
  end)

  it("colors pane bells by unread status", function()
    local levels = require("hollow.theme").resolve_widget("select").notify_levels
    hollow.ui.mux_navigator.open({ max_height = 20 })
    assert.same({ levels.warn, levels.error }, bell_colors(hollow))
    failed[1].attention = false
    tree[1].tabs[2].panes[2].has_bell = true
    hollow._emit_builtin_event("term:bell", { pane_id = 103 })
    assert.same({ levels.warn, levels.warn }, bell_colors(hollow))
  end)

  it("animates workspace indicators without rediscovery and uses state colors", function()
    tree[1].tabs[2].panes = {}
    local discoveries = 0
    hollow.ui.workspace.open_switcher({
      known_workspaces = function()
        discoveries = discoveries + 1
        return {}
      end,
    })
    local initial = discoveries
    assert.is_truthy(overlay_text(hollow):find("⠹ 25%", 1, true))
    local leading = require("tests.clay_helpers").children(hollow.ui, ":select:item:1:status")
    local found = false
    for _, node in ipairs(leading) do
      if node.text == "⠹ 25%" then
        found = true
      end
    end
    assert.is_true(found)
    local palette = hollow.theme.current().palette
    local function indicator_color(text)
      for _, segment in ipairs(overlay_segments(hollow)) do
        if segment.text == text then
          return segment.fg
        end
      end
    end
    assert.equals(palette.bright_blue, indicator_color("⠹ 25%"))
    env.recorded.now_ms = env.recorded.now_ms + 100
    env.flush_deferred()
    assert.is_truthy(overlay_text(hollow):find("⠸ 25%", 1, true))
    assert.equals(initial, discoveries)
    working[1] = { state = "done" }
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    assert.equals(palette.bright_green, indicator_color("✓"))
    working[1] = { state = "error" }
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    assert.equals(palette.bright_red, indicator_color("✗"))
    working[1] = { state = "blocked", kind = "auth" }
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    assert.equals(palette.bright_yellow, indicator_color("󰌾"))
    working[1] = { state = "idle" }
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    assert.is_nil(overlay_text(hollow):find("󰌾", 1, true))
  end)

  it("expires the tab cache only while a working indicator is visible", function()
    local status = require("hollow.program_status")
    local records = { { state = "working" } }
    env.host_api.get_pane_program_status = function()
      return records
    end
    hollow.config.set({ top_bar_mode = "always" })
    hollow.ui.topbar.mount(hollow.ui.topbar.new({
      render = function()
        return {
          hollow.ui.bar.tabs({
            format = function(tab)
              local badge, state = status.badge(tab.panes)
              return hollow.ui.span((badge or "") .. tab.title, { fg = status.color(state) })
            end,
          }),
        }
      end,
    }))
    local first = hollow.ui._topbar_state()
    assert.equals("⠹ shell", first.items[1].tabs[1].text)
    local state = require("hollow.state").get()
    assert.equals(1300, state.ui.topbar_cache_expires_at)
    env.recorded.now_ms = 1299
    assert.equals(first, hollow.ui._topbar_state())
    env.recorded.now_ms = 1300
    assert.equals("⠸ shell", hollow.ui._topbar_state().items[1].tabs[1].text)
    records = { { state = "done" } }
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    assert.equals("✓ shell", hollow.ui._topbar_state().items[1].tabs[1].text)
    assert.is_nil(state.ui.topbar_cache_expires_at)
    records = { { state = "idle" } }
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    assert.equals("shell", hollow.ui._topbar_state().items[1].tabs[1].text)
    assert.is_nil(state.ui.topbar_cache_expires_at)
  end)

  it("refreshes aggregate workspace bell color without reopening", function()
    local levels = require("hollow.theme").resolve_widget("select").notify_levels
    hollow.ui.workspace.open_switcher()
    assert.same({ levels.error }, bell_colors(hollow))
    failed[1].attention = false
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 103 })
    assert.same({ levels.warn }, bell_colors(hollow))
    blocked[1].attention = false
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 102 })
    assert.same({}, bell_colors(hollow))
  end)

  it("uses highest pending inbox severity for the topbar bell", function()
    local levels = require("hollow.theme").resolve_widget("select").notify_levels
    local button =
      require("hollow.bundled.activity_center.activity_center.attention").topbar_button()
    hollow._emit_builtin_event("window:blurred", {})
    hollow.ui.notify.warn("warning")
    hollow.ui.notify.error("failure")
    assert.equals(levels.error, button.render().style.fg)
    hollow.activity.dismiss(hollow.activity.list()[1].id)
    assert.equals(levels.warn, button.render().style.fg)
    hollow.activity.dismiss_all()
    assert.equals("󰂜", button.render().text)
  end)

  it("shows pane badges and aggregate tab/workspace badges, including collapsed rows", function()
    hollow.ui.mux_navigator.open({ max_height = 20 })
    local text = overlay_text(hollow)
    assert.is_truthy(text:find("main ✗", 1, true))
    assert.is_truthy(text:find("Tab 1 ⠹ 25% : build", 1, true))
    assert.is_truthy(text:find("Tab 2 ✗ : tests", 1, true))
    assert.is_truthy(text:find("Pane 1 󰒃 : shell", 1, true))
    assert.is_truthy(text:find("Pane 2 ✗ : shell", 1, true))
    env.get_key_handler()("h", 0)
    text = overlay_text(hollow)
    assert.is_truthy(text:find("main ✗", 1, true))
    assert.is_nil(text:find("Tab 1", 1, true))
  end)

  it("refreshes navigator progress and clears without reopening or resetting search", function()
    hollow.ui.mux_navigator.open({ query = "main", max_height = 20 })
    overlay_text(hollow)
    working[1].progress = 80
    tree[1].tabs[2].panes[1].program_status = {}
    tree[1].tabs[2].panes[2].program_status = {}
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    local text = overlay_text(hollow)
    assert.is_truthy(text:find("main ⠹ 80%", 1, true))
    assert.is_nil(text:find("✗", 1, true))
    assert.is_nil(text:find("󰒃", 1, true))
    assert.is_truthy(text:find("/ main", 1, true))
    assert.equals(1, hollow.ui.overlay.depth())
  end)

  it("aggregates workspace status from inactive tabs without changing bell ordering", function()
    tree[1].tabs[2].panes[1].has_bell = true
    hollow.ui.workspace.configure({
      known_workspaces = function()
        return { "known" }
      end,
    })
    local items = hollow.ui.workspace.items()
    assert.equals("✗ ", items[1].program_status_badge)
    assert.is_true(items[1].has_bell)
    assert.is_nil(items[2].program_status_badge)
    hollow.ui.workspace.open_switcher()
    local text = overlay_text(hollow)
    assert.is_truthy(text:find("✗", 1, true))
    assert.is_truthy(text:find("󰂚", 1, true))
  end)

  it("refreshes open switcher status without rediscovery and preserves filter", function()
    local discoveries = 0
    hollow.ui.workspace.configure({
      cache_ttl_ms = 0,
      known_workspaces = function()
        discoveries = discoveries + 1
        return { "known" }
      end,
    })
    hollow.ui.workspace.open_switcher()
    overlay_text(hollow)
    local initial_discoveries = discoveries
    env.get_key_handler()("m", 0)
    tree[1].tabs[2].panes[1].program_status = {}
    tree[1].tabs[2].panes[2].program_status = {}
    working[1].progress = 90
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    local text = overlay_text(hollow)
    assert.is_truthy(text:find("⠹ 90%", 1, true))
    assert.is_nil(text:find("✗", 1, true))
    assert.is_truthy(text:find("Filter: m", 1, true))
    assert.is_nil(text:find("known", 1, true))
    tree[1].tabs[1].panes[1].program_status = {}
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    assert.is_nil(overlay_text(hollow):find("⠹", 1, true))
    assert.equals(initial_discoveries, discoveries)
    assert.equals(1, hollow.ui.overlay.depth())
  end)

  it("passes live badges to custom workspace formatters", function()
    local seen
    hollow.ui.workspace.open_switcher({
      format_item = function(item)
        seen = item.program_status_badge
        return item.name .. " " .. (seen or "")
      end,
    })
    overlay_text(hollow)
    assert.equals("✗ ", seen)
    tree[1].tabs[2].panes[2].program_status = {}
    overlay_text(hollow)
    assert.equals("󰒃 ", seen)
  end)

  it("refreshes workspace status and theme without losing navigation", function()
    hollow.ui.workspace.open_switcher({
      known_workspaces = function()
        return { "m-other" }
      end,
    })
    env.get_key_handler()("m", 0)
    env.get_key_handler()("arrow_down", 0)
    local before = overlay_text(hollow)
    assert.is_truthy(before:find("Filter: m", 1, true))
    assert.is_truthy(before:find("3/4", 1, true)) -- Category headers participate in navigation.
    failed[1].attention = false
    failed[1].state = "done"
    hollow.config.set({
      theme = { ui = { widgets = { select = { notify_levels = { warn = "#123456" } } } } },
    })
    local after = overlay_text(hollow)
    assert.is_truthy(after:find("Filter: m", 1, true))
    assert.is_truthy(after:find("3/4", 1, true))
    assert.is_nil(after:find("✗", 1, true))
    assert.same({ "#123456" }, bell_colors(hollow))
  end)

  it("reformats mutated workspace items live", function()
    local items = { { name = "main", cwd = "first", workspace_id = 41 } }
    harness.workspace_internal("source").items = function()
      return items
    end
    hollow.ui.workspace.open_switcher({
      format_item = function(item)
        return item.name .. ":" .. item.cwd
      end,
    })
    assert.is_truthy(overlay_text(hollow):find("main:first", 1, true))
    items[1].cwd = "second"
    assert.is_truthy(overlay_text(hollow):find("main:second", 1, true))
  end)

  it(
    "acknowledges picker bells without losing badges, preserves real bells, and re-arms",
    function()
      hollow.ui.mux_navigator.open({ max_height = 20 })
      assert.is_truthy(overlay_text(hollow):find("󰂚 Pane 1 󰒃", 1, true))
      blocked[1].attention = false
      failed[1].attention = false
      hollow._emit_builtin_event("term:program_status_changed", { pane_id = 102 })
      local text = overlay_text(hollow)
      assert.is_nil(text:find("󰂚", 1, true))
      assert.is_truthy(text:find("○ Pane 1 󰒃", 1, true))
      assert.is_truthy(text:find("○ Pane 2 ✗", 1, true))
      assert.is_truthy(text:find("󰒃", 1, true))
      assert.is_truthy(text:find("✗", 1, true))
      hollow.ui.overlay.clear()
      hollow.ui.workspace.open_switcher()
      text = overlay_text(hollow)
      assert.is_nil(text:find("󰂚", 1, true))
      assert.is_truthy(text:find("✗", 1, true))
      blocked[1].attention = true
      hollow._emit_builtin_event("term:program_status_changed", { pane_id = 102 })
      assert.is_truthy(overlay_text(hollow):find("󰂚", 1, true))
      hollow.ui.overlay.clear()
      blocked[1].attention = false
      tree[1].tabs[2].panes[1].has_bell = true
      hollow.ui.workspace.open_switcher()
      assert.is_truthy(overlay_text(hollow):find("󰂚", 1, true))
    end
  )

  it("opens the activity center from one persistent bell without clearing live status", function()
    hollow._emit_builtin_event("window:blurred", {})
    env.host_api.get_pane_program_status = function()
      return failed
    end
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 101 })
    hollow._emit_builtin_event("term:bell", { pane_id = 101 })
    local button =
      require("hollow.bundled.activity_center.activity_center.attention").topbar_button()
    assert.equals("attention-button", button.id)
    assert.equals("󰂚 2", button.render().text)
    button.on_click()
    local text = overlay_text(hollow)
    assert.is_truthy(text:find("Activity", 1, true))
    assert.is_truthy(text:find("✗", 1, true))
    assert.is_truthy(text:find("Tasks", 1, true))
    hollow.activity.dismiss_all()
    assert.equals("󰂜", button.render().text)
    assert.equals("✗ ", require("hollow.program_status").workspace_badge(tree[1]))
    assert.is_true(failed[1].attention)
    for _, span in ipairs(hollow.ui.workspace.topbar_button()) do
      assert.is_nil((span.text or ""):find("󰂚", 1, true))
    end
  end)

  it("groups OSC bells and unread status together in workspace ordering", function()
    tree[2] = {
      id = 42,
      index = 2,
      name = "other",
      is_active = false,
      tabs = { { id = 13, panes = { { id = 104, cwd = "/tmp/other" } } } },
    }
    assert.equals(41, hollow.ui.workspace.items()[1].workspace_id)
    tree[2].tabs[1].panes[1].has_bell = true
    assert.equals(42, hollow.ui.workspace.items()[1].workspace_id)
    blocked[1].attention = false
    failed[1].attention = false
    assert.equals(42, hollow.ui.workspace.items()[1].workspace_id)
  end)

  it("keeps inactive workspace badges live in both pickers through real Lua snapshots", function()
    -- Do not mock mux_tree: exercise workspace -> tab -> pane snapshots.
    local host = _G.host_api
    host.split_pane({}) -- Allocate the background pane in the host fixture.
    host.current_pane_id = function()
      return 101
    end
    host.current_tab_id = function()
      return 11
    end
    host.pane_is_focused = function(id)
      return id == 101
    end
    host.get_workspace_count = function()
      return 2
    end
    host.get_workspace_id = function(index)
      return 41 + index
    end
    host.get_workspace_name = function(index)
      return index == 0 and "main" or "background"
    end
    host.get_workspace_tab_count = function()
      return 1
    end
    host.get_workspace_tab_id_at = function(index)
      return 11 + index
    end
    host.get_tab_pane_count = function()
      return 1
    end
    host.get_tab_pane_id_at = function(tab)
      return tab == 11 and 101 or 102
    end
    host.get_tab_active_pane_id = host.get_tab_pane_id_at
    host.pane_exists = function()
      return true
    end
    host.get_pane_program_status = function(id)
      return id == 102 and blocked or {}
    end
    -- Reload term API to remove the per-test mux_tree stub.
    require("hollow.term").setup(hollow, host)
    local snapshots = hollow.term.mux_tree()
    assert.is_false(snapshots[2].is_active)
    assert.equals("blocked", snapshots[2].tabs[1].panes[1].program_status[1].state)
    hollow.ui.mux_navigator.open({ max_height = 20 })
    assert.is_truthy(overlay_text(hollow):find("background 󰒃", 1, true))
    assert.is_truthy(overlay_text(hollow):find("󰂚 Pane 1 󰒃", 1, true))
    blocked[1] = { state = "working", progress = 80 }
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 102 })
    assert.is_truthy(overlay_text(hollow):find("background ⠹ 80%", 1, true))
    assert.is_nil(overlay_text(hollow):find("󰂚 Pane 1 ⠹", 1, true))
    hollow.ui.overlay.clear()
    hollow.ui.workspace.open_switcher()
    assert.is_truthy(overlay_text(hollow):find("⠹ 80%", 1, true))
    blocked[1] = { state = "blocked", kind = "auth", attention = true }
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 102 })
    assert.is_truthy(overlay_text(hollow):find("󰌾", 1, true))
    assert.is_truthy(overlay_text(hollow):find("󰂚", 1, true))
    local items = hollow.ui.workspace.items()
    for _, item in ipairs(items) do
      if item.workspace_id == 42 then
        assert.is_true(item.program_status_attention)
        assert.is_false(item.has_bell)
      end
    end
    blocked[1] = nil
    hollow._emit_builtin_event("term:program_status_changed", { pane_id = 102 })
    assert.is_nil(overlay_text(hollow):find("󰌾", 1, true))
    assert.is_nil(overlay_text(hollow):find("󰂚", 1, true))
  end)
end)
