package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local clay = require("tests.clay_helpers")
local harness = require("tests.harness")

describe("activity composition", function()
  local env
  local hollow
  local theme = {
    title = "#112233",
    muted = "#223344",
    selection_fg = "#334455",
    selected_muted = "#445566",
    stale = "#556677",
  }

  before_each(function()
    env = harness.boot_activity_center()
    hollow = env.hollow
    env.recorded.now_ms = 3601234
    local entries = {
      {
        id = 1,
        kind = "notification",
        title = "First",
        message = "Detail",
        level = "info",
        workspace = "main",
        pending = false,
        timestamp_ms = 1234,
        pane_closed = true,
      },
      {
        id = 2,
        kind = "notification",
        title = "Second",
        message = "Detail",
        level = "info",
        workspace = "",
        pending = false,
        timestamp_ms = 1234,
      },
    }
    hollow.activity.list = function()
      return entries
    end
    hollow.activity.running = function()
      return {}
    end
    hollow.activity.summary = function()
      return { count = 0 }
    end
  end)

  local function item(id)
    return clay.children(hollow.ui, ":activity:item:" .. id)
  end

  local function text(nodes, value)
    for _, node in ipairs(nodes) do
      if node.text == value then
        return node
      end
    end
    error("missing text: " .. value)
  end

  it("keeps the Activity Center stylesheet valid against bundled themes", function()
    local styles = require("hollow.bundled.activity_center.activity_center.styles")
    for _, name in ipairs({ "hollow", "kanagawa-wave", "nord", "rose-pine" }) do
      styles:check(hollow.theme.resolve_widget("select", hollow.theme.get(name)))
    end
  end)

  it("preserves read, selected and stale style precedence", function()
    hollow.ui.activity.open({ theme = theme })
    local first, second = item(1), item(2)
    assert.equals(theme.selection_fg, text(first, "First").fg)
    assert.is_not.equal(true, text(first, "First").bold)
    assert.equals(theme.selected_muted, text(first, "Detail").fg)
    assert.equals(theme.selection_fg, text(first, "  1h").fg)
    assert.equals(theme.stale, text(first, "pane closed  ").fg)
    assert.equals(theme.muted, text(second, "Second").fg)
    assert.equals(theme.stale, text(second, "  1h").fg)
    env.get_key_handler()("arrow_down", 0)
    assert.equals(theme.muted, text(item(1), "First").fg)
    assert.equals(theme.stale, text(item(1), "  1h").fg)
    assert.equals(theme.selection_fg, text(item(2), "Second").fg)
    assert.equals(theme.selection_fg, text(item(2), "  1h").fg)
  end)

  it("keeps blank workspace and dismiss slots aligned", function()
    local calls = {}
    hollow.ui.workspace_color = function(name)
      calls[#calls + 1] = name
      return { fg = "#abcdef", bg = "#123456" }
    end
    hollow.ui.activity.open({ theme = theme })
    local first, second = item(1), item(2)
    assert.is_true(#calls > 0)
    for _, name in ipairs(calls) do
      assert.equals("main", name)
    end
    assert.equals("#abcdef", text(first, "main").fg)
    assert.equals("#123456", clay.label(hollow.ui, "main").bg)
    assert.is_not_nil(text(second, "    "))
    assert.equals(" ", second[#second].text)
  end)

  it("remeasures workspace columns when activity changes between renders", function()
    hollow.ui.activity.open({ theme = theme })
    local entries = hollow.activity.list()
    entries[1].workspace = "long-workspace"
    env.get_key_handler()("arrow_down", 0)
    assert.is_truthy(text(item(1), "long-workspace"))
    assert.is_not_nil(text(item(2), string.rep(" ", 14)))

    entries[1].workspace = ""
    env.get_key_handler()("arrow_up", 0)
    for _, id in ipairs({ 1, 2 }) do
      for _, segment in ipairs(item(id)) do
        assert.is_false(segment.padding and segment.padding.left == 8 or false)
      end
    end
  end)

  it("keeps search prompt unbolded when the empty-result branch is shown", function()
    hollow.ui.activity.open({ theme = theme })
    env.get_key_handler()("slash", 0)
    env.get_key_handler()("z", 0)
    local prompt = assert(clay.text_node(hollow.ui, "/ "))
    assert.equals(theme.title, prompt.fg)
    assert.is_not.equal(true, prompt.bold)
    assert.is_not_nil(clay.text_node(hollow.ui, "No matching activity"))
  end)

  it("leaves search only when Backspace starts on an empty query", function()
    hollow.ui.activity.open({ view = "history" })
    local key = env.get_key_handler()
    key("slash", 0)
    key("z", 0)
    key("backspace", 0)
    assert.is_not_nil(clay.text_node(hollow.ui, "/ "))
    key("backspace", 0)
    assert.is_nil(clay.text_node(hollow.ui, "/ "))
    assert.is_not_nil(clay.text_node(hollow.ui, "History"))
  end)
end)
