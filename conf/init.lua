local hollow = require("hollow")

local is_windows = hollow.platform.is_windows == true

local default_font_size = 14
local default_domain = is_windows and "pwsh" or "unix"
---@type table<string, HollowDomainConfig>
local domains = {}

if is_windows then
  domains.pwsh = { shell = "pwsh.exe" }
  domains.powershell = { shell = "powershell.exe" }
  domains.cmd = { shell = "cmd.exe" }
else
  domains.unix = { shell = hollow.platform.default_shell }
end

hollow.config.set({
  max_fps = 120,
  idle_max_fps = 15,
  command_timing = false,
  synchronized_output = true,
  debug_overlay = false,
  renderer_single_pane_direct = false,
  vsync = false,
  hide_mouse_cursor_when_typing = true,
  backend = "sokol",
  default_domain = default_domain,
  domains = domains,
  fonts = {
    size = default_font_size,
    line_height = 0.93,
    smoothing = "grayscale",
    hinting = "light",
    ligatures = true,
    embolden = 0.33,
    italic_embolden = 0.5,
    family = "JetBrains Mono",
  },
  cols = 120,
  rows = 34,
  scrollback = 10000000,
  padding = 5,
  alternate_screen_padding = 0, --TUI like nvim
  alternate_screen_resize_nudge = false, -- If nvim does not resize when opening a new buffer, set this to true
  window_title = "hollow",
  window_width = 1440,
  window_height = 900,
  restore_window_placement = true, -- Windows: remember window size, position, and maximized state
  top_bar_mode = "always",
  split_width = 1,
  floating_pane = {
    border_radius = 8,
    shadow_size = 16,
    shadow_opacity = 0.45,
  },
  cursor = {
    unfocused = "block_hollow",
  },
  unfocused_pane = {
    dim = 0.2,
  },
  -- Title strip above docked panes; the strip is also the dock's drag handle.
  -- Items: "hide", "undock", "title", "scope", "edge". Click "scope" to switch it.
  dock_header = {
    enabled = true,
    left = { "hide", "undock" },
    center = { "title" },
    right = { "scope" },
  },
  -- Hover buttons on a pane's top edge; see hollow.ui.pane_controls.
  pane_controls = require("hollow.ui.pane_controls").defaults(),
  window_titlebar_show = true,
  scrollbar = {
    enabled = false,
    width = 12,
    min_thumb_size = 24,
    margin = 2,
    jump_to_click = true,
  },
  hyperlinks = {
    enabled = true,
    shift_click_only = true,
    match_www = true,
    prefixes = "https:// http:// file:// ftp:// mailto:",
    delimiters = " \t\r\n\"'<>[]{}|\\^`",
    trim_leading = "([<{'\"",
    trim_trailing = ".,;:!?)]}",
  },
})

if is_windows then
  hollow.config.populate_wsl_domains()
end

hollow.ui.topbar.configure({
  height = 28,
  layout = {
    padding = { left = 4, right = 0, top = 1, bottom = 1 },
  },
  cwd = false,
  key_legend = false,
  time = false,
  split_right = true,
  split_down = true,
  workspace = {
    style = function()
      return {
        radius = 4,
        padding = { left = 6, right = 6, top = 0, bottom = 2 },
        margin = { right = 1, left = 0, top = 0, bottom = 0 },
      }
    end,
    format = function()
      return hollow.ui.workspace.topbar_button({
        colorize = true,
      })
    end,
  },
  separator = {
    text = "|",
    style = { margin = { left = 4, right = 4 } },
  },
  tabs = {
    fit = "content",
    max_width = 20,
    style = function(tab)
      local ui = hollow.theme.current().ui
      local tab_colors = tab.is_active and ui.tab_bar.active_tab
        or (tab.is_hovered and ui.tab_bar.hover_tab or ui.tab_bar.inactive_tab)
      return {
        bg = tab_colors.bg,
        fg = tab_colors.fg,
        radius = 4,
        padding = { left = 6, right = 3, top = 1, bottom = 2 },
        margin = { right = 1 },
        bold = tab.is_active,
      }
    end,
    format = function(tab)
      local ui = hollow.theme.current().ui
      local pane = tab.pane

      local function nonempty(s)
        return s and s ~= "" and s or nil
      end

      local function tab_label()
        return nonempty(tab.title)
          or nonempty(pane and pane.foreground_process)
          or (pane and pane.cwd and hollow.util.basename(pane.cwd))
          or nonempty(pane and pane.title)
          or ""
      end

      local function tab_bell()
        return pane and require("hollow.program_status").pane_has_attention(pane)
          or hollow.tbl(tab.panes or {}):some(function(p)
            return require("hollow.program_status").pane_has_attention(p)
          end)
      end

      local zoomed = hollow.tbl(tab.panes or {}):find(function(p)
        return p.is_maximized
      end)

      local indicator_gap = " " -- U+2003 EM SPACE
      local spans = {
        zoomed and hollow.ui.span(require("hollow.ui.icons").window_unzoom .. indicator_gap, {
          fg = ui.widgets.all.divider,
          on_click = function()
            require("hollow.state").get().host_api.restore_pane_layout(zoomed.id)
          end,
          hover = { fg = ui.tab_bar.hover_tab.fg },
        }) or hollow.ui.span(""),
        hollow.ui.span(tab_label(), {
          on_click = function()
            hollow.term.focus_tab(tab.id)
          end,
          hover = { fg = ui.tab_bar.hover_tab.fg },
        }),
        hollow.ui.span("  ×", {
          fg = ui.widgets.all.divider,
          on_click = function()
            hollow.term.close_tab(tab.id)
          end,
          hover = { fg = ui.tab_bar.hover_tab.fg },
        }),
      }

      local program_status = require("hollow.program_status")
      local status, state = program_status.badge(tab.panes or { pane })
      if status then
        table.insert(
          spans,
          2,
          hollow.ui.span(status:gsub(" $", indicator_gap), {
            fg = program_status.color(state),
            bold = true,
          })
        )
      end

      if tab_bell() then
        table.insert(
          spans,
          2,
          hollow.ui.span("●" .. indicator_gap, { fg = "#ffcc66", bold = true })
        )
      end

      return spans
    end,
  },
})

hollow.events.on("config:reloaded", function()
  hollow.ui.notify.info("Config reloaded")
end)

hollow.events.on("workspace:closed", function(ev)
  local label = ev.name ~= "" and ("'" .. ev.name .. "'") or "workspace"
  hollow.ui.notify.info("Workspace [" .. label .. "] has been closed")
end)

hollow.events.on("quick_select:no_matches", function()
  hollow.ui.notify.info("Quick select: no matches in visible pane")
end)

hollow.events.on("quick_select:action_executed", function(event)
  hollow.ui.notify.info(string.format("Quick select %s: %s", event.action, event.text))
end)

hollow.keymap.set_leader("<C-Space>", { timeout_ms = 5000 })
-- Preview appears only when you pause; shortcuts never wait for it.
-- hollow.ui.leader_preview.configure({ delay_ms = 200, align = "bottom_right", width = 48 })
-- hollow.ui.leader_preview.configure(false) -- hide hints, keep leader bindings
hollow.keymap.group("<leader>u", "Configuration")
-- hollow.keymap.default("<C-S-c>", "copy_selection")
-- hollow.keymap.default("<C-S-v>", "paste_clipboard")
hollow.keymap.default("<S-Insert>", "paste_clipboard")
hollow.keymap.default("<C-\\>", "split_vertical")
hollow.keymap.default("<C-S-\\>", "split_horizontal")
hollow.keymap.default("<C-S-t>", "new_tab")
hollow.keymap.default("<C-S-x>", "close_tab")
hollow.keymap.default("<C-S-w>", "close_pane")
hollow.keymap.default("<C-Tab>", "next_tab")
hollow.keymap.default("<C-S-Tab>", "prev_tab")
hollow.keymap.default("<S-A-Right>", "next_tab")
hollow.keymap.default("<S-A-Left>", "prev_tab")
hollow.keymap.default("<C-S-n>", "new_workspace")
hollow.keymap.default("<C-S-p>", "workspace_switcher")
hollow.keymap.default("<C-S-r>", "rename_workspace")
hollow.keymap.default("<C-S-q>", "close_workspace")
hollow.keymap.default("<C-S-PageUp>", "next_workspace")
hollow.keymap.default("<C-S-PageDown>", "prev_workspace")
hollow.keymap.default("<C-S-Left>", "focus_pane_left")
hollow.keymap.default("<C-S-Right>", "focus_pane_right")
hollow.keymap.default("<C-S-Up>", "focus_pane_up")
hollow.keymap.default("<C-S-Down>", "focus_pane_down")
hollow.keymap.default("<C-S-m>", "maximize_pane")
hollow.keymap.default("<C-S-f>", "toggle_pane_floating")
hollow.keymap.default("<C-A-h>", "move_pane_left")
hollow.keymap.default("<C-A-l>", "move_pane_right")
hollow.keymap.default("<C-A-k>", "move_pane_up")
hollow.keymap.default("<C-A-j>", "move_pane_down")
hollow.keymap.default("<C-A-Left>", "resize_pane_left")
hollow.keymap.default("<C-A-Right>", "resize_pane_right")
hollow.keymap.default("<C-A-Up>", "resize_pane_up")
hollow.keymap.default("<C-A-Down>", "resize_pane_down")
hollow.keymap.default("<A-S-PageUp>", "scrollback_page_up")
hollow.keymap.default("<A-S-PageDown>", "scrollback_page_down")
hollow.keymap.default("<C-S-Home>", "scrollback_top")
hollow.keymap.default("<C-S-End>", "scrollback_bottom")
hollow.keymap.default("<C-S-X>", "copy_mode")
hollow.keymap.default("<A-S-Up>", "prompt_jump_prev")
hollow.keymap.default("<A-S-Down>", "prompt_jump_next")
hollow.keymap.default("<leader>f", "find", { desc = "find text" })
hollow.keymap.default("<leader>/", "find", { desc = "search" })
hollow.keymap.default("<leader>q", "quick_select", { desc = "quick select" })

hollow.keymap.default("h", "copy_mode_move_left", { mode = "copy_mode" })
hollow.keymap.default("j", "copy_mode_move_down", { mode = "copy_mode" })
hollow.keymap.default("k", "copy_mode_move_up", { mode = "copy_mode" })
hollow.keymap.default("<A-S-Up>", "prompt_jump_prev", { mode = "copy_mode" })
hollow.keymap.default("<A-S-Down>", "prompt_jump_next", { mode = "copy_mode" })
hollow.keymap.default("l", "copy_mode_move_right", { mode = "copy_mode" })
hollow.keymap.default("<Left>", "copy_mode_move_left", { mode = "copy_mode" })
hollow.keymap.default("<Down>", "copy_mode_move_down", { mode = "copy_mode" })
hollow.keymap.default("<Up>", "copy_mode_move_up", { mode = "copy_mode" })
hollow.keymap.default("<Right>", "copy_mode_move_right", { mode = "copy_mode" })
hollow.keymap.default("<PageUp>", "copy_mode_page_up", { mode = "copy_mode" })
hollow.keymap.default("<PageDown>", "copy_mode_page_down", { mode = "copy_mode" })
hollow.keymap.default("<Home>", "copy_mode_top", { mode = "copy_mode" })
hollow.keymap.default("<End>", "copy_mode_bottom", { mode = "copy_mode" })
hollow.keymap.default("gg", "copy_mode_top", { mode = "copy_mode" })
hollow.keymap.default("G", "copy_mode_bottom", { mode = "copy_mode" })
hollow.keymap.default("0", "copy_mode_line_start", { mode = "copy_mode" })
hollow.keymap.default("$", "copy_mode_line_end", { mode = "copy_mode" })
hollow.keymap.default("v", "copy_mode_begin_selection", { mode = "copy_mode" })
hollow.keymap.default("<C-v>", "copy_mode_begin_block_selection", { mode = "copy_mode" })
hollow.keymap.default("<Space>", "copy_mode_clear_selection", { mode = "copy_mode" })
hollow.keymap.default("/", "copy_mode_search", { mode = "copy_mode" })
hollow.keymap.default("n", "copy_mode_search_next", { mode = "copy_mode" })
hollow.keymap.default("N", "copy_mode_search_prev", { mode = "copy_mode" })
hollow.keymap.default("y", "copy_mode_copy_selection", { mode = "copy_mode" })
hollow.keymap.default("<Enter>", "copy_mode_copy_selection", { mode = "copy_mode" })
hollow.keymap.default("q", "copy_mode_exit", { mode = "copy_mode" })
hollow.keymap.default("<Esc>", "copy_mode_exit", { mode = "copy_mode" })
hollow.keymap.default("<C-S-minus>", "font_size_decrease")
hollow.keymap.default("<C-S-equal>", "font_size_increase")
hollow.keymap.default("<C-0>", "font_size_reset")
hollow.keymap.default("<leader>r", "rename_tab", { desc = "rename tab" })
hollow.keymap.default("<leader>uu", "reload_config", { desc = "reload config" })
hollow.keymap.default("<leader>p", "command_palette", { desc = "command palette" })
hollow.keymap.default("<leader>c", "command_line", { desc = "command line" })
hollow.keymap.default("<leader>l", "lua_repl", { desc = "Lua REPL" })
hollow.keymap.default("<leader>n", "mux_navigator", { desc = "mux navigator" })
hollow.keymap.default("<leader>m", "select_minimized_pane", { desc = "select minimized pane" })
hollow.keymap.default(
  "<leader>M",
  "toggle_pane_minimized",
  { desc = "minimize or restore floating pane" }
)
hollow.keymap.default("<leader>a", "activity_center", { desc = "activity center" })
hollow.keymap.default("<C-S-.>", "activity_center", { desc = "activity center" })
hollow.keymap.default("<leader>h", "notification_history", { desc = "notification history" })

-- Load local plugin for demo purposes
-- hollow.plugins.setup({
--   plugins = {
--     "~/hollow-spirit",
--   },
-- })

-- LuaLS autocompletion and editor setup is documented in
-- docs/development.md → "Editor support (LuaLS)".
--
-- Example user overrides:
--
-- hollow.config.set({
--   default_domain = "pwsh",
--   top_bar_mode = "always",
--   window_titlebar_show = false,
--   fonts = { size = 16, family = "Consolas" },
--   watch_dirs = {
--     "./local",
--     os.getenv("HOME") .. "/Projects/my-hollow-plugins",
--   },
-- })
--
-- hollow.config.set({
--   domains = {
--     devbox = {
--       ssh = {
--         alias = "devbox",
--         backend = "wsl",
--         reuse = "auto",
--       },
--     },
--     wsl = {
--       shell = "wsl.exe",
--       env = {
--         HOLLOW_THEME = "kanagawa-wave",
--       },
--     },
--   },
-- })
--
-- hollow.ui.workspace.configure({
--   sources = {
--     {
--       domain = "UbuntuWSL",
--       cwd_resolver = "wsl_unc",
--       roots = {
--         "\\\\wsl$\\Ubuntu\\home\\me\\Projects",
--       },
--     },
--   },
-- })
