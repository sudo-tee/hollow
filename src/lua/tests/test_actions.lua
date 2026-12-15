local harness = require("tests.harness")

describe("actions test suite", function()
  local env
  local hollow
  local recorded

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
  end)

  describe("pane tab transfers", function()
    it("renders a fallback tab label and opens both real pickers", function()
      local clay = require("tests.clay_helpers")
      local original_tabs = hollow.term.tabs
      hollow.term.tabs = function()
        return {
          { id = 201, index = 1, title = "Source" },
          { id = 202, index = 2, title = "", pane = { foreground_process = "fish" } },
        }
      end
      local function click(label)
        for _, node in ipairs(clay.nodes(hollow.ui)) do
          if node.list_item and node.label and node.label:find(label, 1, true) then
            hollow.ui.dispatch_widget_event("overlay:click", { id = node.id, index = 1 })
            return
          end
        end
        error("missing palette item: " .. label)
      end
      local ok, err = pcall(function()
        hollow.ui.command_palette.open({ query = "Move current pane to another tab" })
        click("Move current pane to another tab")
        click("2: fish")
        click("Side by side")
        assert.equals(202, recorded.move_pane_to_tab.tab_id)
        assert.equals(0, (hollow.ui.overlay.depth()))
      end)
      hollow.term.tabs = original_tabs
      hollow.ui.overlay.clear()
      assert(ok, err)
    end)

    it("chooses a destination and orientation without switching before confirmation", function()
      local original_tabs = hollow.term.tabs
      local original_open = hollow.ui.command_palette.open
      local picker
      hollow.term.tabs = function()
        return {
          { id = 201, index = 1, title = "Source" },
          { id = 202, index = 2, title = "Destination" },
          { id = 203, index = 3, title = "", pane = { cwd = "/home/me/project" } },
          { id = 204, index = 4, title = "", pane = { title = "Pane title" } },
          { id = 205, index = 5, title = "" },
        }
      end
      hollow.ui.command_palette.open = function(opts)
        picker = opts
      end
      local ok, err = pcall(function()
        hollow.action.move_pane_to_tab()
        assert.equals(4, #picker.entries)
        assert.equals(202, picker.entries[1].tab_id)
        assert.equals("2: Destination", picker.entries[1].name)
        assert.equals("3: project", picker.entries[2].name)
        assert.equals("4: Pane title", picker.entries[3].name)
        assert.equals("5: Tab", picker.entries[4].name)
        picker.on_confirm(picker.entries[1])
        assert.equals(2, #picker.entries)
        picker.on_confirm(picker.entries[2])
        assert.equals(101, recorded.move_pane_to_tab.pane_id)
        assert.equals(202, recorded.move_pane_to_tab.tab_id)
        assert.equals("horizontal", recorded.move_pane_to_tab.direction)
      end)
      hollow.term.tabs = original_tabs
      hollow.ui.command_palette.open = original_open
      assert(ok, err)
    end)
  end)

  describe("quick_select actions", function()
    it("requests URL opening", function()
      hollow.action.quick_select()
      assert.equals("open", recorded.quick_select, "quick_select action should request URL opening")
    end)

    it("requests clipboard copy", function()
      hollow.action.quick_select_copy()
      assert.equals(
        "copy",
        recorded.quick_select,
        "quick_select_copy action should request clipboard copy"
      )
    end)
  end)

  describe("workspace actions", function()
    it("registers save_workspace in the action list", function()
      local entry
      for _, candidate in ipairs(hollow.action.list()) do
        if candidate.name == "save_workspace" then
          entry = candidate
          break
        end
      end
      assert.is_true(entry ~= nil, "save_workspace should be discoverable")
      assert.equals(
        "workspace",
        entry.category,
        "save_workspace should be listed under workspace actions"
      )
    end)

    it("exports to the active project directory", function()
      local saved_path
      local original_export_to = hollow.workspace.export_to
      local original_notify = hollow.ui.notify.info
      hollow.workspace.export_to = function(path)
        saved_path = path
      end
      hollow.ui.notify.info = function() end

      hollow.action.save_workspace()

      hollow.workspace.export_to = original_export_to
      hollow.ui.notify.info = original_notify
      assert.equals(
        "\\\\wsl.localhost\\main\\tmp\\project\\.hollow\\workspace.json",
        saved_path,
        "save_workspace should export to the project-local workspace path"
      )
    end)
  end)

  describe("registered action metadata", function()
    it("filters unavailable actions using the current action context", function()
      local available_context
      local hidden_runs = 0
      hollow.action.register("contextual_available", {
        run = function() end,
        desc = "Contextual visible marker",
        available = function(ctx)
          available_context = ctx
          return true
        end,
      })
      hollow.action.register("contextual_unavailable", {
        run = function()
          hidden_runs = hidden_runs + 1
        end,
        desc = "Contextual hidden marker",
        available = function()
          return false
        end,
      })

      local visible, hidden = false, false
      for _, entry in ipairs(hollow.action.list()) do
        visible = visible or entry.name == "contextual_available"
        hidden = hidden or entry.name == "contextual_unavailable"
      end

      assert.is_true(visible, "registered actions should remain available through action.list")
      assert.is_true(hidden, "action.list should retain unavailable action metadata")

      hollow.ui.command_palette.open({ query = "contextual" })
      hollow.ui._layout_prepare(1000, 800, 8, 19)
      local has_visible_row, has_hidden_row = false, false
      for _, row in ipairs(hollow.ui._layout_tree) do
        if row.list_item then
          local row_text = row.label or ""
          has_visible_row = has_visible_row
            or row_text:find("Contextual visible marker", 1, true) ~= nil
          has_hidden_row = has_hidden_row
            or row_text:find("Contextual hidden marker", 1, true) ~= nil
        end
      end
      assert.equals("contextual_available", available_context.name)
      assert.equals(0, available_context.args.n)
      assert.equals(101, available_context.pane.id)
      assert.equals(201, available_context.tab.id)
      assert.equals("main", available_context.workspace.name)
      assert.is_true(has_visible_row, "available action should have a palette row")
      assert.is_true(not has_hidden_row, "unavailable action should have no palette row")
      hollow.ui.overlay.clear()
      hollow.action.contextual_unavailable()
      assert.equals(1, hidden_runs, "availability should only affect palette visibility")
    end)

    it("hides actions when availability checks fail", function()
      hollow.action.register("contextual_broken", {
        run = function() end,
        desc = "Contextual broken marker",
        available = function()
          error("availability failed")
        end,
      })

      local found = false
      for _, entry in ipairs(hollow.action.list()) do
        found = found or entry.name == "contextual_broken"
      end
      assert.is_true(found, "action.list should retain actions whose check fails")

      hollow.ui.command_palette.open({ query = "Contextual broken marker" })
      hollow.ui._layout_prepare(1000, 800, 8, 19)
      local has_broken_row = false
      for _, row in ipairs(hollow.ui._layout_tree) do
        if row.list_item then
          has_broken_row = has_broken_row
            or (row.label or ""):find("Contextual broken marker", 1, true) ~= nil
        end
      end
      assert.is_true(not has_broken_row, "failed availability check should fail closed")
      hollow.ui.overlay.clear()
    end)

    it("registers declared chords as defaults", function()
      hollow.action.register("contextual_key_action", {
        run = function() end,
        keys = { "<C-S-h>" },
      })
      hollow.keymap.apply_defaults()

      assert.equals(
        "contextual_key_action",
        hollow.keymap.get("<C-S-h>"),
        "action keys should be installed through keymap defaults"
      )
    end)
  end)

  describe("configured quick-select", function()
    local selected_custom_text = nil
    before_each(function()
      hollow.config.set({
        quick_select = {
          actions = {
            filename = "open",
          },
          patterns = {
            {
              pattern = "ISSUE%-%d+",
              action = function(text, context)
                selected_custom_text = text .. ":" .. context.kind
              end,
            },
            {
              pattern = "FILE:%S+",
              action = { command = { "code", "{match}" } },
            },
          },
        },
      })
    end)

    it("adds matches for configured patterns", function()
      local configured_matches = recorded.quick_select_match_handler("open ISSUE-42 FILE:notes.txt")
      assert.equals(2, #configured_matches, "configured quick-select patterns should add matches")
      assert.equals(
        "ISSUE-42",
        configured_matches[1].text,
        "configured pattern should return matched text"
      )
      assert.equals(
        5,
        configured_matches[1].start_col,
        "configured pattern should return zero-based start column"
      )
    end)

    it("makes built-in pattern actions configurable", function()
      assert.equals(
        "open",
        recorded.quick_select_action_handler("filename", 0, "src/main.zig", "copy"),
        "built-in pattern actions should be configurable"
      )
    end)

    it("handles matches with custom callbacks", function()
      assert.equals(
        "handled",
        recorded.quick_select_action_handler("custom", 1, "ISSUE-42", "copy"),
        "custom callback action should handle match"
      )
      assert.equals(
        "ISSUE-42:custom",
        selected_custom_text,
        "custom callback should receive text and context"
      )
    end)

    it("substitutes matched text into command actions", function()
      local configured_command =
        recorded.quick_select_action_handler("custom", 2, "FILE:notes.txt", "copy")
      assert.equals(
        "code",
        configured_command[1],
        "command action should return configured executable"
      )
      assert.equals(
        "FILE:notes.txt",
        configured_command[2],
        "command action should substitute matched text"
      )
    end)
  end)

  describe("cross-domain panes", function()
    local dialog, workspace, docks, originals

    before_each(function()
      dialog, docks = nil, {}
      recorded.split_pane, recorded.new_tab, recorded.new_workspace = nil, nil, nil
      originals = {
        current_workspace = hollow.term.current_workspace,
        docks = hollow.term.docks,
        confirm = hollow.ui.confirm.open,
        entries = hollow.ui.command_palette.build_domain_entries,
      }
      hollow.config.set({
        default_domain = "wsl",
        domains = { wsl = { persist = true }, remote = { persist = true }, pwsh = {} },
      })
      hollow.term.current_workspace = function()
        return workspace
      end
      hollow.term.docks = function()
        return docks
      end
      hollow.ui.confirm.open = function(opts)
        dialog = opts
      end
    end)

    after_each(function()
      hollow.term.current_workspace = originals.current_workspace
      hollow.term.docks = originals.docks
      hollow.ui.confirm.open = originals.confirm
      hollow.ui.command_palette.build_domain_entries = originals.entries
    end)

    local function target(domain)
      hollow.ui.command_palette.build_domain_entries = function()
        return { { domain_name = domain } }
      end
    end

    local function labels()
      local result = {}
      for _, button in ipairs(dialog.buttons) do
        result[#result + 1] = button.text
      end
      return table.concat(result, " | ")
    end

    it("splits directly when the domain matches the session", function()
      workspace = { session_id = "s1", domain = "wsl" }
      target("wsl")
      hollow.action.split_vertical_in_domain()
      assert.equals(nil, dialog, "no dialog")
      assert.equals("wsl", recorded.split_pane.domain, "split sent")
    end)

    it("offers a workspace or a global dock for an ordinary domain", function()
      workspace = { session_id = "s1", domain = "wsl" }
      target("pwsh")
      hollow.action.split_horizontal_in_domain()
      assert.equals(nil, recorded.split_pane, "nothing sent before choosing")
      assert.equals("New workspace | Global dock | Cancel", labels(), "both choices offered")
      dialog.on_confirm("dock")
      assert.equals("global", recorded.split_pane.dock, "global dock")
      assert.equals("bottom", recorded.split_pane.edge, "edge follows the split")
      assert.equals("pwsh", recorded.split_pane.domain, "target domain kept")
    end)

    it("moves to a free edge when the preferred dock edge is taken", function()
      workspace = { session_id = "s1", domain = "wsl" }
      docks = { { dock = { scope = "global", edge = "right" } } }
      target("pwsh")
      hollow.action.split_vertical_in_domain()
      dialog.on_confirm("dock")
      assert.equals("bottom", recorded.split_pane.edge, "next free edge")
    end)

    it("offers only a new workspace for another persistent domain", function()
      workspace = { session_id = "s1", domain = "wsl" }
      target("remote")
      hollow.action.new_tab_in_domain()
      assert.equals("New workspace | Cancel", labels(), "no dock for sessions")
      dialog.on_confirm("workspace")
      assert.equals("remote", recorded.new_workspace.domain, "workspace on the target")
      assert.equals(nil, recorded.new_tab, "no tab sent")
    end)

    it("offers a session workspace for a persistent domain from an ordinary workspace", function()
      workspace = { domain = "pwsh" }
      target("remote")
      hollow.action.split_vertical_in_domain()
      assert.equals("New session workspace | Cancel", labels(), "session choice")
      dialog.on_confirm(false)
      assert.equals(nil, recorded.split_pane, "cancel sends nothing")
      assert.equals(nil, recorded.new_workspace, "cancel creates nothing")
    end)
  end)
end)
