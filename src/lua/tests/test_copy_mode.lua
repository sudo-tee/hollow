local harness = require("tests.harness")

describe("copy mode test suite", function()
  local env
  local hollow
  local recorded
  local state
  local on_key

  before_each(function()
    env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
    state = env.state
    on_key = env.get_key_handler()
    hollow.keymap.set("j", "copy_mode_move_down", { mode = "copy_mode" })
    hollow.keymap.set("gg", "copy_mode_top", { mode = "copy_mode" })
    hollow.keymap.set("G", "copy_mode_bottom", { mode = "copy_mode" })
    hollow.keymap.set("v", "copy_mode_begin_selection", { mode = "copy_mode" })
    hollow.keymap.set("<C-v>", "copy_mode_begin_block_selection", { mode = "copy_mode" })
    hollow.keymap.set("<Space>", "copy_mode_clear_selection", { mode = "copy_mode" })
    hollow.keymap.set("/", "copy_mode_search", { mode = "copy_mode" })
    hollow.keymap.set("n", "copy_mode_search_next", { mode = "copy_mode" })
    hollow.keymap.set("N", "copy_mode_search_prev", { mode = "copy_mode" })
    hollow.keymap.set("y", "copy_mode_copy_selection", { mode = "copy_mode" })
    hollow.action.copy_mode()
  end)

  describe("modal movement", function()
    it("moves down on j", function()
      assert.is_true(on_key("j", 0), "copy mode should consume modal movement")
      assert.equals("move", recorded.copy_mode.kind, "copy mode movement should dispatch host move")
      assert.equals("down", recorded.copy_mode.direction, "copy mode j should move down")
      assert.equals(
        false,
        recorded.copy_mode.extend,
        "copy mode movement should not extend before selection"
      )
    end)
  end)

  describe("gg sequence", function()
    it("waits for a second g before moving", function()
      recorded.copy_mode = nil
      assert.is_true(on_key("g", 0), "copy mode should consume the first g in gg")
      assert.equals(nil, recorded.copy_mode, "the first g should wait for a second g before moving")
    end)

    it("jumps to the top on gg", function()
      assert.is_true(on_key("g", 0))
      assert.is_true(on_key("g", 0), "copy mode should jump to the top on gg")
      assert.equals("move", recorded.copy_mode.kind, "gg should dispatch a host move")
      assert.equals("top", recorded.copy_mode.direction, "gg should move to the top")
      assert.equals(false, recorded.copy_mode.extend, "gg should not extend before selection")
    end)

    it("jumps to the bottom on G", function()
      assert.is_true(on_key("g", 1), "copy mode should jump to the bottom on G")
      assert.equals("move", recorded.copy_mode.kind, "G should dispatch a host move")
      assert.equals("bottom", recorded.copy_mode.direction, "G should move to the bottom")
      assert.equals(false, recorded.copy_mode.extend, "G should not extend before selection")
    end)
  end)

  describe("selection", function()
    it("begins selection on v", function()
      assert.is_true(on_key("v", 0), "copy mode should begin selection")
      assert.equals(
        "begin_selection",
        recorded.copy_mode.kind,
        "copy mode v should begin selection"
      )
      assert.is_true(state.get().copy_mode.selecting, "copy mode should track selection state")
      assert.is_true(not state.get().copy_mode.block, "copy mode v should use line selection mode")
    end)

    it("begins block selection on ctrl-v", function()
      assert.is_true(on_key("v", 2), "copy mode should begin block selection on ctrl-v")
      assert.equals(
        "begin_selection",
        recorded.copy_mode.kind,
        "copy mode ctrl-v should begin selection"
      )
      assert.is_true(recorded.copy_mode.block, "copy mode ctrl-v should request block selection")
      assert.is_true(state.get().copy_mode.block, "copy mode should track block selection state")
    end)

    it("extends movement while selecting", function()
      assert.is_true(on_key("v", 2))
      assert.is_true(on_key("j", 0), "copy mode should extend movement while selecting")
      assert.equals(
        true,
        recorded.copy_mode.extend,
        "copy mode movement should extend after selection begins"
      )
    end)

    it("clears selection on space", function()
      assert.is_true(on_key("v", 2))
      assert.is_true(on_key("space", 0), "copy mode should clear selection")
      assert.equals(
        "clear_selection",
        recorded.copy_mode.kind,
        "copy mode space should clear selection"
      )
      assert.is_true(
        not state.get().copy_mode.selecting,
        "copy mode clear should clear selection state"
      )
      assert.is_true(
        not state.get().copy_mode.block,
        "copy mode clear should clear block selection state"
      )
    end)
  end)

  describe("search", function()
    it("opens search on slash", function()
      assert.is_true(on_key("slash", 0), "copy mode should open search")
      assert.equals("open_search", recorded.copy_mode.kind, "copy mode slash should request search")
      assert.is_true(hollow.ui.overlay.depth() > 0, "copy mode search should open an input overlay")
    end)

    it("confirms search and closes the input overlay", function()
      assert.is_true(on_key("slash", 0))
      local overlay_before_confirm = hollow.ui.overlay.depth()
      assert.is_true(on_key("enter", 0), "search overlay should consume confirm")
      assert.is_true(
        hollow.ui.overlay.depth() < overlay_before_confirm,
        "confirming search should close the input overlay"
      )
      assert.equals(
        "search_set_query",
        recorded.copy_mode.kind,
        "search confirm should set the host query"
      )
      assert.equals("", recorded.copy_mode.query, "search confirm should forward the current query")
    end)

    it("preserves the literal prefix through the existing search prompt", function()
      hollow._emit_builtin_event("copy_mode:changed", {
        active = true,
        query = "\\Verror.log",
        match_count = 0,
      })
      assert.is_true(on_key("slash", 0), "copy mode should reopen search")
      assert.is_true(on_key("enter", 0), "literal search should confirm")
      assert.equals("\\Verror.log", recorded.copy_mode.query, "prompt must preserve literal syntax")
    end)

    it("jumps to the next match on n", function()
      assert.is_true(on_key("n", 0), "copy mode should jump to next match")
      assert.equals("search_next", recorded.copy_mode.kind, "copy mode n should jump to next match")
      assert.equals(
        3,
        state.get().copy_mode.match_count,
        "copy mode should track match counts from host state"
      )
      assert.equals(
        1,
        state.get().copy_mode.match_index,
        "copy mode should track active match index from host state"
      )
    end)

    it("jumps to the previous match on shifted n", function()
      assert.is_true(on_key("n", 1), "copy mode should jump to previous match on shifted n")
      assert.equals(
        "search_prev",
        recorded.copy_mode.kind,
        "copy mode N should jump to previous match"
      )
      assert.equals(
        3,
        state.get().copy_mode.match_index,
        "copy mode should update active match index on previous search"
      )
    end)
  end)

  describe("copy and exit", function()
    it("copies and exits on y", function()
      assert.is_true(on_key("v", 0))
      assert.is_true(on_key("y", 0), "copy mode should copy and exit")
      assert.equals("exit", recorded.copy_mode.kind, "copy mode copy should exit after copying")
      assert.is_true(
        not state.get().copy_mode.active,
        "copy mode should be inactive after copy+exit"
      )
    end)
  end)
end)
