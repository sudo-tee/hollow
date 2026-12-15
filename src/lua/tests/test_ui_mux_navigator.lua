local clay = require("tests.clay_helpers")
local harness = require("tests.harness")

describe("UI mux navigator test suite", function()
  local env
  local hollow
  local recorded
  local host_api
  local on_key

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
    host_api = env.host_api
    on_key = env.get_key_handler()
    hollow.term.set_pane_foreground_process(101, "zig build")
    host_api.set_pane_bell(101, true)
  end)

  describe("mux navigator overlay", function()
    before_each(function()
      hollow.ui.mux_navigator.open({
        filter = "pane_bell",
        title = "Attention",
        max_height = 12,
      })
    end)

    it("renders pane labels and markers", function()
      assert.is_not_nil(hollow.ui._overlay_state(), "mux navigator should create an overlay")
      local mux_overlay_text = clay.text(hollow.ui)
      assert.is_true(
        mux_overlay_text:find("zig build", 1, true) ~= nil,
        "mux navigator should show foreground process as pane label"
      )
      assert.is_true(
        mux_overlay_text:find("Tab 1: shell", 1, true) ~= nil,
        "mux navigator should prefix tab labels with tab index"
      )
      assert.is_true(
        mux_overlay_text:find("Pane 1: zig build", 1, true) ~= nil,
        "mux navigator should prefix pane labels with pane index"
      )
    end)

    it("shows pane cwd as a right-aligned detail", function()
      local cwd_detail_fg
      for _, segment in ipairs(clay.nodes(hollow.ui)) do
        if segment.text == "/tmp/project" then
          cwd_detail_fg = segment.fg
        end
      end
      local subtle_fg = require("hollow.color").brighten_hex_color(
        require("hollow.theme").current().palette.background,
        0.35,
        require("hollow.theme").current().palette.foreground
      )
      assert.is_true(
        clay.text(hollow.ui):find("/tmp/project", 1, true) ~= nil,
        "mux navigator should show pane cwd as a right-aligned detail"
      )
      assert.is_true(cwd_detail_fg ~= nil, "mux navigator should render the pane cwd detail")
      assert.equals(subtle_fg, cwd_detail_fg, "mux navigator should color pane cwd subtly")
    end)

    it("keeps bell markers yellow and processes green", function()
      local theme = hollow.ui.resolve_theme("select")
      local bell_marker_count = 0
      local saw_green_process = false
      for _, segment in ipairs(clay.nodes(hollow.ui)) do
        if segment.text == "󰂚 " and segment.fg == theme.notify_levels.warn then
          bell_marker_count = bell_marker_count + 1
        end
        if segment.text == ": zig build" and segment.fg == theme.notify_levels.success then
          saw_green_process = true
        end
      end
      assert.equals(
        2,
        bell_marker_count,
        "mux navigator should use the bell icon for both the attention filter and pane marker"
      )
      assert.is_true(saw_green_process, "mux navigator should color foreground processes green")
      assert.is_true(
        clay.text(hollow.ui):find("Pane attention", 1, true) ~= nil,
        "mux navigator should show active filter"
      )
    end)

    it("cycles filters on f", function()
      assert.is_true(on_key("f", 0), "mux navigator should cycle filters")
      assert.is_true(
        clay.text(hollow.ui):find("Hidden panes", 1, true) ~= nil,
        "mux navigator filter key should select hidden panes after attention"
      )
      assert.is_true(on_key("f", 0), "mux navigator should cycle filters back")
      local mux_filter_text = clay.text(hollow.ui)
      assert.is_true(
        mux_filter_text:find("All panes", 1, true) ~= nil,
        "mux navigator filter key should select all panes"
      )
      hollow.ui.overlay.clear()
    end)
  end)

  describe("mux navigator search", function()
    it("searches by pane id", function()
      hollow.ui.mux_navigator.open({ max_height = 12 })
      assert.is_true(on_key("slash", 0), "mux navigator should enter search mode")
      assert.is_true(on_key("1", 0), "mux navigator should search pane ids")
      assert.is_true(on_key("0", 0), "mux navigator should continue searching pane ids")
      assert.is_true(on_key("1", 0), "mux navigator should complete pane id search")
      local mux_id_text = clay.text(hollow.ui)
      assert.is_true(
        mux_id_text:find("Pane 1: zig build", 1, true) ~= nil,
        "mux navigator should search by pane id"
      )
      hollow.ui.overlay.clear()
    end)
  end)

  describe("mux navigator actions", function()
    it("focuses a pane from a workspace row", function()
      hollow.ui.mux_navigator.open({ filter = "pane_bell", max_height = 12 })
      assert.is_true(on_key("enter", 0), "mux navigator should focus a pane from a workspace row")
      assert.equals(
        101,
        recorded.focus_pane_by_id,
        "workspace bell row should focus the matching pane"
      )
      hollow.ui.overlay.clear()
    end)

    it("moves between rows and focuses the selected pane", function()
      hollow.ui.mux_navigator.open({ filter = "pane_bell", max_height = 12 })
      assert.is_true(on_key("arrow_down", 0), "mux navigator should move to tab row")
      assert.is_true(on_key("arrow_down", 0), "mux navigator should move to pane row")
      assert.is_true(on_key("enter", 0), "mux navigator should focus selected pane")
      assert.equals(101, recorded.focus_pane_by_id, "mux navigator should focus pane by id")
    end)
  end)
end)
