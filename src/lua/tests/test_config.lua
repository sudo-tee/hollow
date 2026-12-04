package.path = "src/lua/?.lua;src/lua/?/init.lua;src/lua/?.lua;" .. package.path
local harness = require("tests.harness")

describe("config test suite", function()
  local env
  local hollow
  local recorded

  setup(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
  end)

  describe("config.set", function()
    it("forwards custom pane buttons and replaces the previous list", function()
      local action = function() end
      hollow.config.set({
        pane_controls = {
          "split_right",
          {
            icon = "◎",
            label = "Focus",
            action = action,
          },
        },
      })
      assert.equals(2, #recorded.config.pane_controls)
      assert.equals(action, recorded.config.pane_controls[2].action)

      hollow.config.set({ pane_controls = { "close" } })
      assert.same({ "close" }, hollow.config.get("pane_controls"))
      hollow.config.set({ pane_controls = false })
      assert.is_false(recorded.config.pane_controls)
      hollow.config.set({ pane_controls = true })
    end)

    it("restores pane buttons drawn with hollow.ui.icons", function()
      local icons = require("hollow.ui.icons")
      hollow.config.set({ pane_controls = false })
      hollow.config.set({ pane_controls = true })
      local zoom = recorded.config.pane_controls[4]
      assert.equals("zoom", zoom.action)
      assert.equals(icons.window_zoom, zoom.icon)
      assert.equals(icons.window_unzoom, zoom.alternate_icon)
    end)

    it("forwards config to the host", function()
      hollow.config.set({ theme = { ui = { accent = "#abcdef" } } })
      harness.assert_equal(
        recorded.config.theme.ui.accent,
        "#abcdef",
        "config.set should forward config to the host"
      )
    end)

    it("updates stored state", function()
      harness.assert_equal(
        hollow.config.get("theme").ui.accent,
        "#abcdef",
        "config.set should update stored state"
      )
    end)

    it("reads legacy unfocused cursors through the canonical option", function()
      hollow.config.set({ unfocused_pane = { cursor = false } })
      harness.assert_equal(hollow.config.get("cursor").unfocused, false)
      hollow.config.set({
        cursor = { unfocused = "block_hollow" },
        unfocused_pane = { cursor = "bar" },
      })
      harness.assert_equal(hollow.config.get("cursor").unfocused, "block_hollow")
    end)

    it("replaces dock header slot lists instead of merging them", function()
      hollow.config.set({ dock_header = { left = { "hide", "undock" }, center = { "title" } } })
      hollow.config.set({ dock_header = { left = { "scope" }, center = {} } })
      local header = hollow.config.get("dock_header")
      harness.assert_equal(#header.left, 1)
      harness.assert_equal(header.left[1], "scope")
      harness.assert_equal(#header.center, 0)
    end)
  end)

  describe("config.snapshot", function()
    it("clones values", function()
      local snapshot = hollow.config.snapshot()
      snapshot.theme.ui.accent = "#000000"
      harness.assert_equal(
        hollow.config.get("theme").ui.accent,
        "#abcdef",
        "config.snapshot should clone values"
      )
    end)
  end)

  describe("package.path wiring", function()
    it("adds the config directory to package.path", function()
      harness.assert_equal(
        require("user_module").source,
        "config",
        "config directory should be added to package.path"
      )
    end)

    it("adds lib_dir to package.path", function()
      hollow.config.set({ lib_dir = "src/lua/tests/fixtures/lib" })
      harness.assert_equal(
        require("custom.module").source,
        "lib",
        "lib_dir should be added to package.path"
      )
    end)
  end)
end)
