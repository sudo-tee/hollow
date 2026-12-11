package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")
local json = require("dkjson")

describe("workspace switcher snapshot", function()
  it("preserves workspace rows and accessibility labels", function()
    local ui = harness.boot_workspace_switcher().hollow.ui
    ui.workspace.open_switcher()
    local surface = harness.workspace_overlay_surface()
    local nodes = json.decode(
      json.encode(surface:snapshot({ width = 800, height = 600, cell_w = 10, cell_h = 20 }))
    )
    local found
    for _, node in ipairs(nodes) do
      if node.list_item then
        found = true
      end
      for _, field in ipairs({ "id", "reveal", "scrollbar_id" }) do
        if node[field] then
          node[field] = node[field]:gsub("^layout:%d+:", "test:")
        end
      end
    end
    assert.is_true(found)
    harness.fixture("plugins/workspace_switcher/tests/fixtures/workspace_snapshot.json", nodes)
  end)

  it("starts branches right after the widest path", function()
    local ui = harness.boot_workspace_switcher().hollow.ui
    ui.workspace.configure({
      git_branch = true,
      known_workspaces = function()
        return {
          { name = "a", cwd = "/tmp/a", branch = "main" },
          { name = "b", cwd = "/tmp/longer/path", branch = "dev" },
        }
      end,
    })
    ui.workspace.open_switcher()
    local surface = harness.workspace_overlay_surface()
    local nodes = surface:snapshot({ width = 1200, height = 600, cell_w = 10, cell_h = 20 })
    local cwd_widths, branches = {}, 0
    for index, node in ipairs(nodes) do
      local row = type(node.id) == "string" and node.id:match("(.*):branch$")
      if row then
        branches = branches + 1
        for _, other in ipairs(nodes) do
          if other.id == row .. ":cwd" then
            cwd_widths[#cwd_widths + 1] = other.width
          end
        end
        assert.is_true(node.width > 0, "branch column " .. index .. " should be visible")
      end
    end
    assert.are.equal(2, branches)
    assert.are.same({ 170, 170 }, cwd_widths)
  end)

  it("widens to fit the longest branch", function()
    local ui = harness.boot_workspace_switcher().hollow.ui
    local branch = "feat/" .. string.rep("x", 60)
    local found = { { name = "a", cwd = "/tmp/longer/path", branch = "main" } }
    ui.workspace.configure({
      git_branch = true,
      known_workspaces = function()
        return found
      end,
    })
    ui.workspace.open_switcher()
    ui._layout_prepare(2000, 600, 10, 20)
    assert.are.equal(96, ui._layout_frame.width)
    ui.select.close()

    found[1].branch = branch
    ui.workspace.clear_cache()
    ui.workspace.open_switcher()
    ui._layout_prepare(2000, 600, 10, 20)
    ui._layout_prepare(2000, 600, 10, 20)
    -- status 2 + name 32 + gaps 2 + path 17 + branch 68 + chrome 8
    assert.are.equal(129, ui._layout_frame.width)
    local shown
    for _, node in ipairs(ui._layout_tree) do
      if type(node.text) == "string" and node.text:find("feat/", 1, true) then
        shown = node.text
      end
    end
    assert.is_truthy(shown and shown:find(branch, 1, true), shown)
  end)
end)
