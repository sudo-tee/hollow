package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

describe("topbar contributions", function()
  local hollow, ui

  before_each(function()
    hollow = harness.boot().hollow
    ui = hollow.ui
    ui.topbar.configure({})
  end)

  local function find(id)
    for _, item in ipairs(ui._topbar_state().items) do
      if item.id == id then
        return item
      end
    end
  end

  it("adds, replaces and removes right buttons without changing custom bars", function()
    local function button(text)
      return function()
        return ui.button({ id = "plugin-button", text = text, on_click = function() end })
      end
    end
    ui.topbar.register("right", "plugin", button("One"))
    assert.is_not_nil(find("plugin-button"))
    ui.topbar.register("right", "plugin", button("Two"))
    assert.equals("Two", find("plugin-button").text)
    ui.topbar.mount(ui.topbar.new({
      render = function()
        return { ui.span("custom") }
      end,
    }))
    assert.is_nil(find("plugin-button"))
    ui.topbar.unmount()
    assert.is_not_nil(find("plugin-button"))
    assert.is_true(ui.topbar.unregister("right", "plugin"))
    assert.is_nil(find("plugin-button"))
    assert.is_false(ui.topbar.unregister("right", "plugin"))
  end)

  it("contributes workspace menu items for the clicked workspace", function()
    local called
    ui.topbar.register("workspace_menu", "plugin", function(workspace)
      return {
        {
          label = "Plugin action",
          action = function()
            called = workspace.id
          end,
        },
      }
    end)
    local workspace = ui._topbar_state().items[1]
    hollow._emit_builtin_event("topbar:context_menu", {
      id = workspace.id,
      bounds = { x = 0, y = 0, width = 50, height = 25 },
    })
    ui._layout_prepare(800, 300, 10, 20)
    local root = require("hollow.state").get().ui.overlay_stack[1]._layout_surface
    ui.dispatch_widget_event("overlay:click", { index = 1, id = root.namespace .. "row-6" })
    assert.equals(41, called)
  end)
end)
