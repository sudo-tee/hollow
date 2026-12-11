package.path = "src/lua/?.lua;src/lua/?/init.lua;src/lua/?.lua;" .. package.path
local harness = require("tests.harness")

describe("UI bars test suite", function()
  local env
  local hollow
  local recorded
  local state
  local host_api
  local on_key

  setup(function()
    env = harness.boot_workspace_switcher({ activity_center = true })
    hollow = env.hollow
    recorded = env.recorded
    state = env.state
    host_api = env.host_api
    on_key = env.get_key_handler()
  end)

  describe("configured topbar", function()
    local configured_topbar

    it("serializes workspace, separator, and tabs content", function()
      hollow.config.set({ top_bar_mode = "always" })
      hollow.ui.topbar.configure({
        separator = "|",
        cwd = false,
        key_legend = false,
        time = false,
        tabs = {
          fit = "content",
          format = function(tab)
            return "tab:" .. tab.title
          end,
        },
      })
      configured_topbar = hollow.ui._topbar_state()
      harness.assert_true(
        configured_topbar ~= nil,
        "topbar.configure should provide a default topbar widget"
      )
      harness.assert_equal(
        configured_topbar.items[1].kind,
        "segment",
        "configured topbar should serialize workspace content"
      )
      harness.assert_equal(
        configured_topbar.items[2].kind,
        "segment",
        "configured topbar should serialize separators"
      )
      harness.assert_equal(
        configured_topbar.items[3].kind,
        "tabs",
        "configured topbar should serialize tabs content"
      )
    end)

    it("creates a tab from the topbar button and opens a menu when shifted", function()
      hollow.config.set({
        domains = {
          main = { shell = "sh" },
          dev = { shell = "sh" },
        },
      })
      hollow.ui.topbar.configure({
        workspace = false,
        separator = false,
        tabs = false,
        cwd = false,
        key_legend = false,
        time = false,
      })

      local topbar = hollow.ui._topbar_state()
      harness.assert_equal(
        topbar.items[1].id,
        "new-tab-button",
        "configured topbar should include new-tab button"
      )
      harness.assert_equal(
        topbar.items[1].text,
        "+",
        "new-tab button should show plus when not shifted"
      )
      harness.assert_equal(
        topbar.items[1].style.padding.left,
        5,
        "plus should use symmetric left padding"
      )
      harness.assert_equal(
        topbar.items[1].style.padding.right,
        5,
        "plus should use symmetric right padding"
      )

      hollow._emit_builtin_event("topbar:hover", { id = "new-tab-button", shifted = true })
      harness.assert_equal(
        hollow.ui._topbar_state().items[1].text,
        "",
        "hovered new-tab button should show down arrow when shifted"
      )
      harness.assert_equal(
        hollow.ui._topbar_state().items[1].style.padding.left,
        5,
        "shifted icon should keep the same left padding"
      )
      harness.assert_equal(
        hollow.ui._topbar_state().items[1].style.padding.right,
        5,
        "shifted icon should keep the same right padding"
      )

      hollow._emit_builtin_event("topbar:hover", { id = "new-tab-button", shifted = false })
      harness.assert_equal(
        hollow.ui._topbar_state().items[1].text,
        "+",
        "new-tab button should return to plus when Shift is released"
      )

      env.flush_deferred()
      assert.equals("New tab", hollow.ui._topbar_tooltip().text)
      hollow._emit_builtin_event("topbar:hover", { id = "new-tab-button", shifted = true })
      assert.equals("New tab in a different domain", hollow.ui._topbar_tooltip().text)
      hollow._emit_builtin_event("topbar:hover", { id = "new-tab-button", shifted = false })
      assert.equals("New tab", hollow.ui._topbar_tooltip().text)

      hollow._emit_builtin_event("topbar:click", { id = "new-tab-button", shifted = false })
      harness.assert_equal(recorded.new_tab_calls, 1, "plain new-tab click should create a tab")
      harness.assert_true(recorded.new_tab.insert_at_end, "topbar new-tab click should append tab")

      hollow._emit_builtin_event("topbar:click", {
        id = "new-tab-button",
        shifted = true,
        bounds = { x = 100, y = 0, width = 20, height = 20 },
      })
      harness.assert_true(
        hollow.ui.overlay.depth() > 0,
        "shifted new-tab click should open a flat domain menu"
      )
      hollow.ui.overlay.clear()
    end)

    it("shows split and window buttons only when enabled and dispatches their clicks", function()
      hollow.ui.topbar.configure({ cwd = false, key_legend = false, time = false })

      local function button(id)
        for _, item in ipairs(hollow.ui._topbar_state().items) do
          if item.id == id then
            return item
          end
        end
      end

      assert.is_nil(button("split-right-button"))
      assert.is_nil(button("split-down-button"))
      assert.is_nil(button("window-minimize-button"))
      assert.is_nil(button("window-maximize-button"))
      assert.is_nil(button("window-close-button"))

      hollow.ui.topbar.configure({ split_right = true })
      assert.equals("", button("split-right-button").text)
      assert.is_nil(button("split-down-button"))
      assert.is_nil(button("window-minimize-button"))
      assert.is_nil(button("window-close-button"))

      hollow.ui.topbar.configure({
        split_down = true,
        minimize = true,
        maximize = true,
        close = { id = "close-test", text = "Close" },
      })
      assert.equals("", button("split-down-button").text)
      assert.equals("", button("window-minimize-button").text)
      assert.equals("", button("window-maximize-button").text)
      assert.equals("maximize", button("window-maximize-button").window_action)
      assert.equals("Close", button("close-test").text)
      assert.equals(4, button("window-minimize-button").style.margin.left)
      assert.equals(4, button("window-maximize-button").style.margin.left)
      assert.equals(4, button("close-test").style.margin.left)
      assert.equals(12, button("window-minimize-button").style.padding.left)
      assert.equals(12, button("close-test").style.padding.left)

      hollow.ui.topbar.configure({ minimize = false })
      assert.equals(4, button("close-test").style.margin.left)
      hollow.ui.topbar.configure({ minimize = true })

      local items = hollow.ui._topbar_state().items
      local on_right = false
      for _, item in ipairs(items) do
        if item.kind == "spacer" then
          on_right = true
        elseif item.id == "split-right-button" or item.id == "split-down-button" then
          assert.is_true(on_right)
          assert.is_nil(item.style.bg)
          assert.equals(item.style.padding.left, item.style.padding.right)
        end
      end

      hollow._emit_builtin_event("topbar:hover", { id = "split-right-button" })
      assert.is_not_nil(button("split-right-button").style.bg)
      assert.is_nil(button("split-down-button").style.bg)
      hollow._emit_builtin_event("topbar:leave", {})
      assert.is_nil(button("split-right-button").style.bg)

      local close_bg = button("close-test").style.bg
      hollow._emit_builtin_event("topbar:hover", { id = "close-test" })
      assert.equals("#c42b1c", button("close-test").style.bg:lower())
      hollow._emit_builtin_event("topbar:leave", {})
      assert.equals(close_bg, button("close-test").style.bg)

      local split = stub(host_api, "split_pane")
      local minimize = stub(host_api, "request_window_minimize")
      local maximize = stub(host_api, "request_window_toggle_maximize")
      local close = stub(host_api, "request_window_close")

      hollow._emit_builtin_event("topbar:click", { id = "split-right-button" })
      hollow._emit_builtin_event("topbar:click", { id = "split-down-button" })
      hollow._emit_builtin_event("topbar:click", { id = "window-minimize-button" })
      hollow._emit_builtin_event("topbar:click", { id = "window-maximize-button" })
      hollow._emit_builtin_event("topbar:click", { id = "close-test" })
      assert.stub(split).was.called_with({ direction = "vertical" })
      assert.stub(split).was.called_with({ direction = "horizontal" })
      assert.stub(minimize).was.called(1)
      assert.stub(maximize).was.called(1)
      assert.stub(close).was.called(1)
      split:revert()
      minimize:revert()
      maximize:revert()
      close:revert()

      hollow.ui.topbar.configure({
        split_right = false,
        split_down = false,
        minimize = false,
        maximize = false,
        close = false,
      })
      assert.is_nil(button("split-right-button"))
      assert.is_nil(button("split-down-button"))
      assert.is_nil(button("window-minimize-button"))
      assert.is_nil(button("window-maximize-button"))
      assert.is_nil(button("close-test"))
      local items = hollow.ui._topbar_state().items
      assert.equals("attention-button", items[#items - 1].id)
      assert.equals("", items[#items].text)
      assert.is_nil(items[#items].id)
      assert.equals(8, items[#items].style.padding.right)
    end)
    it(
      "reveals default tooltips with the current modal-style shortcut and cancels stale hovers",
      function()
        hollow.keymap.set("<C-S-x>", "split_horizontal")
        hollow.ui.topbar.configure({
          split_right = { tooltip = "Split beside" },
          split_down = true,
          close = true,
          minimize = { tooltip = false },
        })
        hollow.ui._topbar_state()

        hollow._emit_builtin_event("topbar:hover", { id = "split-right-button" })
        assert.is_nil(hollow.ui._topbar_tooltip())
        hollow._emit_builtin_event("topbar:hover", { id = "split-down-button" })
        env.flush_deferred()
        local tooltip = hollow.ui._topbar_tooltip()
        assert.equals("split-down-button", tooltip.id)
        assert.equals("Split down", tooltip.text)
        assert.equals("Ctrl+Shift+x", tooltip.shortcut)
        local palette = require("hollow.ui.shared").palette("overlay")
        assert.equals(palette.muted, tooltip.shortcut_fg)
        assert.equals(palette.hover_bg, tooltip.shortcut_bg)

        hollow.keymap.del("<C-S-x>")
        hollow.keymap.set("<A-x>", "split_horizontal")
        assert.equals("Alt+x", hollow.ui._topbar_tooltip().shortcut)
        hollow.keymap.del("<A-x>")
        hollow._emit_builtin_event("topbar:leave", {})
        assert.is_nil(hollow.ui._topbar_tooltip())

        hollow.ui._topbar_state()
        hollow._emit_builtin_event("topbar:hover", { id = "window-minimize-button" })
        env.flush_deferred()
        assert.is_nil(hollow.ui._topbar_tooltip())

        hollow.ui._topbar_state()
        hollow._emit_builtin_event("topbar:hover", { id = "window-close-button" })
        env.flush_deferred()
        assert.equals("Close window", hollow.ui._topbar_tooltip().text)
        assert.is_nil(hollow.ui._topbar_tooltip().shortcut)
        local close = stub(host_api, "request_window_close")
        hollow._emit_builtin_event("topbar:click", { id = "window-close-button" })
        assert.is_nil(hollow.ui._topbar_tooltip())
        assert.stub(close).was.called(1)
        close:revert()
        hollow._emit_builtin_event("topbar:leave", {})
        hollow.ui.topbar.configure({
          split_right = false,
          split_down = false,
          minimize = false,
          close = false,
        })
      end
    )

    it(
      "switches maximize/restore icons and suppresses default tooltip for Windows Snap Layouts",
      function()
        local function button(id)
          for _, item in ipairs(hollow.ui._topbar_state().items) do
            if item.id == id then
              return item
            end
          end
        end

        local maximized = false
        local prev_is_maximized = host_api.window_is_maximized
        local prev_is_windows = hollow.platform.is_windows
        local prev_titlebar = hollow.config.get("window_titlebar_show")
        host_api.window_is_maximized = function()
          return maximized
        end

        hollow.platform.is_windows = false
        hollow.config.set({ window_titlebar_show = false })
        hollow.ui.topbar.configure({ maximize = true })

        assert.equals("", button("window-maximize-button").text)
        assert.equals("maximize", button("window-maximize-button").window_action)
        hollow._emit_builtin_event("topbar:hover", { id = "window-maximize-button" })
        env.flush_deferred()
        assert.equals("Maximize window", hollow.ui._topbar_tooltip().text)

        maximized = true
        hollow._emit_builtin_event("topbar:invalidate", {})
        assert.equals("", button("window-maximize-button").text)
        assert.equals("Restore window", hollow.ui._topbar_tooltip().text)

        hollow.ui.topbar.configure({ maximize = { text = "Max", restore_text = "Res" } })
        assert.equals("Res", button("window-maximize-button").text)
        maximized = false
        hollow._emit_builtin_event("topbar:invalidate", {})
        assert.equals("Max", button("window-maximize-button").text)

        hollow.ui.topbar.configure({ maximize = false })
        hollow.ui.topbar.configure({ maximize = { text = "OnlyText" } })
        maximized = true
        hollow._emit_builtin_event("topbar:invalidate", {})
        assert.equals("OnlyText", button("window-maximize-button").text)

        -- On Windows with custom chrome, the native Snap Layouts flyout replaces the default tooltip.
        hollow._emit_builtin_event("topbar:leave", {})
        hollow.platform.is_windows = true
        hollow.config.set({ window_titlebar_show = false })
        hollow.ui.topbar.configure({ maximize = true })
        hollow.ui._topbar_state()
        hollow._emit_builtin_event("topbar:hover", { id = "window-maximize-button" })
        env.flush_deferred()
        assert.is_nil(hollow.ui._topbar_tooltip())

        -- Explicit custom tooltip still works when requested.
        hollow._emit_builtin_event("topbar:leave", {})
        hollow.ui.topbar.configure({ maximize = { tooltip = "Custom max" } })
        hollow.ui._topbar_state()
        hollow._emit_builtin_event("topbar:hover", { id = "window-maximize-button" })
        env.flush_deferred()
        assert.equals("Custom max", hollow.ui._topbar_tooltip().text)

        hollow._emit_builtin_event("topbar:leave", {})
        hollow.ui.topbar.configure({ maximize = false })
        host_api.window_is_maximized = prev_is_maximized
        hollow.platform.is_windows = prev_is_windows
        hollow.config.set({ window_titlebar_show = prev_titlebar })
      end
    )
  end)

  it("shows shortcut tooltips for the activity bell and workspace switcher", function()
    hollow.keymap.set("<leader>a", "activity_center")
    hollow.keymap.set("<C-S-p>", "workspace_switcher")
    hollow.ui.topbar.configure({})
    hollow.ui._topbar_state()

    hollow._emit_builtin_event("topbar:hover", { id = "attention-button" })
    env.flush_deferred()
    assert.equals("Activity Center", hollow.ui._topbar_tooltip().text)
    assert.equals("Leader a", hollow.ui._topbar_tooltip().shortcut)
    hollow._emit_builtin_event("topbar:leave", {})

    hollow.ui.topbar.mount(hollow.ui.topbar.new({
      render = function()
        return {
          hollow.ui.bar.workspace({
            format = function()
              return hollow.ui.workspace.topbar_button()
            end,
          }),
        }
      end,
    }))
    local normal = hollow.ui._topbar_state().items[1]
    hollow._emit_builtin_event("topbar:hover", { id = "workspace-switcher-button" })
    local hovered = hollow.ui._topbar_state().items[1]
    assert.equals(normal.style.bg, hovered.style.bg)
    assert.not_equals(normal.segments[2].fg, hovered.segments[2].fg)
    env.flush_deferred()
    assert.equals("Switch workspace", hollow.ui._topbar_tooltip().text)
    assert.equals("Ctrl+Shift+p", hollow.ui._topbar_tooltip().shortcut)
    hollow._emit_builtin_event("topbar:leave", {})
    assert.equals(normal.segments[2].fg, hollow.ui._topbar_state().items[1].segments[2].fg)
    assert.is_nil(hollow.ui._topbar_tooltip())
    hollow.ui.topbar.unmount()
    hollow.keymap.del("<leader>a")
    hollow.keymap.del("<C-S-p>")
  end)

  describe("tabs max_width", function()
    local topbar_with_max_width

    it("preserves short tab labels under max_width", function()
      hollow.ui.topbar.configure({
        separator = false,
        cwd = false,
        key_legend = false,
        time = false,
        workspace = false,
        tabs = {
          fit = "content",
          max_width = 20,
          format = function(tab)
            return {
              hollow.ui.span("prefix "),
              hollow.ui.span(tab.title),
            }
          end,
        },
      })
      topbar_with_max_width = hollow.ui._topbar_state()
      harness.assert_equal(
        topbar_with_max_width.items[1].kind,
        "tabs",
        "tabs-only topbar should serialize a tabs item"
      )
      harness.assert_equal(
        topbar_with_max_width.items[1].max_width,
        20,
        "tabs max_width should be preserved in serialized topbar state"
      )
      harness.assert_equal(
        topbar_with_max_width.items[1].tabs[1].text,
        "prefix shell",
        "short tab labels should remain unchanged under max_width"
      )
    end)

    -- Truncation is native (fitTabSegments) so it can use the laid-out width;
    -- serialized state keeps full text, styles and the clickable suffix.
    it("leaves long tab labels for native fitting", function()
      _G.host_api.set_tab_title_by_id(201, "this is a very looooong name that should be shorter")
      topbar_with_max_width = hollow.ui._topbar_state()
      local tab = topbar_with_max_width.items[1].tabs[1]
      harness.assert_equal(
        tab.text,
        "prefix this is a very looooong name that should be shorter",
        "serialized tab text should stay complete"
      )
      harness.assert_equal(tab.segments[1].text, "prefix ", "segments should stay split")
      harness.assert_equal(20, topbar_with_max_width.items[1].max_width, "cap stays native")
    end)
  end)

  describe("topbar mounting", function()
    it("auto-hides when no widgets render", function()
      hollow.ui.topbar.mount(hollow.ui.topbar.new({
        render = function()
          return {}
        end,
      }))
      harness.assert_true(
        hollow.ui._topbar_state() == nil,
        "topbar should auto-hide when no widgets render"
      )
      harness.assert_true(
        hollow.ui._topbar_layout() == nil,
        "topbar layout should auto-hide when no widgets render"
      )
      hollow.ui.topbar.unmount()
    end)

    it("overrides configured defaults when mounted", function()
      hollow.ui.topbar.configure({
        cwd = false,
        key_legend = false,
        time = false,
        tabs = false,
        workspace = {
          style = function()
            local ui_theme = hollow.config.get("resolved_theme").ui
            return {
              bg = ui_theme.top_bar.background,
              fg = ui_theme.widgets.all.title,
            }
          end,
        },
      })
      hollow.config.set({ theme = "hollow" })
      local topbar_before_theme_change = hollow.ui._topbar_state()
      harness.assert_equal(
        topbar_before_theme_change.items[1].style.bg,
        hollow.config.get("resolved_theme").ui.top_bar.background,
        "workspace segment should use the current resolved topbar background"
      )

      hollow.config.set({ theme = "nord" })
      local topbar_after_theme_change = hollow.ui._topbar_state()
      harness.assert_equal(
        topbar_after_theme_change.items[1].style.bg,
        hollow.config.get("resolved_theme").ui.top_bar.background,
        "theme changes should invalidate cached topbar workspace styles"
      )

      hollow.ui.topbar.mount(hollow.ui.topbar.new({
        render = function()
          return {
            hollow.ui.span("mounted"),
          }
        end,
      }))
      local mounted_topbar = hollow.ui._topbar_state()
      harness.assert_equal(
        mounted_topbar.items[1].text,
        "mounted",
        "mounted topbar should override configured defaults"
      )
      hollow.ui.topbar.unmount()
    end)
  end)

  describe("bottombar auto-hide", function()
    it("hides when no special widgets render", function()
      harness.assert_true(
        hollow.ui._bottombar_state() == nil,
        "bottombar should auto-hide when no special widgets render"
      )
      harness.assert_true(
        hollow.ui._bottombar_layout() == nil,
        "bottombar layout should auto-hide when inactive"
      )
    end)
  end)

  describe("leader mode", function()
    it("shows the mode widget and legend, then clears", function()
      hollow.ui.leader_preview.configure({ mode = "bottombar" })
      hollow.keymap.set_leader("<C-Space>", { timeout_ms = 1200 })
      hollow.keymap.set("<leader>x", function() end, { desc = "test leader" })
      local leader_key, leader_mods = hollow.keymap.parse_chord("<C-Space>")
      harness.assert_true(on_key(leader_key, leader_mods), "leader key should activate leader mode")
      local leader_bar = hollow.ui._bottombar_state()
      harness.assert_true(leader_bar ~= nil, "bottombar should show in leader mode")
      harness.assert_true(
        leader_bar.items[1].text:find("<leader>", 1, true) ~= nil,
        "leader mode widget should identify leader mode"
      )
      harness.assert_true(
        #leader_bar.items >= 2,
        "leader mode should render the mode widget and legend region"
      )
      harness.assert_true(
        leader_bar.items[#leader_bar.items].text:find("x", 1, true) ~= nil,
        "leader mode should show the next leader keys"
      )
      harness.assert_true(on_key("z", 0), "unmatched leader continuation should clear leader mode")
      harness.assert_true(
        hollow.ui._bottombar_state() == nil,
        "bottombar should clear immediately after leader mode resets"
      )
    end)
  end)

  describe("copy mode bottombar", function()
    it("shows copy mode status and legend", function()
      local leader_key, leader_mods = hollow.keymap.parse_chord("<C-Space>")
      harness.assert_true(
        on_key(leader_key, leader_mods),
        "leader key should activate leader mode again"
      )

      hollow.action.copy_mode()
      local copy_bar = hollow.ui._bottombar_state()
      harness.assert_true(copy_bar ~= nil, "bottombar should show in copy mode")
      harness.assert_true(
        copy_bar.items[1].text:find("COPY", 1, true) ~= nil,
        "copy mode widget should identify copy mode"
      )
      harness.assert_true(
        copy_bar.items[2].text:find("/search", 1, true) ~= nil,
        "copy mode should show search status"
      )
      harness.assert_true(
        copy_bar.items[#copy_bar.items].text:find("Move", 1, true) ~= nil,
        "copy mode should show key legend hints"
      )
    end)

    it("hides after special modes clear", function()
      hollow.action.copy_mode_exit()
      on_key("z", 0)
      harness.assert_true(
        hollow.ui._bottombar_state() == nil,
        "bottombar should hide again after special modes clear"
      )
    end)
  end)

  describe("quick select bottombar", function()
    it("shows quick select mode and key legend", function()
      hollow._emit_builtin_event("quick_select:changed", { active = true, action = "open" })
      local quick_select_bar = hollow.ui._bottombar_state()
      harness.assert_true(quick_select_bar ~= nil, "bottombar should show in quick select mode")
      harness.assert_true(
        quick_select_bar.items[1].text:find("QUICK SELECT", 1, true) ~= nil,
        "quick select widget should identify mode"
      )
      harness.assert_true(
        quick_select_bar.items[2].text:find("open/copy", 1, true) ~= nil,
        "quick select widget should identify mixed action"
      )
      harness.assert_true(
        quick_select_bar.items[#quick_select_bar.items].text:find("Choose", 1, true) ~= nil,
        "quick select should show key legend hints"
      )
    end)

    it("hides after quick select exits", function()
      hollow._emit_builtin_event("quick_select:changed", { active = false, action = "open" })
      harness.assert_true(
        hollow.ui._bottombar_state() == nil,
        "bottombar should hide after quick select exits"
      )
    end)
  end)

  describe("quick select action event", function()
    it("exposes the executed action after quick-select exits", function()
      local quick_select_action_event = nil
      local quick_select_was_inactive_during_action = false
      hollow.events.once("quick_select:action_executed", function(payload)
        quick_select_action_event = payload
        quick_select_was_inactive_during_action = state.get().quick_select.active == false
      end)
      hollow._emit_builtin_event("quick_select:action_executed", {
        text = "src/main.zig",
        kind = "filename",
        action = "command",
        pattern_index = nil,
      })
      harness.assert_equal(
        quick_select_action_event.text,
        "src/main.zig",
        "quick-select action event should expose matched text"
      )
      harness.assert_equal(
        quick_select_action_event.kind,
        "filename",
        "quick-select action event should expose match kind"
      )
      harness.assert_equal(
        quick_select_action_event.action,
        "command",
        "quick-select action event should expose executed action"
      )
      harness.assert_true(
        quick_select_was_inactive_during_action,
        "quick-select should exit before action event dispatch"
      )
    end)
  end)
  it(
    "dispatches native bar handlers from the serialized snapshot without rendering again",
    function()
      local ui = hollow.ui
      local rendered, hits = 0, {}
      ui.topbar.mount(ui.topbar.new({
        render = function()
          rendered = rendered + 1
          return {
            ui.button({
              id = "inline-action",
              text = "Action",
              on_click = function()
                hits[#hits + 1] = "inline"
              end,
            }),
            ui.bar.custom({
              id = "custom-action",
              render = function()
                return ui.span("Custom")
              end,
              on_click = function()
                hits[#hits + 1] = "custom"
              end,
            }),
            ui.bar.custom({
              id = "custom-inner",
              render = function()
                return ui.span("Inner", {
                  id = "inner-action",
                  on_click = function()
                    hits[#hits + 1] = "nested"
                  end,
                })
              end,
            }),
          }
        end,
      }))
      assert.is_truthy(ui._topbar_state())
      local initial_renders = rendered
      hollow._emit_builtin_event("topbar:click", { id = "inline-action" })
      hollow._emit_builtin_event("topbar:click", { id = "custom-action" })
      hollow._emit_builtin_event("topbar:click", { id = "inner-action" })
      hollow._emit_builtin_event("topbar:click", { id = "no-such-node" })
      assert.same({ "inline", "custom", "nested" }, hits)
      assert.equals(initial_renders, rendered)
    end
  )

  it("keeps custom node handlers when rendered hover content owns the segment id", function()
    local ui = hollow.ui
    local hits = 0
    ui.topbar.mount(ui.topbar.new({
      render = function()
        return {
          ui.bar.custom({
            id = "custom-hover",
            render = function()
              return ui.span("Hover", { hover = { fg = "#ffffff" } })
            end,
            on_click = function()
              hits = hits + 1
            end,
          }),
        }
      end,
    }))
    local state = assert(ui._topbar_state())
    local id
    for _, item in ipairs(state.items) do
      id = id or item.id
    end
    assert.matches("^bar:auto:", id)
    hollow._emit_builtin_event("topbar:click", { id = id })
    assert.equals(1, hits)
  end)

  it("registers nested button callbacks and stops dispatching stale ones", function()
    local ui = hollow.ui
    local clicked, label = {}, "old"
    ui.topbar.mount(ui.topbar.new({
      render = function()
        return {
          ui.group({
            ui.span("nested", {
              id = "nested-action",
              on_click = function()
                clicked[#clicked + 1] = label
              end,
            }),
          }),
        }
      end,
    }))
    assert.is_truthy(ui._topbar_state())
    hollow._emit_builtin_event("topbar:click", { id = "nested-action" })
    assert.same({ "old" }, clicked)
    -- The previous tree is no longer mounted, so stale callbacks must not run.
    ui.topbar.unmount()
    ui.topbar.mount(ui.topbar.new({
      render = function()
        return { ui.span("replacement") }
      end,
    }))
    assert.is_truthy(ui._topbar_state())
    hollow._emit_builtin_event("topbar:click", { id = "nested-action" })
    assert.same({ "old" }, clicked)
  end)
end)
