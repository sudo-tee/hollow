local harness = require("tests.harness")

describe("config test suite", function()
  local env
  local hollow
  local recorded

  before_each(function()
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
      assert.equals(
        "#abcdef",
        recorded.config.theme.ui.accent,
        "config.set should forward config to the host"
      )
    end)

    it("updates stored state", function()
      hollow.config.set({ theme = { ui = { accent = "#abcdef" } } })
      assert.equals(
        "#abcdef",
        hollow.config.get("theme").ui.accent,
        "config.set should update stored state"
      )
    end)

    it("reads legacy unfocused cursors through the canonical option", function()
      hollow.config.set({ unfocused_pane = { cursor = false } })
      assert.equals(false, hollow.config.get("cursor").unfocused)
      hollow.config.set({
        cursor = { unfocused = "block_hollow" },
        unfocused_pane = { cursor = "bar" },
      })
      assert.equals("block_hollow", hollow.config.get("cursor").unfocused)
    end)

    it("replaces dock header slot lists instead of merging them", function()
      hollow.config.set({ dock_header = { left = { "hide", "undock" }, center = { "title" } } })
      hollow.config.set({ dock_header = { left = { "scope" }, center = {} } })
      local header = hollow.config.get("dock_header")
      assert.equals(1, #header.left)
      assert.equals("scope", header.left[1])
      assert.equals(0, #header.center)
    end)
  end)

  describe("config.snapshot", function()
    it("clones values", function()
      hollow.config.set({ theme = { ui = { accent = "#abcdef" } } })
      local snapshot = hollow.config.snapshot()
      snapshot.theme.ui.accent = "#000000"
      assert.equals(
        "#abcdef",
        hollow.config.get("theme").ui.accent,
        "config.snapshot should clone values"
      )
    end)
  end)

  describe("shader validation", function()
    it("forwards the path and returns the native diagnostic", function()
      local result = {
        valid = false,
        code = "shader_invalid",
        message = "Missing entry point: mainImage",
        target = "hlsl",
      }
      local selected_path
      env.host_api.shader_validate = function(path)
        selected_path = path
        return result
      end
      assert.equals(result, hollow.shader.validate("shader.glsl"))
      assert.equals("shader.glsl", selected_path)
    end)

    it("validates a candidate without changing the active shader", function()
      hollow.config.set({ custom_shader = "active.glsl" })
      env.host_api.shader_validate = function()
        return { valid = true, code = "ok", message = "", target = "glsl" }
      end
      assert.is_true(hollow.shader.validate("candidate.glsl").valid)
      assert.equals("active.glsl", hollow.config.get("custom_shader"))
    end)
  end)

  describe("package.path wiring", function()
    it("adds the config directory to package.path", function()
      assert.equals(
        "config",
        require("user_module").source,
        "config directory should be added to package.path"
      )
    end)

    it("adds lib_dir to package.path", function()
      hollow.config.set({ lib_dir = "src/lua/tests/fixtures/lib" })
      assert.equals(
        "lib",
        require("custom.module").source,
        "lib_dir should be added to package.path"
      )
    end)
  end)
end)
