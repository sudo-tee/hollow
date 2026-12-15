local clay = require("tests.clay_helpers")
local harness = require("tests.harness")

describe("UI workspace test suite", function()
  local env
  local hollow
  local recorded
  local on_key
  local workspace_actions

  before_each(function()
    env = harness.boot_workspace_switcher()
    hollow = env.hollow
    recorded = env.recorded
    on_key = env.get_key_handler()
    workspace_actions = harness.workspace_internal("actions")
  end)

  local function configure_sources()
    local function resolved(value)
      return {
        next = function(_, ok)
          ok(value)
        end,
      }
    end
    local host = {
      id = "workspace-test",
      generation = "g1",
      fs = {
        list = function()
          return resolved({ entries = { { name = "alpha" }, { name = "_scratch" } }, eof = true })
        end,
        stat = function()
          return resolved({ kind = "directory" })
        end,
      },
    }
    hollow.ui.workspace.configure({
      cache_ttl_ms = 0,
      sources = {
        {
          name = "Ubuntu",
          domain = "main",
          host = host,
          roots = {
            "/home/francis/Projects",
          },
        },
      },
      filter_item = function(item)
        local basename = hollow.util.basename(item.cwd)
        return basename and basename:sub(1, 1) ~= "_"
      end,
    })
  end

  describe("workspace switcher", function()
    it("includes open workspaces and agent-scanned roots", function()
      configure_sources()
      hollow.ui.workspace.items(true)
      env.flush_deferred()
      local workspace_items = hollow.ui.workspace.items()
      assert.equals(
        2,
        #workspace_items,
        "workspace switcher should include open workspaces and agent-scanned roots"
      )
      assert.equals(
        "main",
        workspace_items[1].name,
        "workspace switcher should dedupe an opened workspace against its known root entry"
      )
      assert.equals(
        "/tmp/project",
        workspace_items[1].cwd,
        "workspace switcher should preserve the remembered cwd for the opened workspace entry"
      )
      assert.equals(
        "alpha",
        workspace_items[2].name,
        "workspace switcher should keep host directory entries"
      )
      assert.equals(
        "/home/francis/Projects/alpha",
        workspace_items[2].cwd,
        "workspace switcher should preserve guest-native cwd for launch"
      )
    end)

    it("bootstraps project layouts with source cwd and domain", function()
      local bootstrapped_dir
      local bootstrapped_domain
      local original_bootstrap_project = hollow.workspace.bootstrap_project_async
      hollow.workspace.bootstrap_project_async = function(dir, domain)
        bootstrapped_dir = dir
        bootstrapped_domain = domain
        return hollow.async.promise(function(resolve)
          resolve(true)
        end)
      end

      workspace_actions.switch_to_workspace({
        name = "dots",
        cwd = "/home/francis/dots",
        domain = "unix",
        source = "local",
        is_open = false,
      })

      hollow.workspace.bootstrap_project_async = original_bootstrap_project
      assert.equals(
        "/home/francis/dots",
        bootstrapped_dir,
        "opening a known workspace should bootstrap its project cwd"
      )
      assert.equals("unix", recorded.new_workspace.domain, "preserve launch domain")
      assert.equals("unix", bootstrapped_domain, "preserve bootstrap host domain")
    end)

    it("waits for canonical WSL cwd before bootstrapping project layouts", function()
      hollow.config.set({ domains = { UbuntuWSL = { wsl_distro = "Ubuntu" } } })
      local bootstrapped_dir
      local original_bootstrap_project = hollow.workspace.bootstrap_project_async
      hollow.workspace.bootstrap_project_async = function(dir)
        bootstrapped_dir = dir
        return hollow.async.promise(function(resolve)
          resolve(true)
        end)
      end

      workspace_actions.switch_to_workspace({
        name = "dots",
        cwd = "/home/francis/Projects/dotfiles",
        domain = "UbuntuWSL",
        source = "local",
        is_open = false,
      })
      assert.equals(
        nil,
        bootstrapped_dir,
        "WSL workspace bootstrap should wait for shell cwd resolution"
      )

      hollow._emit_builtin_event("term:cwd_changed", {
        pane_id = 101,
        old_cwd = "/home/francis/Projects/dotfiles",
        new_cwd = "/home/francis/dots",
      })
      hollow.workspace.bootstrap_project_async = original_bootstrap_project
      assert.equals(
        "/home/francis/dots",
        bootstrapped_dir,
        "WSL workspace bootstrap should use canonical shell cwd"
      )
    end)

    it("passes SSH workspace cwd to the new pane", function()
      workspace_actions.open_new_workspace_from_item({
        name = "remote",
        cwd = "/srv/project",
        domain = "devbox",
        source = "ssh",
      })

      assert.equals(
        "/srv/project",
        recorded.new_workspace.cwd,
        "SSH workspace opening should pass remote cwd through pane creation"
      )
      assert.equals(
        nil,
        recorded.new_workspace.command,
        "SSH workspace opening should not inject cwd as a startup command"
      )
    end)

    it("renames an inactive open workspace by its stable ID", function()
      local active = hollow.term.current_workspace()
      local inactive = { id = 42, name = "other", domain = "main", is_active = false }
      local workspaces = hollow.term.workspaces
      local set_workspace_name = hollow.term.set_workspace_name
      local input_open = hollow.ui.input.open
      local set_name_args
      local input_opts

      hollow.term.workspaces = function()
        return { active, inactive }
      end
      hollow.term.set_workspace_name = function(name, workspace_id)
        set_name_args = { name = name, workspace_id = workspace_id }
      end
      hollow.ui.input.open = function(opts)
        input_opts = opts
      end

      workspace_actions.open_rename_input({
        id = "main:/tmp/other",
        workspace_id = inactive.id,
        name = inactive.name,
        cwd = "/tmp/other",
        domain = "main",
        is_open = true,
      })
      assert.equals("other", input_opts.default, "the selected workspace name is prefilled")
      input_opts.on_confirm("renamed")

      hollow.term.workspaces = workspaces
      hollow.term.set_workspace_name = set_workspace_name
      hollow.ui.input.open = input_open

      assert.equals("renamed", set_name_args.name, "the selected workspace is renamed")
      assert.equals(
        inactive.id,
        set_name_args.workspace_id,
        "rename targets the selected workspace without switching focus"
      )
    end)
  end)

  describe("workspace switcher overlay", function()
    local resolved_select_theme
    local workspace_overlay

    it("creates an overlay with semantic rows", function()
      hollow.ui.workspace.open_switcher()
      workspace_overlay = hollow.ui._overlay_state()
      assert.is_true(workspace_overlay ~= nil, "workspace switcher should create an overlay")
      assert.is_true(workspace_overlay[1].clay)
      resolved_select_theme = hollow.ui.resolve_theme("select")
      assert.equals(
        resolved_select_theme.panel_bg,
        clay.find(hollow.ui, ":dialog").bg,
        "workspace switcher should use the select panel background"
      )
      assert.equals(
        255,
        clay.find(hollow.ui, ":dialog").alpha or 255,
        "workspace switcher should default overlay chrome alpha to opaque"
      )
      assert.equals(
        resolved_select_theme.selection_bg,
        clay.find(hollow.ui, ":select:item:1").bg,
        "workspace switcher should use the select selected background for the active row"
      )
      assert.is_true(
        clay.find(hollow.ui, ":select:item:1").list_item == true,
        "workspace switcher entries should expose stable semantic row ids"
      )
    end)

    it("filters by the first key", function()
      configure_sources()
      hollow.ui.workspace.open_switcher()
      env.flush_deferred()
      assert.is_true(on_key("a", 0), "workspace switcher should consume first-key filtering")
      workspace_overlay = hollow.ui._overlay_state()
      assert.is_true(
        workspace_overlay ~= nil,
        "workspace switcher should remain open while filtering"
      )
      local filtered_workspace_text = clay.text(hollow.ui)
      assert.is_true(
        filtered_workspace_text:find("alpha", 1, true) ~= nil,
        "workspace switcher should match alpha on the first key"
      )
      hollow.ui.overlay.clear()
    end)

    it("ignores repeated switchers instead of stacking them", function()
      hollow.ui.workspace.open_switcher()
      hollow.ui.workspace.open_switcher()
      hollow.ui.workspace.open_switcher()
      assert.equals(1, hollow.ui.overlay.depth(), "repeated switchers must not stack")
      assert.equals("modal", hollow.ui._overlay_state()[1].stack_context, "switcher context")
      assert.is_true(on_key("escape", 0), "escape should close the current switcher")
      assert.equals(0, hollow.ui.overlay.depth(), "escape must not reveal an older switcher")
    end)

    it("keeps the filtered switcher open after closing a workspace", function()
      hollow.ui.workspace.open_switcher()
      assert.is_true(on_key("m", 0))
      assert.is_true(on_key("a", 0))
      assert.is_true(on_key("x", 2))
      assert.equals(41, recorded.close_workspace)

      local workspace_count = stub(env.host_api, "get_workspace_count", 0)
      hollow._emit_builtin_event("workspace:closed", { name = "main" })
      local text = clay.text(hollow.ui)
      workspace_count:revert()

      assert.equals(1, hollow.ui.overlay.depth())
      assert.is_truthy(text:find("ma", 1, true))
      assert.is_falsy(text:find("main", 1, true))
      assert.is_true(on_key("escape", 0))
    end)

    it("searches by basename", function()
      hollow.ui.workspace.open_switcher()
      workspace_overlay = hollow.ui._overlay_state()
      assert.is_true(
        workspace_overlay ~= nil,
        "workspace switcher should reopen for basename search test"
      )
      assert.is_true(
        on_key("h", 0),
        "workspace switcher should consume first key for basename search"
      )
      assert.is_true(
        on_key("o", 0),
        "workspace switcher should consume second key for basename search"
      )
      workspace_overlay = hollow.ui._overlay_state()
      assert.is_true(
        workspace_overlay ~= nil,
        "workspace switcher should remain open during basename search"
      )
      local basename_search_text = clay.text(hollow.ui)
      assert.is_true(
        basename_search_text:find("alpha", 1, true) == nil,
        "workspace switcher search should not match every /home path entry"
      )
      hollow.ui.overlay.clear()
    end)
  end)
end)

describe("Workspace switcher cross-domain metadata", function()
  local hollow
  local env

  before_each(function()
    env = harness.boot_workspace_switcher()
    hollow = env.hollow
    env.host_api.split_pane({ domain = "UbuntuWSL", cwd = "/srv/remote" })
    env.host_api.get_workspace_count = function()
      return 2
    end
    env.host_api.get_workspace_name = function(index)
      return index == 0 and "main" or "remote"
    end
    env.host_api.get_workspace_id = function(index)
      return index + 41
    end
    env.host_api.get_workspace_tab_count = function()
      return 1
    end
    env.host_api.get_workspace_tab_id_at = function(index)
      return index == 0 and 201 or 202
    end
    env.host_api.get_tab_active_pane_id = function(tab_id)
      return tab_id == 202 and 102 or 101
    end
    local pane_domain = env.host_api.get_pane_domain
    env.host_api.get_pane_domain = function(pane_id)
      return pane_id == 102 and "UbuntuWSL" or pane_domain(pane_id)
    end
    local pane_cwd = env.host_api.get_pane_cwd
    env.host_api.get_pane_cwd = function(pane_id)
      return pane_id == 102 and "/srv/remote" or pane_cwd(pane_id)
    end
    env.host_api.get_tab_pane_count = function()
      return 1
    end
    env.host_api.get_tab_pane_id_at = function(tab_id)
      return tab_id == 202 and 102 or 101
    end
  end)

  it("snapshots each workspace's own domain", function()
    local workspaces = hollow.term.workspaces()
    assert.equal("main", workspaces[1].domain)
    assert.equal("UbuntuWSL", workspaces[2].domain)
  end)

  it("keeps nested pane paths and domains when focus changes", function()
    local function remote_item()
      for _, item in ipairs(hollow.ui.workspace.items()) do
        if item.name == "remote" then
          return item
        end
      end
    end
    assert.equal("/srv/remote", remote_item().cwd)
    assert.equal("UbuntuWSL", remote_item().domain)
    env.host_api.get_active_workspace_index = function()
      return 1
    end
    env.host_api.current_tab_id = function()
      return 202
    end
    assert.equal("/srv/remote", remote_item().cwd)
    assert.equal("UbuntuWSL", remote_item().domain)
  end)

  it("renders domain badges separately from paths", function()
    hollow.ui.workspace.open_switcher()
    local found_domain, found_path = false, false
    for _, segment in ipairs(clay.nodes(hollow.ui)) do
      local text = segment.text or ""
      if text:find("UbuntuWSL", 1, true) then
        found_domain = true
        assert.equal(" UbuntuWSL ", text)
        assert.is_nil(text:find("[UbuntuWSL]", 1, true))
        assert.is_nil(text:find("/srv/remote", 1, true))
      end
      if text:find("/srv/remote", 1, true) then
        found_path = true
      end
      assert.is_nil(text:find("Open workspace", 1, true))
    end
    assert.is_true(found_domain)
    assert.is_true(found_path)
  end)

  it("preserves domain metadata while filtering", function()
    hollow.ui.workspace.open_switcher()
    assert.is_true(env.get_key_handler()("r", 0))
    local found_domain = false
    for _, segment in ipairs(clay.nodes(hollow.ui)) do
      if (segment.text or ""):find("UbuntuWSL", 1, true) then
        found_domain = true
      end
    end
    assert.is_true(found_domain)
  end)

  it("hides domain pills for a single domain without losing paths", function()
    hollow.ui.workspace.open_switcher()
    hollow.ui.select.close()
    env.host_api.get_pane_domain = function()
      return "UbuntuWSL"
    end
    hollow.ui.workspace.open_switcher()
    assert.is_truthy(clay.text(hollow.ui):find("/srv/remote", 1, true))
    for _, segment in ipairs(clay.nodes(hollow.ui)) do
      assert.is_nil((segment.text or ""):find("UbuntuWSL", 1, true))
    end
  end)
end)

describe("Workspace switcher bell attention", function()
  local hollow
  local tree

  before_each(function()
    hollow = harness.boot_workspace_switcher().hollow
    tree = {
      {
        id = 41,
        index = 1,
        name = "main",
        domain = "main",
        is_active = true,
        tabs = { { panes = { { has_bell = false } } } },
      },
      {
        id = 42,
        index = 2,
        name = "alpha",
        domain = "main",
        is_active = false,
        tabs = { { panes = { { has_bell = false } } } },
      },
      {
        id = 43,
        index = 3,
        name = "zulu",
        domain = "main",
        is_active = false,
        tabs = {
          { panes = { { has_bell = false } } },
          { panes = { { has_bell = false }, { has_bell = true } } },
        },
      },
    }
    hollow.term.mux_tree = function()
      return tree
    end
    hollow.ui.workspace.configure({
      known_workspaces = function()
        return { "known" }
      end,
    })
  end)

  it("prioritizes attention from any pane in any tab", function()
    local items = hollow.ui.workspace.items()
    assert.equals("zulu", items[1].name, "bell workspace should sort before quiet workspaces")
    assert.is_true(items[1].has_bell, "bell state should include inactive tabs and split panes")
    assert.equals("alpha", items[2].name, "quiet inactive workspace should retain its order")
    assert.equals("main", items[3].name, "quiet active workspace should retain its order")
    assert.equals("known", items[4].name, "known workspaces should remain after open workspaces")
    assert.equals(false, items[4].has_bell, "closed known workspaces should have no bell")
  end)

  it(
    "prioritizes active workspace attention and refreshes cleared bells without cache invalidation",
    function()
      tree[1].tabs[1].panes[1].has_bell = true
      local items = hollow.ui.workspace.items()
      assert.equals("zulu", items[1].name, "inactive bell workspace should remain first")
      assert.equals("main", items[2].name, "active bell workspace should precede quiet workspaces")
      assert.equals("alpha", items[3].name, "quiet workspace should follow bell workspaces")

      tree[1].tabs[1].panes[1].has_bell = false
      tree[3].tabs[2].panes[2].has_bell = false
      items = hollow.ui.workspace.items()
      assert.equals("alpha", items[1].name, "clearing bells should restore existing ordering")
      assert.equals("zulu", items[2].name, "cleared workspace should use normal ordering")
      assert.equals(
        false,
        items[2].has_bell,
        "bell state should not be cached with discovered items"
      )
      assert.equals(
        "main",
        items[3].name,
        "quiet active workspace should remain last among open workspaces"
      )
    end
  )

  it("renders a warning-colored bell icon on the first workspace row", function()
    hollow.ui.workspace.open_switcher()
    local overlay = hollow.ui._overlay_state()
    local warn = hollow.ui.resolve_theme("select").notify_levels.warn
    local saw_bell = false
    local row_text = assert(clay.find(hollow.ui, ":select:item:1")).label
    for _, segment in ipairs(clay.nodes(hollow.ui)) do
      if (segment.text or ""):find("󰂚", 1, true) then
        saw_bell = true
        assert.equals(warn, segment.fg, "bell icon should use notification warning color")
        assert.is_true(segment.bold, "bell icon should be bold")
      end
    end
    assert.is_true(saw_bell, "default workspace formatter should show bell icon")
    assert.is_true(
      row_text:find("zulu", 1, true) ~= nil,
      "first selectable row should be bell workspace"
    )
    hollow.ui.overlay.clear()
  end)
end)
