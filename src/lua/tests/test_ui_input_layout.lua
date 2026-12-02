package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

describe("Clay text-input overlay", function()
  local ui, stack
  before_each(function()
    ui = harness.boot().hollow.ui
    stack = require("hollow.state").get().ui.overlay_stack
  end)

  local function prepare()
    ui._layout_prepare(800, 600, 8, 19)
    return ui._layout_tree
  end

  local function field_text()
    local text, field = {}, false
    for _, node in ipairs(prepare()) do
      if node.scroll_x then
        field = true
      end
      if field and node.kind == 2 then
        assert.equals(2, node.wrap)
        text[#text + 1] = node.text
      end
    end
    return table.concat(text)
  end

  it("resolves scoped theme and metrics like explicit props", function()
    local c = ui.components
    local theme = { fg = "#111111", input_bg = "#222222" }
    local behavior = {
      render = function(palette)
        assert.equals(theme, palette)
        return {
          { text = "abc", style = { fg = "#333333" } },
          { text = " ", style = { bg = "#444444" } },
        }
      end,
    }
    local ctx = { cell_w = 10, cell_h = 20 }
    local serialize = require("hollow.ui.layout.serialize")
    local explicit =
      serialize(c.input({ behavior = behavior, theme = theme, ctx = ctx }), theme, "test:", ctx)
    local surface = ui.layout.new({
      theme = theme,
      render = function()
        return c.input({ behavior = behavior })
      end,
    })
    local actual = surface:snapshot(ctx)
    local expected = serialize(
      c.input({ behavior = behavior, theme = theme, ctx = ctx }),
      theme,
      surface.namespace,
      ctx
    )
    assert.same(expected, actual)
    assert.equals(5, explicit[1].padding.left)
    local named = ui.layout
      .new({
        theme = theme,
        render = function()
          return c.column({
            c.input({ behavior = behavior, id = "first", boxed = false }),
            c.input({ behavior = behavior, id = "second", style = { bg = "#555555" } }),
          })
        end,
      })
      :snapshot(ctx)
    assert.is_nil(named[2].bg)
    assert.matches("first:viewport$", named[3].id)
    assert.matches("first:caret$", named[3].reveal)
    assert.equals("#555555", named[8].bg)
    assert.matches("second:viewport$", named[9].id)
  end)

  it("resolves input override and run tokens using the explicit theme", function()
    local outer = { fg = "#111111", input_bg = "#222222", muted = "#333333" }
    local inner = { fg = "#aaaaaa", input_bg = "#bbbbbb", muted = "#cccccc" }
    local behavior = {
      render = function(theme)
        assert.equals(inner, theme)
        return {
          { text = "value", style = { fg = "muted" } },
          { text = " ", style = { bg = "muted", fg = "fg" } },
        }
      end,
    }
    local surface = ui.layout.new({
      theme = outer,
      render = function()
        return ui.components.input({ behavior = behavior, theme = inner, style = { bg = "muted" } })
      end,
    })
    local nodes = surface:snapshot()
    assert.equals("#cccccc", nodes[1].bg)
    assert.equals("#cccccc", nodes[4].fg)
    assert.equals("#cccccc", nodes[5].bg)
    assert.equals("#aaaaaa", nodes[6].fg)
  end)

  it("shows a muted display-only placeholder only while the behavior is empty", function()
    local theme = {
      fg = "#111111",
      input_fg = "#ffffff",
      input_bg = "#000000",
      muted = "#0000ff",
      cursor_fg = "#ffffff",
      cursor_bg = "#555555",
    }
    local behavior = ui.text_input()
    local surface = ui.layout.new({
      theme = theme,
      render = function()
        return ui.components.input({
          id = "placeholder",
          behavior = behavior,
          placeholder = "Search scrollback",
          focused = true,
        })
      end,
    })
    local ctx = { width = 800, height = 600, cell_w = 8, cell_h = 19 }
    local function placeholder_nodes(nodes)
      local caret, caret_text, remainder, visible = nil, nil, nil, {}
      for index, node in ipairs(nodes) do
        if node.text then
          visible[#visible + 1] = node.text
        end
        if node.id and node.id:match("placeholder:caret$") then
          caret = node
          caret_text = nodes[index + 1].text
        elseif node.text == "earch scrollback" then
          remainder = node
        end
      end
      return table.concat(visible), caret, caret_text, remainder
    end

    local nodes = surface:snapshot(ctx)
    local visible, caret, caret_text, remainder = placeholder_nodes(nodes)
    assert.equals("Search scrollback", visible)
    assert.is_not_nil(caret)
    assert.equals("S", caret_text)
    assert.equals(theme.cursor_bg, caret.bg)
    assert.is_not_nil(remainder)
    assert.equals("#737373", remainder.fg)
    assert.equals("", behavior.value)

    behavior.set("term")
    surface:invalidate()
    nodes = surface:snapshot(ctx)
    visible = placeholder_nodes(nodes)
    assert.is_falsy(visible:find("Search scrollback", 1, true))
    local value_visible = false
    for _, node in ipairs(nodes) do
      if node.text == "term" then
        value_visible = true
      end
    end
    assert.is_true(value_visible)
  end)

  it("honors explicit metrics when constructing input outside a surface", function()
    local theme = { fg = "#111111", input_bg = "#222222" }
    local behavior = {
      render = function()
        return { { text = "x", style = {} }, { text = " ", style = {} } }
      end,
    }
    local node = ui.components.input({
      behavior = behavior,
      theme = theme,
      ctx = { cell_w = 12, cell_h = 24 },
    })
    assert.equals(6, node.padding.x)
    assert.equals(24, node.children[1].height)
  end)

  it("composes styled inline runs with a horizontal viewport and reveal target", function()
    ui.input.open({ prompt = "Rename", default = "world", width = 50 })
    assert.is_true(ui._overlay_state()[1].clay)
    assert.is_nil(ui._overlay_state()[1].rows)
    local nodes = prepare()
    assert.equals(50, ui._layout_frame.width)
    assert.equals("world ", field_text())
    local viewport, caret
    for _, node in ipairs(nodes) do
      if node.scroll_x then
        viewport = node
      end
      if node.id and node.id:match("input:caret$") then
        caret = node
      end
    end
    assert.equals(caret.id, viewport.reveal)
    assert.equals(19, viewport.height)
    assert.is_not_nil(caret.bg)
    local revision = ui._layout_revision
    assert.equals(nodes, prepare())
    assert.equals(revision, ui._layout_revision)
  end)

  it("retains existing editing and Enter callback behavior", function()
    local value
    ui.input.open({
      prompt = "Rename",
      default = "main",
      on_confirm = function(v)
        value = v
      end,
    })
    prepare()
    local revision = ui._layout_revision
    assert.is_true(ui.dispatch_overlay_key("arrow_left", 0))
    assert.is_true(ui.dispatch_overlay_key("x", 0))
    assert.equals("maixn", field_text())
    assert.is_true(ui._layout_revision > revision)
    assert.is_true(ui.dispatch_overlay_key("backspace", 0))
    assert.equals("main", field_text())
    local surface = stack[1]._layout_surface
    assert.is_true(ui.dispatch_overlay_key("enter", 0))
    assert.equals("main", value)
    assert.equals(0, #stack)
    assert.is_true(surface.destroyed)
    prepare()
    assert.is_nil(ui._layout_tree)
  end)

  it("draws an empty input caret and cancels without submitting", function()
    local submitted, cancelled = false, false
    ui.input.open({
      prompt = "Name",
      on_confirm = function()
        submitted = true
      end,
      on_cancel = function()
        cancelled = true
      end,
    })
    assert.equals(" ", field_text())
    ui.dispatch_overlay_key("escape", 0)
    assert.is_true(cancelled)
    assert.is_false(submitted)
    assert.equals(0, #stack)
  end)

  it("closes before invoking callbacks so the next modal can open", function()
    ui.input.open({
      prompt = "Name",
      default = "tasks",
      on_confirm = function(value)
        ui.confirm.open({ prompt = value, layout = "clay" })
      end,
    })
    local first = stack[1]._layout_surface
    ui.dispatch_overlay_key("enter", 0)
    assert.is_true(first.destroyed)
    assert.equals(1, #stack)
    assert.not_equals(first.namespace, stack[1]._layout_surface.namespace)
    prepare()
    assert.equals(stack[1]._layout_surface.id, ui._layout_surface_id)
  end)

  it("keeps theme-owned backdrop live and respects an explicit opt-out", function()
    ui.input.open({ prompt = "Name" })
    stack[1]._palette.backdrop = { color = "#123456", alpha = 99 }
    assert.same({ color = "#123456", alpha = 99 }, ui._overlay_state()[1].backdrop)
    stack[1]._palette.backdrop = false
    assert.is_nil(ui._overlay_state()[1].backdrop)
    ui.input.close()
    ui.input.open({ prompt = "Name", backdrop = false })
    stack[1]._palette.backdrop = { color = "#ffffff", alpha = 255 }
    assert.is_nil(ui._overlay_state()[1].backdrop)
  end)

  it("cancels only the clicked dialog unless its backdrop opts out", function()
    local cancelled = 0
    local function cancel()
      cancelled = cancelled + 1
    end
    ui.input.open({ prompt = "Name", backdrop = { dismiss_on_click = false }, on_cancel = cancel })
    local first = stack[1]._layout_surface.id
    assert.is_false(ui._overlay_state()[1].backdrop.dismiss_on_click)
    ui._dismiss_overlay_backdrop(first)
    assert.equals(1, #stack)
    assert.equals(0, cancelled)
    ui.input.close()

    ui.input.open({ prompt = "Name", backdrop = true, on_cancel = cancel })
    ui.notify.show("Above the dialog")
    local second = stack[1]._layout_surface.id
    ui._dismiss_overlay_backdrop(first)
    assert.equals(2, #stack)
    ui._dismiss_overlay_backdrop(second)
    assert.equals(1, cancelled)
    assert.equals(1, #stack)
    assert.is_true(stack[1]._notify)
  end)

  it("always uses Clay without serialized overlay rows", function()
    ui.input.open({ prompt = "Name", default = "world" })
    assert.is_true(ui._overlay_state()[1].clay)
    assert.is_nil(ui._overlay_state()[1].rows)
    assert.is_not_nil(stack[1]._layout_surface)
  end)
end)
