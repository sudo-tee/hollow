local copy_mode = require("hollow.copy_mode")

local M = {}

local function copy_mode_state()
  local state = require("hollow.state").get()
  state.copy_mode = state.copy_mode
    or {
      active = false,
      query = "",
      hud = nil,
      selecting = false,
      pending_g = false,
      match_count = 0,
      match_index = nil,
      block = false,
    }
  return state.copy_mode
end

local function copy_mode_move(direction)
  return function()
    local cs = copy_mode_state()
    _G.host_api.copy_mode_move(direction, cs.selecting == true)
  end
end

local function action_tab(hollow, opts)
  if type(opts) == "table" and opts.tab_id ~= nil then
    return hollow.term.tab_by_id(opts.tab_id), true
  end
  return hollow.term.current_tab()
end

local function register_pane_actions(hollow, host_api, register)
  register("split_vertical", {
    run = function()
      host_api.split_pane({ direction = "vertical" })
    end,
    desc = "Split pane vertically",
    category = "pane",
    workspace_targetable = true,
  })

  register("split_horizontal", {
    run = function()
      host_api.split_pane({ direction = "horizontal" })
    end,
    desc = "Split pane horizontally",
    category = "pane",
    workspace_targetable = true,
  })

  register("create_floating_pane", {
    run = function()
      host_api.split_pane({ floating = true })
    end,
    desc = "Create floating pane",
    category = "pane",
    workspace_targetable = true,
  })

  register("maximize_pane", {
    run = function()
      host_api.toggle_pane_maximized(nil, false)
    end,
    desc = "Toggle pane maximize",
    category = "pane",
  })

  register("toggle_pane_minimized", {
    run = function()
      host_api.toggle_pane_minimized()
    end,
    desc = "Minimize or restore floating pane",
    category = "pane",
  })

  register("toggle_pane_floating", {
    run = function()
      host_api.toggle_pane_floating()
    end,
    desc = "Toggle pane floating",
    category = "pane",
  })

  register("float_pane", {
    run = function()
      host_api.set_pane_floating(nil, true)
    end,
    desc = "Float pane",
    category = "pane",
  })

  register("tile_pane", {
    run = function()
      host_api.set_pane_floating(nil, false)
    end,
    desc = "Tile pane (unfloat)",
    category = "pane",
  })

  register("close_pane", {
    run = function()
      host_api.close_pane()
    end,
    desc = "Close current pane",
    category = "pane",
  })

  register("respawn_pane", {
    run = function()
      local ok, reason = hollow.term.respawn_pane()
      if not ok then
        hollow.log("respawn_pane: " .. tostring(reason))
      end
    end,
    desc = "Restart the exited process of a persistent pane",
    category = "pane",
  })

  register("focus_pane_left", {
    run = function()
      host_api.focus_pane("left")
    end,
    desc = "Focus pane to the left",
    category = "pane",
  })

  register("focus_pane_right", {
    run = function()
      host_api.focus_pane("right")
    end,
    desc = "Focus pane to the right",
    category = "pane",
  })

  register("focus_pane_up", {
    run = function()
      host_api.focus_pane("up")
    end,
    desc = "Focus pane above",
    category = "pane",
  })

  register("focus_pane_down", {
    run = function()
      host_api.focus_pane("down")
    end,
    desc = "Focus pane below",
    category = "pane",
  })

  register("move_pane_left", {
    run = function()
      host_api.move_pane(nil, "left", 0.08)
    end,
    desc = "Move pane left",
    category = "pane",
  })

  register("move_pane_right", {
    run = function()
      host_api.move_pane(nil, "right", 0.08)
    end,
    desc = "Move pane right",
    category = "pane",
  })

  register("move_pane_up", {
    run = function()
      host_api.move_pane(nil, "up", 0.08)
    end,
    desc = "Move pane up",
    category = "pane",
  })

  register("move_pane_down", {
    run = function()
      host_api.move_pane(nil, "down", 0.08)
    end,
    desc = "Move pane down",
    category = "pane",
  })

  register("resize_pane_left", {
    run = function()
      host_api.resize_pane("vertical", -0.05)
    end,
    desc = "Resize pane left",
    category = "pane",
  })

  register("resize_pane_right", {
    run = function()
      host_api.resize_pane("vertical", 0.05)
    end,
    desc = "Resize pane right",
    category = "pane",
  })

  register("resize_pane_up", {
    run = function()
      host_api.resize_pane("horizontal", -0.05)
    end,
    desc = "Resize pane up",
    category = "pane",
  })

  register("resize_pane_down", {
    run = function()
      host_api.resize_pane("horizontal", 0.05)
    end,
    desc = "Resize pane down",
    category = "pane",
  })

  register("select_minimized_pane", {
    run = function()
      host_api.select_minimized_pane()
    end,
    desc = "Select Minimized Pane",
    category = "pane",
  })

  register("mux_navigator", {
    run = function()
      hollow.ui.mux_navigator.open()
    end,
    desc = "Navigate workspaces, tabs, and panes",
    category = "pane",
  })

  register("attention_navigator", {
    run = function()
      hollow.ui.mux_navigator.open({
        filter = "pane_bell",
        title = "Attention",
      })
    end,
    desc = "Jump to panes with pending attention (bells or status)",
    category = "pane",
  })

  register("allow_clipboard_read", {
    run = function()
      local pane = hollow.term.current_pane()
      if not pane or pane.kind == "lua" then
        return
      end
      return require("hollow.ui.widgets.clipboard").open(pane.id)
    end,
    desc = "Allow next clipboard read (one-shot, this pane)",
    category = "pane",
  })

  register("revoke_clipboard_read", {
    run = function()
      local pane = hollow.term.current_pane()
      if pane then
        host_api.clipboard_read_authorize(pane.id, false)
      end
    end,
    desc = "Revoke clipboard read approval for this pane",
    category = "pane",
  })
end

local function register_tab_and_workspace_actions(hollow, host_api, register)
  register("new_tab", {
    run = function(opts)
      host_api.new_tab(opts or {})
    end,
    desc = "Create new tab",
    category = "tab",
    workspace_targetable = true,
  })

  register("close_tab", {
    run = function(opts)
      if opts and opts.tab_id then
        hollow.term.close_tab(opts.tab_id)
      else
        host_api.close_tab()
      end
    end,
    desc = "Close current tab",
    category = "tab",
  })

  register("next_tab", {
    run = function()
      host_api.next_tab()
    end,
    desc = "Switch to next tab",
    category = "tab",
  })

  register("prev_tab", {
    run = function()
      host_api.prev_tab()
    end,
    desc = "Switch to previous tab",
    category = "tab",
  })

  register("rename_tab", {
    run = function(opts)
      local tab, targeted = action_tab(hollow, opts)
      if not tab then
        return
      end
      hollow.ui.input.open({
        prompt = "Rename tab",
        placeholder = "Tab name",
        confirm_label = "Rename",
        default = tab.title,
        on_confirm = function(new_title)
          if not targeted or host_api.get_tab_index_by_id(tab.id) ~= nil then
            hollow.term.set_title(new_title, tab.id)
          end
        end,
      })
    end,
    desc = "Rename current tab",
    category = "tab",
  })

  register("new_workspace", {
    run = function()
      host_api.new_workspace()
    end,
    desc = "Create new workspace",
    category = "workspace",
  })

  register("restore_sessions", {
    run = function()
      if hollow.term.restore_sessions() == 0 then
        hollow.ui.notify.show("No remembered sessions to restore.", { title = "Session restore" })
      end
    end,
    desc = "Reattach remembered persistent sessions",
    category = "workspace",
  })

  register("save_workspace", {
    run = function()
      local path = hollow.workspace.project_local_path()
      if path == nil then
        hollow.ui.notify.warn("Could not resolve project directory", { ttl = 1800 })
        return
      end
      hollow.workspace.export_to(path)
      hollow.ui.notify.info("Saved workspace layout to " .. path, { ttl = 1800 })
    end,
    desc = "Save current workspace layout to project directory",
    category = "workspace",
  })

  register("workspace_switcher", {
    run = function()
      return require("hollow.ui.workspace.api").open_fallback()
    end,
    desc = "Open workspace switcher",
    category = "workspace",
  })

  register("create_workspace", {
    run = function()
      return hollow.workspace.prompts.open_create_input()
    end,
    desc = "Create workspace from prompt",
    category = "workspace",
  })

  register("rename_workspace", {
    run = function(workspace)
      return hollow.workspace.prompts.open_rename_input(workspace)
    end,
    desc = "Rename current workspace",
    category = "workspace",
  })

  register("close_workspace", {
    run = function(workspace)
      return hollow.workspace.prompts.close_workspace(workspace)
    end,
    desc = "Close current workspace",
    category = "workspace",
  })

  register("next_workspace", {
    run = function()
      host_api.next_workspace()
    end,
    desc = "Switch to next workspace",
    category = "workspace",
  })

  register("prev_workspace", {
    run = function()
      host_api.prev_workspace()
    end,
    desc = "Switch to previous workspace",
    category = "workspace",
  })
end

local function register_scroll_and_copy_mode_actions(hollow, host_api, register)
  register("scrollback_line_up", {
    run = function()
      host_api.scroll_active(-1)
    end,
    desc = "Scroll up one line",
    category = "scroll",
  })

  register("scrollback_line_down", {
    run = function()
      host_api.scroll_active(1)
    end,
    desc = "Scroll down one line",
    category = "scroll",
  })

  register("scrollback_page_up", {
    run = function()
      host_api.scroll_active_page(-1)
    end,
    desc = "Scroll up one page",
    category = "scroll",
  })

  register("scrollback_page_down", {
    run = function()
      host_api.scroll_active_page(1)
    end,
    desc = "Scroll down one page",
    category = "scroll",
  })

  register("scrollback_top", {
    run = function()
      host_api.scroll_active_top()
    end,
    desc = "Scroll to top",
    category = "scroll",
  })

  register("scrollback_bottom", {
    run = function()
      host_api.scroll_active_bottom()
    end,
    desc = "Scroll to bottom",
    category = "scroll",
  })

  register("prompt_jump_prev", {
    run = function()
      host_api.prompt_jump("prev")
    end,
    desc = "Jump to previous prompt",
    category = "scroll",
  })

  register("prompt_jump_next", {
    run = function()
      host_api.prompt_jump("next")
    end,
    desc = "Jump to next prompt",
    category = "scroll",
  })

  register("find", {
    run = function()
      return hollow.ui.find.open()
    end,
    desc = "Find text in terminal scrollback",
    category = "scroll",
  })

  register("find_panes", {
    run = function()
      require("hollow.ui.widgets.find_panes").open(hollow)
    end,
    desc = "Search pane screens across workspaces",
    category = "scroll",
  })

  register("copy_mode", {
    run = function()
      copy_mode.enter()
    end,
    desc = "Enter copy mode",
    category = "copy_mode",
  })

  register("copy_mode_search", {
    run = function()
      if copy_mode.is_active() then
        host_api.copy_mode_open_search()
      else
        copy_mode.enter()
        host_api.copy_mode_open_search()
      end
    end,
    desc = "Search in copy mode",
    category = "copy_mode",
  })

  register("copy_mode_exit", {
    run = function()
      host_api.copy_mode_exit()
    end,
    desc = "Exit copy mode",
    category = "copy_mode",
  })

  register("copy_mode_move_left", {
    run = copy_mode_move("left"),
    desc = "Move cursor left",
    category = "copy_mode",
  })

  register("copy_mode_move_down", {
    run = copy_mode_move("down"),
    desc = "Move cursor down",
    category = "copy_mode",
  })

  register("copy_mode_move_up", {
    run = copy_mode_move("up"),
    desc = "Move cursor up",
    category = "copy_mode",
  })

  register("copy_mode_move_right", {
    run = copy_mode_move("right"),
    desc = "Move cursor right",
    category = "copy_mode",
  })

  register("copy_mode_page_up", {
    run = copy_mode_move("page_up"),
    desc = "Page up in copy mode",
    category = "copy_mode",
  })

  register("copy_mode_page_down", {
    run = copy_mode_move("page_down"),
    desc = "Page down in copy mode",
    category = "copy_mode",
  })

  register("copy_mode_line_start", {
    run = copy_mode_move("line_start"),
    desc = "Go to line start",
    category = "copy_mode",
  })

  register("copy_mode_line_end", {
    run = copy_mode_move("line_end"),
    desc = "Go to line end",
    category = "copy_mode",
  })

  register("copy_mode_top", {
    run = copy_mode_move("top"),
    desc = "Go to top of buffer",
    category = "copy_mode",
  })

  register("copy_mode_bottom", {
    run = copy_mode_move("bottom"),
    desc = "Go to bottom of buffer",
    category = "copy_mode",
  })

  register("copy_mode_begin_selection", {
    run = function()
      host_api.copy_mode_begin_selection(false)
    end,
    desc = "Begin selection",
    category = "copy_mode",
  })

  register("copy_mode_begin_block_selection", {
    run = function()
      host_api.copy_mode_begin_selection(true)
    end,
    desc = "Begin block selection",
    category = "copy_mode",
  })

  register("copy_mode_clear_selection", {
    run = function()
      host_api.copy_mode_clear_selection()
    end,
    desc = "Clear selection",
    category = "copy_mode",
  })

  register("copy_mode_copy_selection", {
    run = function()
      host_api.copy_mode_copy()
      host_api.copy_mode_exit()
    end,
    desc = "Copy selection and exit copy mode",
    category = "copy_mode",
  })

  register("copy_mode_search_next", {
    run = function()
      host_api.copy_mode_search_next()
    end,
    desc = "Search next match",
    category = "copy_mode",
  })

  register("copy_mode_search_prev", {
    run = function()
      host_api.copy_mode_search_prev()
    end,
    desc = "Search previous match",
    category = "copy_mode",
  })
end

local function register_general_and_debug_actions(hollow, host_api, register)
  register("copy_selection", {
    run = function()
      host_api.copy_selection()
    end,
    desc = "Copy selection to clipboard",
    category = "general",
  })

  register("paste_clipboard", {
    run = function()
      host_api.paste_clipboard()
    end,
    desc = "Paste from clipboard",
    category = "general",
  })

  register("quick_select", {
    run = function()
      host_api.quick_select_start("open")
    end,
    desc = "Open links or copy visible text by hint",
    category = "general",
  })

  register("quick_select_copy", {
    run = function()
      host_api.quick_select_start("copy")
    end,
    desc = "Copy a visible quick-select match by hint",
    category = "general",
  })

  register("reload_config", {
    run = function()
      hollow.config.reload()
      hollow.ui.notify.info("Config reload requested", { ttl = 1200 })
    end,
    desc = "Reload configuration",
    category = "general",
  })

  local initial_font_size = (hollow.config.get("fonts") or {}).size or 14

  local function set_font_size(size)
    hollow.config.set({
      fonts = {
        size = size,
      },
    })
    hollow.ui.notify.info("Font size: " .. tostring(size), { ttl = 1200 })
  end

  local function adjust_font_size(delta)
    local fonts = hollow.config.get("fonts") or {}
    local size = tonumber(fonts.size) or initial_font_size
    set_font_size(math.max(6, size + delta))
  end

  register("font_size_increase", {
    run = function()
      adjust_font_size(0.5)
    end,
    desc = "Increase font size",
    category = "general",
  })

  register("font_size_decrease", {
    run = function()
      adjust_font_size(-0.5)
    end,
    desc = "Decrease font size",
    category = "general",
  })

  register("font_size_reset", {
    run = function()
      set_font_size(initial_font_size)
    end,
    desc = "Reset font size to default",
    category = "general",
  })

  register("command_palette", {
    run = function()
      hollow.ui.command_palette.open()
    end,
    desc = "Open command palette",
    category = "general",
  })

  register("command_line", {
    run = function()
      return hollow.ui.command_line.open()
    end,
    desc = "Run a Hollow action or =Lua expression",
    category = "general",
  })

  register("lua_repl", {
    run = function()
      return hollow.ui.lua_repl.open()
    end,
    desc = "Open Lua REPL (live runtime)",
    category = "debug",
  })

  register("lua_repl_dock", {
    run = function()
      hollow.ui.lua_repl.dock()
      return true
    end,
    desc = "Toggle the Lua REPL docked in a split pane",
    category = "debug",
  })

  register("toggle_layout_inspector", {
    run = function()
      hollow.ui.layout.debug(not hollow.ui._layout_debug)
    end,
    desc = "Toggle Clay inspector for the active layout surface",
    category = "debug",
  })

  register("toggle_grid_inspector", {
    run = function()
      hollow.ui.layout.debug_grid(not hollow.ui._layout_debug_grid)
    end,
    desc = "Toggle Clay inspector for bars, sidebar and panes",
    category = "debug",
  })

  register("inspector_wider", {
    run = function()
      hollow.ui.layout.debug_width(hollow.ui.layout.debug_width() + 100)
    end,
    desc = "Widen the Clay inspector panel by 100 px",
    category = "debug",
  })

  register("inspector_narrower", {
    run = function()
      hollow.ui.layout.debug_width(hollow.ui.layout.debug_width() - 100)
    end,
    desc = "Narrow the Clay inspector panel by 100 px",
    category = "debug",
  })
end

function M.setup(hollow, host_api, register)
  register_pane_actions(hollow, host_api, register)
  register_tab_and_workspace_actions(hollow, host_api, register)
  register_scroll_and_copy_mode_actions(hollow, host_api, register)
  register_general_and_debug_actions(hollow, host_api, register)
end

return M
