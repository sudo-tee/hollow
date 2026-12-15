local harness = require("tests.harness")

describe("keymap test suite", function()
  local env
  local hollow
  local recorded
  local state
  local on_key
  local mode_hits = {}

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
    state = env.state
    on_key = env.get_key_handler()
    mode_hits = {}
  end)

  local function bind_modes()
    hollow.keymap.set("x", function()
      mode_hits[#mode_hits + 1] = "normal"
    end)
    hollow.keymap.set("x", function()
      mode_hits[#mode_hits + 1] = "copy_mode"
    end, { mode = "copy_mode" })
  end

  describe("key bindings", function()
    it("leaves keyless text (compose tools) to the focused terminal", function()
      assert.is_true(not on_key("unidentified", 0, "é"), "terminals should receive injected text")
    end)

    it("consumes mapped keys and invokes their host actions", function()
      hollow.keymap.set("<C-S-t>", "new_tab")
      local key, mods = hollow.keymap.parse_chord("<C-S-t>")
      assert.is_true(on_key(key, mods), "registered key bindings should consume mapped keys")
      assert.equals(
        1,
        recorded.new_tab_calls,
        "registered action bindings should invoke host actions"
      )
    end)

    it("does not overwrite explicit bindings with defaults", function()
      local hits = 0
      hollow.keymap.default("<C-A-Up>", "resize_pane_up")
      hollow.keymap.set("<C-A-Up>", function()
        hits = hits + 1
      end)
      hollow.keymap.apply_defaults()

      local key, mods = hollow.keymap.parse_chord("<C-A-Up>")
      assert.is_true(on_key(key, mods), "explicit binding should consume the key")
      assert.equals(1, hits, "defaults should not replace explicit bindings")
    end)
  end)

  describe("mode-aware bindings", function()
    before_each(bind_modes)

    it("dispatches normal bindings through the shared keymap", function()
      assert.is_true(
        on_key("x", 0),
        "normal mode bindings should dispatch through the shared keymap"
      )
      assert.equals(
        "normal",
        mode_hits[#mode_hits],
        "normal mode should prefer the normal binding bucket"
      )
    end)

    it("reads bindings by default mode", function()
      assert.is_true(
        hollow.keymap.get("x") ~= nil,
        "keymap.get should read normal bindings by default"
      )
    end)

    it("reads mode-specific bindings", function()
      assert.is_true(
        hollow.keymap.get("x", { mode = "copy_mode" }) ~= nil,
        "keymap.get should read mode-specific bindings"
      )
    end)
  end)

  describe("copy mode", function()
    it("enters copy mode via the copy_mode action", function()
      hollow.action.copy_mode()
      assert.equals("enter", recorded.copy_mode.kind, "copy_mode action should enter copy mode")
    end)

    it("becomes active after enter", function()
      hollow.action.copy_mode()
      assert.is_true(state.get().copy_mode.active, "copy_mode should become active after enter")
      assert.equals(0, state.get().copy_mode.match_count, "copy mode should initialize match count")
    end)

    it("dispatches mode-specific bindings in copy mode", function()
      bind_modes()
      hollow.action.copy_mode()
      assert.is_true(
        on_key("x", 0),
        "copy mode should dispatch mode-specific bindings through the shared keymap"
      )
      assert.equals(
        "copy_mode",
        mode_hits[#mode_hits],
        "copy mode should prefer the copy_mode binding bucket"
      )
    end)

    it("deletes mode-specific bindings", function()
      bind_modes()
      assert.is_true(
        hollow.keymap.del("x", { mode = "copy_mode" }),
        "keymap.del should remove mode-specific bindings"
      )
      assert.is_true(
        hollow.keymap.get("x", { mode = "copy_mode" }) == nil,
        "deleted mode-specific bindings should not resolve"
      )
    end)
  end)
end)
