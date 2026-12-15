local harness = require("tests.harness")

describe("workspace test suite", function()
  local env
  local hollow
  local recorded
  local host_api
  local flush_deferred
  local get_gui_ready_handler

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
    host_api = env.host_api
    flush_deferred = env.flush_deferred
    get_gui_ready_handler = env.get_gui_ready_handler
  end)

  it("toggles the last workspace by ID, ignoring renames and skipping closed workspaces", function()
    local ids, active, switches = { 41, 52, 63 }, 0, 0
    host_api.get_workspace_count = function()
      return #ids
    end
    host_api.get_workspace_id = function(index)
      return ids[index + 1]
    end
    host_api.get_active_workspace_index = function()
      return active
    end
    local function focus(index)
      active = index
      hollow._emit_builtin_event("workspace:changed", { workspace_index = index })
    end
    host_api.switch_workspace = function(index)
      switches = switches + 1
      focus(index)
    end

    hollow._emit_builtin_event("gui:ready", {})
    hollow.action.last_workspace()
    assert.equals(0, switches)
    focus(2)
    hollow._emit_builtin_event("workspace:changed", { workspace_index = 1 })
    hollow.action.last_workspace()
    assert.equals(0, active)
    hollow.action.last_workspace()
    assert.equals(2, active)

    focus(1)
    ids, active = { 52, 41 }, 0
    hollow.action.last_workspace()
    assert.equals(1, active)
    assert.equals(41, ids[active + 1])
    ids, active = { 41 }, 0
    hollow.action.last_workspace()
    assert.equals(3, switches)
  end)

  describe("workspace bootstrap", function()
    before_each(function()
      hollow.workspace.bootstrap({
        name = "proj",
        tabs = {
          {
            name = "editor",
            panes = {
              { cwd = ".", command = "nvim" },
              { cwd = "server", command = "npm run dev", size = 0.25 },
            },
          },
        },
      }, { base_dir = "/tmp/project" })
      flush_deferred()
    end)
    it("sets workspace default cwd", function()
      assert.equals(
        "/tmp/project",
        recorded.workspace_default_cwd,
        "workspace bootstrap should set workspace default cwd"
      )
    end)

    it("creates split panes with commands", function()
      assert.equals(
        "npm run dev",
        recorded.split_pane.command,
        "workspace bootstrap should create split panes"
      )
    end)

    it("maps pane size to split ratio", function()
      assert.equals(
        0.25,
        recorded.split_pane.ratio,
        "workspace bootstrap should map pane size to split ratio"
      )
    end)

    it("creates one split for a two-pane tab", function()
      assert.equals(
        1,
        #recorded.split_pane_calls,
        "workspace bootstrap should create one split for a two-pane tab"
      )
    end)
  end)

  describe("main pane focus", function()
    before_each(function()
      hollow.workspace.bootstrap({
        tabs = {
          {
            panes = {
              { command = "nvim" },
              { command = "npm run dev", main = true },
            },
          },
        },
      })
      flush_deferred()
    end)
    it("focuses the pane marked main", function()
      assert.equals(
        102,
        recorded.focus_pane_by_id,
        "workspace bootstrap should focus the pane marked main"
      )
    end)

    it("marks the focused pane as main on export", function()
      local exported_main = hollow.workspace.export_current()
      assert.equals(
        true,
        exported_main.tabs[1].panes[2].main,
        "workspace export should mark the focused pane as main"
      )
    end)
  end)

  describe("linear splits", function()
    it("creates each linear split in sequence", function()
      hollow.workspace.bootstrap({
        tabs = {
          {
            panes = {
              { command = "nvim", domain = "wsl" },
              {
                command = "horizontal-pane",
                direction = "horizontal",
                size = 0.25,
                domain = "wsl",
              },
              { command = "vertical-pane", direction = "vertical", size = 0.6, domain = "wsl" },
            },
          },
        },
      })
      flush_deferred()
      assert.equals(
        2,
        #recorded.split_pane_calls,
        "workspace bootstrap should create each linear split in sequence"
      )
      assert.equals(
        "horizontal",
        recorded.split_pane_calls[1].direction,
        "workspace bootstrap should preserve the second pane split direction"
      )
      assert.equals(
        "vertical",
        recorded.split_pane_calls[2].direction,
        "workspace bootstrap should preserve the third pane split direction"
      )

      local exported = hollow.workspace.export_current()
      local directions = {}
      for _, pane in ipairs(exported.tabs[1].panes) do
        if pane.command ~= nil then
          directions[pane.command] = pane.direction
        end
      end
      assert.equals(
        "horizontal",
        directions["horizontal-pane"],
        "workspace export should preserve horizontal split direction"
      )
      assert.equals(
        "vertical",
        directions["vertical-pane"],
        "workspace export should preserve vertical split direction"
      )
      local sizes = {}
      for _, pane in ipairs(exported.tabs[1].panes) do
        if pane.command ~= nil then
          sizes[pane.command] = pane.size
        end
      end
      assert.equals(
        0.25,
        sizes["horizontal-pane"],
        "workspace export should preserve horizontal split size"
      )
      assert.equals(
        0.6,
        sizes["vertical-pane"],
        "workspace export should preserve vertical split size"
      )
    end)

    it("does not submit an empty split command", function()
      hollow.term.focus_pane_by_id(101)
      hollow.workspace.bootstrap({
        tabs = {
          {
            panes = {
              {},
              { cwd = "/tmp/project", command = "", direction = "horizontal" },
            },
          },
        },
      })
      flush_deferred()

      assert.equals(
        nil,
        recorded.split_pane.command,
        "workspace bootstrap should treat an empty split command as absent"
      )
    end)
  end)

  describe("project-local paths", function()
    it("resolves the project-local path", function()
      hollow.term.focus_pane_by_id(101)
      assert.equals(
        "\\\\wsl.localhost\\main\\tmp\\project\\.hollow\\workspace.json",
        hollow.workspace.project_local_path("/tmp/project"),
        "workspace helper should resolve project-local path"
      )
    end)
  end)

  describe("auto bootstrap", function()
    before_each(function()
      recorded.files["\\\\wsl.localhost\\main\\tmp\\project\\.hollow\\workspace.json"] =
        "__workspace_spec__"
    end)
    it("requires explicit always mode", function()
      assert.equals(
        nil,
        hollow.workspace.resolve_auto_bootstrap_path(),
        "workspace auto bootstrap should require explicit always mode"
      )
    end)

    it("ignores startup auto-bootstrap mode for explicit project bootstrap", function()
      assert.is_true(
        hollow.workspace.bootstrap_project("/tmp/project"),
        "explicit project bootstrap should ignore startup auto-bootstrap mode"
      )
    end)

    it("prefers project-local workspace files in always mode", function()
      hollow.config.set({ workspace = { auto_bootstrap = "always", default_layout = "default" } })
      assert.equals(
        "\\\\wsl.localhost\\main\\tmp\\project\\.hollow\\workspace.json",
        hollow.workspace.resolve_auto_bootstrap_path(),
        "auto bootstrap should prefer project-local workspace files"
      )
    end)

    it("runs on gui ready using the active pane cwd", function()
      hollow.config.set({ workspace = { auto_bootstrap = "always", default_layout = "default" } })
      local gui_ready = get_gui_ready_handler()
      assert.is_true(type(gui_ready) == "function", "core should register a gui ready handler")
      gui_ready()
      assert.equals(
        "/tmp/project",
        recorded.new_workspace.cwd,
        "auto bootstrap should run on gui ready using the active pane cwd"
      )
    end)
  end)

  describe("workspace export", function()
    it("reuses matching cwd without sending a shell cd", function()
      hollow.term.focus_pane_by_id(101)
      local send_count = #recorded.send_text
      hollow.workspace.bootstrap({
        tabs = {
          {
            panes = {
              { cwd = "/tmp/project", command = "nvim" },
            },
          },
        },
      })
      flush_deferred()

      assert.equals(
        "nvim\r",
        recorded.send_text[send_count + 1],
        "workspace bootstrap should send only restored command when cwd already matches"
      )
      assert.equals(
        send_count + 1,
        #recorded.send_text,
        "workspace bootstrap should not send a cwd-changing shell command"
      )
    end)

    it("creates a workspace with spawn cwd instead of sending a shell cd", function()
      hollow.term.focus_pane_by_id(101)
      local send_count = #recorded.send_text
      hollow.workspace.bootstrap({
        tabs = {
          {
            panes = {
              { cwd = "/tmp/other", command = "nvim" },
            },
          },
        },
      })
      flush_deferred()

      assert.equals(
        "/tmp/other",
        recorded.new_workspace.cwd,
        "workspace bootstrap should pass mismatched cwd to workspace creation"
      )
      assert.equals(
        "nvim",
        recorded.new_workspace.command,
        "workspace bootstrap should pass restored command to workspace creation"
      )
      assert.equals(
        send_count,
        #recorded.send_text,
        "workspace bootstrap should not send a cwd-changing shell command"
      )
    end)

    it("passes cwd to new tabs without replaying their startup command", function()
      hollow.term.focus_pane_by_id(101)
      local send_count = #recorded.send_text
      hollow.workspace.bootstrap({
        tabs = {
          {
            panes = {
              { cwd = "/tmp/project", command = "nvim" },
            },
          },
          {
            name = "server",
            panes = {
              { cwd = "/tmp/other", command = "npm run dev" },
            },
          },
        },
      })
      flush_deferred()

      assert.equals(
        "/tmp/other",
        recorded.new_tab.cwd,
        "workspace bootstrap should pass tab cwd to tab creation"
      )
      assert.equals(
        "npm run dev",
        recorded.new_tab.command,
        "workspace bootstrap should pass tab command to tab creation"
      )
      assert.equals(
        "nvim\r",
        recorded.send_text[send_count + 1],
        "workspace bootstrap should send startup command only to reused pane"
      )
      assert.equals(
        send_count + 1,
        #recorded.send_text,
        "workspace bootstrap should not replay newly created tab command"
      )
    end)

    it("removes generated cwd prefixes when exporting", function()
      host_api.set_pane_foreground_process(
        101,
        "cd -- '/tmp/project' && cd -- '/tmp/project' && nvim"
      )

      local exported = hollow.workspace.export_current()
      assert.equals(
        "nvim",
        exported.tabs[1].panes[1].command,
        "workspace export should persist command without generated cwd prefixes"
      )
    end)

    it("includes the active workspace name", function()
      local exported = hollow.workspace.export_current()
      assert.equals("main", exported.name, "workspace export should include active workspace name")
    end)

    it("includes pane cwd", function()
      local exported = hollow.workspace.export_current()
      assert.equals(
        "/tmp/project",
        exported.tabs[1].panes[1].cwd,
        "workspace export should include pane cwd"
      )
    end)

    it("omits split metadata for root pane", function()
      local exported = hollow.workspace.export_current()
      assert.equals(
        nil,
        exported.tabs[1].panes[1].direction,
        "workspace export should omit root pane direction"
      )
      assert.equals(
        nil,
        exported.tabs[1].panes[1].size,
        "workspace export should omit root pane size"
      )
    end)

    it("includes pane tags", function()
      hollow.term.set_pane_tags({ "test-runner", "primary" }, 101)
      local exported = hollow.workspace.export_current()
      assert.equals(
        "primary",
        exported.tabs[1].panes[1].tags[1],
        "workspace export should include pane tags"
      )
      assert.equals(
        "test-runner",
        exported.tabs[1].panes[1].tags[2],
        "workspace export should preserve pane tags"
      )
    end)

    it("omits empty commands when exporting", function()
      host_api.set_pane_foreground_process(101, "")

      local exported = hollow.workspace.export_current()
      assert.equals(
        nil,
        exported.tabs[1].panes[1].command,
        "workspace export should omit command when pane has no foreground process"
      )
    end)
  end)

  describe("docks", function()
    it("restores workspace and global docks and skips occupied slots", function()
      hollow.workspace.bootstrap({
        tabs = { { panes = { { command = "nvim" } } } },
        docks = { { edge = "bottom", command = "htop", size = 0.25 } },
        global_docks = { { edge = "right", command = "lazygit", size = 0.3, hidden = true } },
      })
      flush_deferred()
      local docked = {}
      for _, call in ipairs(recorded.split_pane_calls) do
        if call.dock ~= nil then
          docked[#docked + 1] = call
        end
      end
      assert.equals(2, #docked, "both docks are created")
      assert.equals("workspace", docked[1].dock, "workspace dock scope")
      assert.equals("bottom", docked[1].edge, "workspace dock edge")
      assert.equals(0.25, docked[1].ratio, "dock size maps to ratio")
      assert.equals("global", docked[2].dock, "global dock scope")
      assert.equals(false, recorded.set_pane_visible.visible, "hidden docks stay hidden")

      local exported = hollow.workspace.export_current()
      assert.equals("bottom", exported.docks[1].edge, "workspace docks export")
      assert.equals(0.25, exported.docks[1].size, "dock ratio exports as size")
      assert.equals("htop", exported.docks[1].command, "dock command exports")
      assert.equals("right", exported.global_docks[1].edge, "global docks export")
      assert.equals(true, exported.global_docks[1].hidden, "hidden dock exports")

      local again = #recorded.split_pane_calls
      hollow.workspace.bootstrap({
        tabs = { { panes = { { command = "nvim" } } } },
        global_docks = { { edge = "right", command = "lazygit" } },
      })
      flush_deferred()
      for index = again + 1, #recorded.split_pane_calls do
        assert.equals(nil, recorded.split_pane_calls[index].dock, "occupied dock skipped")
      end
    end)

    it("rejects dock entries without a valid edge", function()
      assert.is_true(not pcall(hollow.workspace.bootstrap, {
        tabs = { { panes = { {} } } },
        docks = { { command = "htop" } },
      }))
    end)
  end)

  describe("floating layout files", function()
    before_each(function()
      env = harness.boot()
      hollow, recorded, flush_deferred = env.hollow, env.recorded, env.flush_deferred
    end)

    it("exports a floating terminal loaded as a pill, with its restore bounds", function()
      local path = "/tmp/floating.json"
      recorded.files[path] = [[{
        "tabs": [{ "panes": [{ "minimized": true, "x": 0.2, "y": 0.3, "width": 0.4, "height": 0.5 }] }]
      }]]
      hollow.workspace.bootstrap(hollow.workspace.load(path))
      flush_deferred()

      local pane = hollow.workspace.export_current().tabs[1].panes[1]
      assert.is_true(pane.floating)
      assert.is_true(pane.minimized)
      assert.same({ 0.2, 0.3, 0.4, 0.5 }, { pane.x, pane.y, pane.width, pane.height })
    end)

    it("builds ordinary splits before floating leaves from the same file", function()
      hollow.workspace.bootstrap({
        tabs = {
          { panes = { {}, { command = "float", floating = true }, { command = "tiled" } } },
        },
      })
      flush_deferred()

      assert.equals("tiled", recorded.split_pane_calls[1].command)
      assert.equals("float", recorded.split_pane_calls[2].command)
      assert.is_true(recorded.split_pane_calls[2].floating)
    end)

    it("restores a minimized floating frame's nested splits from an export", function()
      local h = hollow
      h.workspace.bootstrap({
        tabs = {
          {
            panes = {
              {},
              { command = "first", minimized = true, width = 0.5 },
              { command = "bottom", floating = true },
              { command = "right", floating = true },
            },
          },
        },
      })
      flush_deferred()

      -- The outer divider is added before splitting its first child.
      local tabs = h.term.tabs()
      local first, bottom, right = table.unpack(tabs[1].panes, #tabs[1].panes - 2)
      local content = env.host_api.get_pane_content
      env.host_api.get_pane_content = function(id, include_tree)
        local value = content(id)
        if include_tree and id == first.id then
          value.floating_tree = {
            direction = "vertical",
            size = 0.35,
            first = { direction = "horizontal", size = 0.6, first = first.id, second = bottom.id },
            second = right.id,
          }
        end
        return value
      end
      local exported = h.json.decode(h.json.encode(h.workspace.export_current()))
      local panes = exported.tabs[1].panes
      local root_index = #panes - 2
      assert.is_true(panes[root_index].minimized)
      assert.equals(0.5, panes[root_index].width)
      local outer, inner = panes[root_index + 1], panes[root_index + 2]
      assert.same(
        { root_index, "vertical", 0.35 },
        { outer.split_from, outer.direction, outer.size }
      )
      assert.same(
        { root_index, "horizontal", 0.6 },
        { inner.split_from, inner.direction, inner.size }
      )

      local restored = harness.boot()
      local host = restored.host_api
      local split_pane = host.split_pane
      local split_sources = {}
      host.split_pane = function(opts)
        if opts.command == "right" or opts.command == "bottom" then
          split_sources[#split_sources + 1] = host.current_pane_id()
          assert.is_false(opts.floating)
        end
        split_pane(opts)
      end
      restored.hollow.workspace.bootstrap(exported)
      restored.flush_deferred()
      local minimized = restored.recorded.set_pane_minimized
      assert.is_true(minimized.minimized)
      assert.same({ minimized.id, minimized.id }, split_sources)
    end)
  end)
end)
