local clay = require("tests.clay_helpers")
local harness = require("tests.harness")

describe("UI input test suite", function()
  local env
  local hollow
  local on_key

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    on_key = env.get_key_handler()
  end)

  describe("input overlay editing", function()
    it("inserts text at the caret after moving left", function()
      hollow.ui.input.open({
        prompt = "Rename workspace",
        default = "main",
        backdrop = true,
      })
      assert.is_true(
        on_key("arrow_left", 0),
        "input overlay with backdrop should consume arrow keys"
      )
      assert.is_true(on_key("x", 0), "input overlay should insert text at the moved cursor")
      local input_overlay = hollow.ui._overlay_state()
      assert.is_true(input_overlay ~= nil, "input overlay should stay open while editing")
      local input_overlay_text = clay.text(hollow.ui)
      assert.is_true(
        input_overlay_text:find("maixn", 1, true) ~= nil,
        "input overlay should insert at the caret after moving left"
      )
      assert.is_true(on_key("f1", 0), "input overlay with backdrop should consume unmatched keys")
      hollow.ui.overlay.clear()
    end)
  end)

  describe("input overlay confirm", function()
    it("confirms and closes the overlay", function()
      local confirm_value = nil
      hollow.ui.input.open({
        prompt = "Enter test",
        default = "world",
        backdrop = true,
        on_confirm = function(value)
          confirm_value = value
        end,
      })
      assert.is_true(on_key("enter", 0), "input overlay should consume enter")
      assert.equals("world", confirm_value, "on_confirm should receive the input value")
      assert.equals(0, hollow.ui.overlay.depth(), "overlay should close after enter")
      hollow.ui.overlay.clear()
    end)
  end)

  describe("input overlay paste", function()
    it("pastes clipboard text at the caret as a single line", function()
      local host = require("hollow.state").get().host_api
      local original = host.clipboard_read
      host.clipboard_read = function()
        return "one\r\ntwo\tthree\27\n"
      end
      local confirm_value = nil
      hollow.ui.input.open({
        prompt = "Paste test",
        default = "[]",
        on_confirm = function(value)
          confirm_value = value
        end,
      })
      assert.is_true(on_key("arrow_left", 0), "input overlay should consume arrow keys")
      assert.is_true(on_key("v", 2), "input overlay should consume ctrl+v")
      assert.is_true(on_key("v", 3), "input overlay should consume ctrl+shift+v")
      assert.is_true(on_key("enter", 0), "input overlay should consume enter")
      host.clipboard_read = original
      assert.equals(
        "[one two threeone two three]",
        confirm_value,
        "paste should insert sanitized clipboard text at the caret"
      )
      hollow.ui.overlay.clear()
    end)
  end)
end)
