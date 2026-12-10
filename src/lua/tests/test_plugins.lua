package.path = "src/lua/?.lua;src/lua/?/init.lua;src/lua/?.lua;" .. package.path
local harness = require("tests.harness")

describe("plugins test suite", function()
  local env
  local hollow
  local recorded

  setup(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
  end)

  describe("plugin setup", function()
    it("loads local plugins", function()
      local repo_root = assert(os.getenv("PWD"), "PWD should be set for runtime tests")
      local plugin_root = repo_root .. "/src/lua/tests/fixtures/plugins/localplugin"
      recorded.dirs[plugin_root] = true
      recorded.dirs[plugin_root .. "/lua"] = true
      recorded.dirs[plugin_root .. "/lua/localplugin"] = true
      recorded.dirs[plugin_root .. "/hollow_plugin"] = true
      recorded.files[plugin_root .. "/hollow_plugin/localplugin.lua"] = true
      _G.__plugin_autoloaded = nil
      _G.__plugin_setup_opts = nil
      hollow.plugins.setup({
        plugins = {
          { plugin_root, opts = { greeting = "hello" } },
        },
      })
      assert.same({
        { id = "localplugin", source = "local", enabled = true, status = "loaded" },
      }, hollow.plugins.list())
    end)

    it("sources autoload files", function()
      harness.assert_true(_G.__plugin_autoloaded == true, "plugin autoload files should be sourced")
    end)

    it("passes opts to plugin setup", function()
      harness.assert_equal(
        _G.__plugin_setup_opts.greeting,
        "hello",
        "plugin setup should receive opts"
      )
    end)

    it("normalizes local plugin specs", function()
      local repo_root = assert(os.getenv("PWD"), "PWD should be set for runtime tests")
      local plugin_root = repo_root .. "/src/lua/tests/fixtures/plugins/localplugin"
      harness.assert_equal(
        hollow.plugins._specs[1].source,
        "local",
        "plugin setup should normalize local plugin specs"
      )
      harness.assert_equal(
        hollow.plugins._specs[1].path,
        plugin_root,
        "plugin setup should keep absolute local plugin paths"
      )
    end)

    it("lists missing and failed external plugins", function()
      env.host_api.run_process = function()
        return { code = 1, stderr = "fixture clone failure" }
      end
      hollow.plugins.setup({ plugins = { "/missing-plugin", "user/failed-clone" } })
      local plugins = hollow.plugins.list()
      assert.matches("missing local plugin path", plugins[1].error, 1, true)
      assert.matches("fixture clone failure", plugins[2].error, 1, true)
      plugins[1].error = nil
      plugins[2].error = nil
      assert.same({
        { id = "missing-plugin", source = "local", enabled = true, status = "missing" },
        { id = "failed-clone", source = "git", enabled = true, status = "error" },
      }, plugins)
    end)
  end)

  describe("bundled plugins", function()
    local prefix = "hollow.bundled.plugin_test."
    local saved_path

    before_each(function()
      saved_path = package.path
      env = harness.boot()
      hollow = env.hollow
    end)

    after_each(function()
      package.path = saved_path
      for _, name in ipairs({ "disabled", "broken", "configured", "defaults", "autoload" }) do
        package.preload[prefix .. name] = nil
        package.loaded[prefix .. name] = nil
      end
    end)

    it("applies the shipped keymaps with an empty bundled manifest", function()
      dofile("conf/init.lua")
      hollow.plugins._finalize()

      assert.same({}, hollow.plugins.list())
      assert.equal("workspace_switcher", hollow.keymap.get("<C-S-p>"))
      assert.equal("activity_center", hollow.keymap.get("<C-S-.>"))
    end)

    it("skips disabled plugins, isolates errors, and applies keys after activation", function()
      local called = {}
      package.preload[prefix .. "disabled"] = function()
        called.disabled = true
      end
      package.preload[prefix .. "broken"] = function()
        return {
          setup = function()
            error("fixture setup failure")
          end,
        }
      end
      package.preload[prefix .. "autoload"] = function()
        called.autoload = true
      end
      package.preload[prefix .. "configured"] = function()
        assert.is_true(called.autoload)
        return {
          setup = function(opts)
            called.configured = opts
            hollow.action.register("bundled_test_action", {
              keys = { "<C-S-F7>", "<C-S-F8>" },
              run = function() end,
            })
          end,
        }
      end
      package.preload[prefix .. "defaults"] = function()
        return {
          setup = function(opts)
            called.defaults = opts
          end,
        }
      end
      hollow.plugins._bundled = {
        { id = "disabled", module = prefix .. "disabled" },
        { id = "broken", module = prefix .. "broken" },
        { id = "configured", module = prefix .. "configured", autoload = { prefix .. "autoload" } },
        { id = "defaults", module = prefix .. "defaults" },
      }
      hollow.plugins.setup({
        bundled = { disabled = { enabled = false }, configured = { opts = { greeting = "hello" } } },
      })
      hollow.plugins.setup({ plugins = {} })
      hollow.keymap.set("<C-S-F7>", "new_tab")
      assert.same({}, called)
      assert.is_nil(hollow.keymap.get("<C-S-F8>"))

      hollow.plugins._finalize()

      assert.same({ autoload = true, configured = { greeting = "hello" }, defaults = {} }, called)
      assert.equal("new_tab", hollow.keymap.get("<C-S-F7>"))
      assert.equal("bundled_test_action", hollow.keymap.get("<C-S-F8>"))

      local plugins = hollow.plugins.list()
      assert.matches("fixture setup failure", plugins[2].error, 1, true)
      plugins[2].error = nil
      assert.same({
        { id = "disabled", source = "bundled", enabled = false, status = "disabled" },
        { id = "broken", source = "bundled", enabled = true, status = "error" },
        { id = "configured", source = "bundled", enabled = true, status = "loaded" },
        { id = "defaults", source = "bundled", enabled = true, status = "loaded" },
      }, plugins)
      assert.matches("fixture setup failure", hollow.plugins.list()[2].error, 1, true)

      hollow.plugins.sync()
      assert.is_nil(env.recorded.process_run)

      local git_root = hollow.fs.data_dir() .. "/plugins/test-git-plugin"
      env.recorded.dirs[git_root .. "/.git"] = true
      hollow.plugins.setup({ plugins = { "user/test-git-plugin" } })
      assert.same({
        id = "test-git-plugin",
        source = "git",
        enabled = true,
        status = "loaded",
      }, hollow.plugins.list()[5])
      assert.is_nil(env.recorded.process_run)
      hollow.plugins.sync()
      assert.same({
        cmd = "git",
        args = { "-C", git_root, "pull", "--ff-only", "--recurse-submodules" },
      }, env.recorded.process_run)
    end)
  end)
end)
