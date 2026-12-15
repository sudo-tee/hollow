local harness = require("tests.harness")

describe("UI composition test suite", function()
  local env
  local hollow

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
  end)

  describe("unified composition API", function()
    it("creates explicit row and column nodes", function()
      local sample_row = hollow.ui.row({ "hello", hollow.ui.text(" world", { bold = true }) }, {
        id = "sample-row",
      })
      local sample_column = hollow.ui.column({ sample_row, hollow.ui.divider("#112233") })
      assert.equals("row", sample_row._type, "ui.row should create an explicit row node")
      assert.equals("hello", sample_row.children[1].text, "ui.row should normalize inline strings")
      assert.equals(true, sample_row.hoverable, "rows with ids should be hoverable by default")
      assert.equals(
        "column",
        sample_column._type,
        "ui.column should create an explicit column node"
      )
      assert.equals(2, #sample_column.children, "ui.column should retain its rows")
    end)

    it("does not expose ambiguous tag and rows facades", function()
      assert.is_true(hollow.ui.tags == nil, "the ambiguous tag facade should not be exposed")
      assert.is_true(hollow.ui.rows == nil, "anonymous row-list inference should not be exposed")
    end)
  end)

  describe("exclusive modals", function()
    before_each(function()
      hollow.ui.overlay.clear()
    end)

    after_each(function()
      hollow.ui.overlay.clear()
    end)

    it("ignores new modals until the active modal closes", function()
      local old_key_calls = 0
      local unmounts = 0
      local first = hollow.ui.modal({
        render = function()
          return hollow.ui.row({ "first" })
        end,
        keys = function()
          old_key_calls = old_key_calls + 1
          return true
        end,
      })
      first.widget.on_unmount = function()
        unmounts = unmounts + 1
      end
      local second = hollow.ui.modal({
        render = function()
          return hollow.ui.row({ "second" })
        end,
      })
      assert.equals(nil, second, "blocked modal should return nil")
      assert.equals(1, hollow.ui.overlay.depth(), "only one modal should remain")
      assert.equals(0, unmounts, "active modal should not unmount")
      hollow.ui.dispatch_overlay_key("x", 0)
      assert.equals(1, old_key_calls, "active modal should still receive keys")
      first.close()
      assert.equals(1, unmounts, "active modal should unmount once when closed")
      local next_modal = hollow.ui.modal({
        render = function()
          return hollow.ui.row({ "next" })
        end,
      })
      assert.is_true(next_modal ~= nil, "new modal should open after previous closes")
      first.close()
      assert.equals(1, hollow.ui.overlay.depth(), "stale close must not close new modal")
      next_modal.close()
      assert.equals(0, hollow.ui.overlay.depth(), "new modal should close normally")
    end)

    it("preserves unfinished input when another picker is requested", function()
      local value
      hollow.ui.input.open({
        prompt = "Rename",
        default = "draft",
        on_confirm = function(result)
          value = result
        end,
      })
      hollow.ui.dispatch_overlay_key("x", 0)
      hollow.ui.workspace.open_switcher()
      assert.equals(1, hollow.ui.overlay.depth(), "switcher must not replace input")
      hollow.ui.dispatch_overlay_key("enter", 0)
      assert.equals("draftx", value, "original input and callback must survive")
      assert.equals(0, hollow.ui.overlay.depth(), "ignored switcher must not open later")
    end)

    it("preserves questions without firing callbacks for ignored dialogs", function()
      local answer
      local ignored_callbacks = 0
      hollow.ui.confirm.open({
        prompt = "Continue?",
        on_confirm = function(result)
          answer = result
        end,
      })
      hollow.ui.input.open({
        prompt = "Ignored",
        on_confirm = function()
          ignored_callbacks = ignored_callbacks + 1
        end,
        on_cancel = function()
          ignored_callbacks = ignored_callbacks + 1
        end,
      })
      hollow.ui.workspace.open_switcher()
      hollow.ui.dispatch_overlay_key("enter", 0)
      assert.equals(true, answer, "original question should receive the answer")
      assert.equals(0, ignored_callbacks, "ignored dialogs should not fire callbacks")
      assert.equals(0, hollow.ui.overlay.depth(), "no ignored dialogs should remain")
    end)

    it("preserves notifications and direct overlays with separate layout contexts", function()
      local direct = hollow.ui.overlay.new({
        render = function()
          return hollow.ui.row({ "direct" })
        end,
      })
      hollow.ui.overlay.push(direct)
      hollow.ui.notify.info("notification", { ttl = 0 })
      local active = hollow.ui.modal({
        render = function()
          return hollow.ui.row({ "old" })
        end,
      })
      hollow.ui.modal({
        render = function()
          return hollow.ui.row({ "new" })
        end,
      })
      local overlays = hollow.ui._overlay_state()
      assert.equals(3, #overlays, "blocked modal should preserve other overlay kinds")
      assert.equals("overlay", overlays[1].stack_context, "direct overlay context")
      assert.equals("notification", overlays[2].stack_context, "notification context")
      assert.equals("modal", overlays[3].stack_context, "modal context")
      hollow.ui.notify.clear()
      assert.equals(2, hollow.ui.overlay.depth(), "clearing notifications must keep modal")
      active.close()
      assert.equals(1, hollow.ui.overlay.depth(), "closing modal must keep direct overlay")
    end)
  end)

  describe("ui.keys dispatch", function()
    it("dispatches explicit key handlers", function()
      local enter_called = false
      local escape_called = false
      local k = hollow.ui.keys({
        enter = function()
          enter_called = true
        end,
        escape = function()
          escape_called = true
        end,
      })
      assert.is_true(k("enter", "") == true, "ui.keys should dispatch enter")
      assert.is_true(enter_called, "enter handler should fire")
      assert.is_true(k("escape", "") == true, "ui.keys should dispatch escape")
      assert.is_true(escape_called, "escape handler should fire")
      assert.is_true(k("unknown", "") == false, "ui.keys should not dispatch unknown keys")
    end)

    it("dispatches nav keys from list_nav", function()
      local enter_called = false
      local nav = hollow.ui.list_nav(5)
      local k2 = hollow.ui.keys(nav, {
        enter = function()
          enter_called = true
        end,
      })
      assert.is_true(k2("tab", "") == true, "ui.keys should dispatch tab from nav")
      assert.is_true(k2("arrow_right", "") == true, "ui.keys should dispatch arrow_right from nav")
      assert.is_true(k2("arrow_left", "") == true, "ui.keys should dispatch arrow_left from nav")
      assert.is_true(k2("shift_tab", "") == true, "ui.keys should dispatch shift_tab from nav")
      assert.is_true(k2("enter", "") == true, "ui.keys should dispatch enter from second arg")
      assert.is_true(k2("unknown", "") == false, "ui.keys should not dispatch unknown")
    end)

    it("dispatches text_input keys and printable input", function()
      local ti_enter = false
      local ti_escape = false
      local ti = hollow.ui.text_input({ initial = "test" })
      local k3 = hollow.ui.keys(ti, {
        enter = function()
          ti_enter = true
        end,
        escape = function()
          ti_escape = true
        end,
      })
      assert.is_true(
        k3("arrow_left", "") == true,
        "ui.keys should dispatch arrow_left from text_input"
      )
      assert.is_true(
        k3("arrow_right", "") == true,
        "ui.keys should dispatch arrow_right from text_input"
      )
      assert.is_true(
        k3("backspace", "") == true,
        "ui.keys should dispatch backspace from text_input"
      )
      assert.is_true(
        k3("enter", "") == true,
        "ui.keys should dispatch enter from second arg (with text_input)"
      )
      assert.is_true(ti_enter, "enter handler should fire with text_input")
      assert.is_true(
        k3("escape", "") == true,
        "ui.keys should dispatch escape from second arg (with text_input)"
      )
      assert.is_true(ti_escape, "escape handler should fire with text_input")
      assert.is_true(k3("x", "") == true, "ui.keys should dispatch printable via _else")
    end)
  end)
end)
