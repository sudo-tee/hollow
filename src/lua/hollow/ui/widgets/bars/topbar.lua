local attention = require("hollow.ui.widgets.attention")
local hidden_panes = require("hollow.ui.widgets.hidden_panes")
local icons = require("hollow.ui.icons")
local keycap = require("hollow.ui.keycap")
local shared = require("hollow.ui.shared")
local styles = require("hollow.ui.recipes.topbar")
local hollow = _G.hollow
local state = require("hollow.state").get()
local ui = hollow.ui
local tbl = hollow.tbl
local util = hollow.util
local M = {}
local DEFAULT_NEW_TAB_TEXT = "+"
local DEFAULT_SHIFTED_NEW_TAB_TEXT = ""
local DEFAULT_SPLIT_RIGHT_TEXT = "" -- Codicon split-horizontal: side-by-side panes.
local DEFAULT_SPLIT_DOWN_TEXT = "" -- Codicon split-vertical: stacked panes.
local DEFAULT_MINIMIZE_TEXT = "" -- Codicon chrome-minimize: full-width line.
local DEFAULT_MAXIMIZE_TEXT = "" -- Codicon chrome-maximize: matching window control box.
local DEFAULT_RESTORE_TEXT = "" -- Codicon chrome-restore: stacked window control boxes.
local DEFAULT_CLOSE_TEXT = icons.window_close -- Codicon chrome-close: matching window control cross.
local RIGHT_GROUP_GAP = 8
local TOOLTIP_DELAY_MS = 500
local tooltip_ticket, tooltip = 0, nil
local slots = { right = {}, workspace_menu = {} }
local MAX_CONTRIBUTIONS = 128

function M.register(slot, id, render)
  local entries = assert(slots[slot], "unknown topbar slot")
  assert(type(id) == "string" and id ~= "", "topbar contribution requires an id")
  assert(type(render) == "function", "topbar contribution requires a function")
  for _, entry in ipairs(entries) do
    if entry.id == id then
      entry.render = render
      ui.topbar.invalidate()
      return
    end
  end
  assert(#entries < MAX_CONTRIBUTIONS, "topbar slot is full")
  entries[#entries + 1] = { id = id, render = render }
  ui.topbar.invalidate()
end

function M.unregister(slot, id)
  local entries = assert(slots[slot], "unknown topbar slot")
  for index, entry in ipairs(entries) do
    if entry.id == id then
      table.remove(entries, index)
      ui.topbar.invalidate()
      return true
    end
  end
  return false
end
local DEFAULT_TOPBAR_LAYOUT = {
  padding = { left = 1, right = 1, top = 1, bottom = 1 },
}

function M.resolved_theme()
  return shared.resolve_topbar_theme()
end

---@param value any
---@return table|nil
local function optional_table(value)
  return type(value) == "table" and value or nil
end

---@param value any
---@return table
local function clone_table(value)
  return util.clone_value(type(value) == "table" and value or {})
end

---@param base table|nil
---@param overlay table|nil
---@return table
function M.merge_tables(base, overlay)
  local result = clone_table(base)
  if type(overlay) == "table" then
    util.merge_tables(result, overlay)
  end
  return result
end

---@param value any
---@return HollowUiRenderableNode|nil
local function configured_topbar_separator(value)
  if value == false then
    return nil
  end
  if type(value) == "string" then
    return ui.span(value)
  end
  if type(value) ~= "table" then
    return nil
  end

  local text = value.text
  if text == nil then
    text = value.value
  end
  if text == nil then
    return nil
  end

  value.style = M.merge_tables(styles(shared.bar_palette()).divider, value.style)
  return ui.text(text, value.style)
end

---@param ctx HollowWidgetCtx
---@param value any
---@return HollowUiRenderableNode|nil
local function configured_topbar_cwd(ctx, value)
  if value == false then
    return nil
  end

  local pane = ctx.term.pane
  local text = pane and pane.cwd or ""
  local style = nil
  if type(value) == "table" then
    style = value.style
    if type(value.format) == "function" then
      local ok, result = pcall(value.format, pane, ctx)
      if ok then
        text = result
      end
    end
  end

  if text == nil or text == "" then
    return nil
  end
  if type(text) == "string" then
    text = " " .. text .. " "
  end
  return ui.text(text, style)
end

---@param value any
---@return table|false
local function configured_topbar_bar_opts(value)
  if value == false then
    return false
  end
  return type(value) == "table" and value or {}
end

local function dismiss_tooltip()
  tooltip_ticket = tooltip_ticket + 1
  if tooltip then
    tooltip = nil
    ui.request_redraw()
  end
end

function M.open_tab_menu(event)
  dismiss_tooltip()
  local id = event.tab_id
  local term = hollow.term
  local workspace = term.current_workspace()
  if not workspace or not event.bounds then
    return
  end
  local function valid()
    local current = term.current_workspace()
    return current and current.id == workspace.id and state.host_api.get_tab_index_by_id(id) ~= nil
  end
  ui.menu({
    anchor = event.bounds,
    valid = valid,
    items = {
      {
        label = "Focus Tab",
        disabled = state.host_api.current_tab_id() == id,
        action = function()
          term.focus_tab(id)
        end,
      },
      {
        label = "Rename Tab…",
        action = function()
          hollow.action.rename_tab({ tab_id = id })
        end,
      },
      {
        label = "Move to Workspace…",
        disabled = next(
          require("hollow.actions").workspace_move_destinations(hollow, workspace, "tab")
        ) == nil,
        action = function()
          hollow.action.move_tab_to_workspace({ tab_id = id })
        end,
      },
      { separator = true },
      {
        label = "Close Tab",
        action = function()
          hollow.action.close_tab({ tab_id = id })
        end,
      },
    },
  })
end

slots.workspace_menu[1] = {
  id = "workspace",
  render = function(workspace, switch)
    return {
      { label = "Switch Workspace…", action = switch or ui.workspace.open_switcher },
      { label = "New Workspace…", action = ui.workspace.create },
      {
        label = "Rename Workspace…",
        action = function()
          ui.workspace.rename(workspace)
        end,
      },
      { separator = true },
      {
        label = "Close Workspace",
        action = function()
          ui.workspace.close(workspace)
        end,
      },
    }
  end,
}

function M.open_workspace_menu(event, switch)
  dismiss_tooltip()
  local workspace = hollow.term.current_workspace()
  if not workspace or not event.bounds then
    return
  end
  local items = {}
  for _, entry in ipairs(slots.workspace_menu) do
    local contribution = entry.render(workspace, switch)
    if contribution then
      for _, item in ipairs(contribution) do
        items[#items + 1] = item
      end
    end
  end
  if #items == 0 then
    return
  end
  ui.menu({
    anchor = event.bounds,
    anchor_id = event.id,
    valid = function()
      local current = hollow.term.current_workspace()
      return current and current.id == workspace.id
    end,
    items = items,
  })
end

local function shortcut_hint(action)
  local bindings = hollow.keymap.find_by_action(action)
  table.sort(bindings, function(a, b)
    return #a < #b or (#a == #b and a < b)
  end)
  return bindings[1] and keycap.label(bindings[1])
end

function ui._button_tooltip(label, action)
  local palette = shared.palette("overlay")
  return {
    text = label,
    shortcut = action and shortcut_hint(action) or nil,
    bg = palette.bg,
    fg = palette.fg,
    shortcut_fg = palette.muted,
    shortcut_bg = palette.hover_bg,
  }
end

function M.with_tooltip(node, options, label, action)
  local text = options.tooltip
  if text == nil or text == true then
    text = label
  end
  if type(text) ~= "function" and (type(text) ~= "string" or text == "") then
    return node
  end
  local click = node.on_click
  node.on_click = function(event)
    dismiss_tooltip()
    click(event)
  end
  node.on_mouse_leave = dismiss_tooltip
  node.on_mouse_enter = function()
    dismiss_tooltip()
    local ticket = tooltip_ticket
    local mounted = state.ui.mounted_topbar
    state.host_api.defer(function()
      if
        tooltip_ticket == ticket
        and state.ui.topbar_hovered_id == node.id
        and state.ui.mounted_topbar == mounted
      then
        tooltip = {
          id = node.id,
          text = text,
          action = options.tooltip_shortcut ~= false and action,
          mounted = mounted,
        }
        ui.request_redraw()
      end
    end, TOOLTIP_DELAY_MS)
  end
  return node
end

slots.right[1] = {
  id = "activity_center",
  render = function()
    return M.with_tooltip(attention.topbar_button(), {}, "Activity Center", "activity_center")
  end,
}

function ui._topbar_tooltip()
  if
    not tooltip
    or state.ui.mounted_topbar ~= tooltip.mounted
    or state.ui.topbar_hovered_id ~= tooltip.id
  then
    return nil
  end
  for _, widget in ipairs(state.ui.overlay_stack) do
    if widget._modal then
      dismiss_tooltip()
      return nil
    end
  end
  local action = tooltip.action
  if type(action) == "function" then
    action = action()
  end
  local label = type(tooltip.text) == "function" and tooltip.text() or tooltip.text
  local result = ui._button_tooltip(label, action)
  result.id = tooltip.id
  return result
end

local function configured_topbar_new_tab(value)
  if value == false then
    return nil
  end

  local options = type(value) == "table" and value or {}
  local id = options.id or "new-tab-button"
  local s = styles(shared.bar_palette())
  local style = M.merge_tables(s.new_tab, options.style)
  style.id = id

  return M.with_tooltip(
    ui.bar.custom({
      id = id,
      style = style,
      render = function()
        local shifted = state.ui.topbar_hovered_id == id and state.ui.topbar_hovered_shifted
        if shifted then
          return options.shifted_text or DEFAULT_SHIFTED_NEW_TAB_TEXT
        end
        return options.text or DEFAULT_NEW_TAB_TEXT
      end,
      on_click = function(event)
        if event and event.shifted then
          ui._open_domain_menu(event.bounds, id)
        else
          hollow.action.new_tab({ insert_at_end = true })
        end
      end,
    }),
    options,
    function()
      return state.ui.topbar_hovered_shifted and "New tab in a different domain" or "New tab"
    end,
    function()
      return state.ui.topbar_hovered_shifted and "new_tab_in_domain" or "new_tab"
    end
  )
end

local function is_window_maximized()
  return type(state.host_api) == "table"
    and type(state.host_api.window_is_maximized) == "function"
    and state.host_api.window_is_maximized() == true
end

local function uses_native_snap_layouts()
  return type(hollow.platform) == "table"
    and hollow.platform.is_windows == true
    and hollow.config.get("window_titlebar_show") == false
end

local function configured_topbar_button(value, id, text, on_click, recipe, label, action, extra)
  if value ~= true and type(value) ~= "table" then
    return false
  end

  local options = type(value) == "table" and value or {}
  id = options.id or id
  local style = M.merge_tables(styles(shared.bar_palette())[recipe or "new_tab"], options.style)
  style.id = id

  local tooltip_options = options
  if extra and extra.suppress_default_tooltip and options.tooltip == nil then
    tooltip_options = M.merge_tables(options, { tooltip = false })
  end

  return M.with_tooltip(
    ui.bar.custom({
      id = id,
      style = style,
      window_action = extra and extra.window_action or nil,
      render = function()
        if extra and extra.render_text then
          return extra.render_text(options)
        end
        return options.text or text
      end,
      on_click = on_click,
    }),
    tooltip_options,
    label,
    action
  )
end

local function split_right()
  hollow.action.split_vertical()
end

local function split_down()
  hollow.action.split_horizontal()
end

local function minimize_window()
  state.host_api.request_window_minimize()
end

local function toggle_maximize_window()
  state.host_api.request_window_toggle_maximize()
end

local function close_window()
  state.host_api.request_window_close()
end

local function maximize_button_text(options)
  if is_window_maximized() then
    return options.restore_text or options.text or DEFAULT_RESTORE_TEXT
  end
  return options.text or DEFAULT_MAXIMIZE_TEXT
end

local function maximize_button_tooltip()
  return is_window_maximized() and "Restore window" or "Maximize window"
end

local function configured_topbar_time(value)
  if value == false then
    return false
  end

  local format = "%H:%M"
  local opts
  if type(value) == "string" then
    format = value
  elseif type(value) == "table" then
    format = value.format or format
    opts = value.style ~= nil and { style = value.style } or nil
  end
  return ui.bar.time(format, opts)
end

---@return HollowUiWidget|nil
function M.widget()
  local opts = optional_table(state.ui.configured_topbar)
  if opts == nil then
    return nil
  end

  return ui.new_widget("topbar", {
    height = tonumber(opts.height) or M.resolved_theme().height,
    style = M.merge_tables({ bg = M.resolved_theme().background }, opts.style),
    layout = type(opts.layout) == "table" and opts.layout or DEFAULT_TOPBAR_LAYOUT,
    render = function(ctx)
      local workspace = configured_topbar_bar_opts(opts.workspace)
      local tabs = configured_topbar_bar_opts(opts.tabs)
      local new_tab = configured_topbar_new_tab(opts.new_tab)
      local right_split = configured_topbar_button(
        opts.split_right,
        "split-right-button",
        DEFAULT_SPLIT_RIGHT_TEXT,
        split_right,
        "split_button",
        "Split right",
        "split_vertical"
      )
      local down_split = configured_topbar_button(
        opts.split_down,
        "split-down-button",
        DEFAULT_SPLIT_DOWN_TEXT,
        split_down,
        "split_button",
        "Split down",
        "split_horizontal"
      )
      local minimize = configured_topbar_button(
        opts.minimize,
        "window-minimize-button",
        DEFAULT_MINIMIZE_TEXT,
        minimize_window,
        "window_button",
        "Minimize window"
      )
      local maximize = configured_topbar_button(
        opts.maximize,
        "window-maximize-button",
        DEFAULT_MAXIMIZE_TEXT,
        toggle_maximize_window,
        "window_button",
        maximize_button_tooltip,
        nil,
        {
          window_action = "maximize",
          render_text = maximize_button_text,
          suppress_default_tooltip = uses_native_snap_layouts(),
        }
      )
      local close = configured_topbar_button(
        opts.close,
        "window-close-button",
        DEFAULT_CLOSE_TEXT,
        close_window,
        "close_button",
        "Close window"
      )
      local expanding_tabs = tabs ~= false and tabs.fit ~= "content"
      local separator = configured_topbar_separator(opts.separator)
      local cwd = configured_topbar_cwd(ctx, opts.cwd)
      local key_legend = configured_topbar_bar_opts(opts.key_legend)
      local items = tbl({
          workspace ~= false and ui.bar.workspace(workspace),
          separator ~= nil and workspace ~= false and tabs ~= false and separator,
          expanding_tabs and new_tab or false,
          tabs ~= false and ui.bar.tabs(tabs),
          not expanding_tabs and new_tab or false,
        })
        :filter(function(item)
          return item ~= false
        end)
        :get()
      local right_items = { opts.hidden_panes ~= false and hidden_panes.topbar_button(ctx) }
      for _, entry in ipairs(slots.right) do
        local node = entry.render(ctx)
        if node then
          right_items[#right_items + 1] = node
        end
      end
      tbl(right_items):concat({
        right_split,
        down_split,
        cwd or false,
        key_legend ~= false and ui.bar.key_legend(key_legend),
        configured_topbar_time(opts.time),
        -- Space after the activity group, even when window controls are hidden.
        -- An empty span reserves width without painting or taking clicks.
        ui.span("", { padding = { right = RIGHT_GROUP_GAP } }),
        minimize,
        maximize,
        close,
      })
      right_items = tbl(right_items)
        :filter(function(item)
          return item ~= false
        end)
        :get()

      if #right_items > 0 then
        tbl(items):concat({ ui.spacer() }, right_items)
      end

      return items
    end,
  })
end
local function visible_bar_item_count(items)
  return tbl(items):count(function(item)
    return item.kind ~= "spacer"
  end)
end

local function sync_topbar_config(opts)
  local topbar_theme = M.resolved_theme()
  local style = M.merge_tables({ bg = topbar_theme.background }, opts.style)
  local config_opts = {
    top_bar_height = tonumber(opts.height) or topbar_theme.height,
  }

  if style.bg ~= nil then
    config_opts.top_bar_bg = style.bg
  end

  hollow.config.set(config_opts)
end
function M.configure(opts)
  dismiss_tooltip()
  opts = opts or {}
  local configured = clone_table(state.ui.configured_topbar)
  util.merge_tables(configured, opts)
  state.ui.configured_topbar = configured
  sync_topbar_config(configured)
end
return M
