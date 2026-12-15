-- Small public UI helpers shared by bundled and external plugins.
local common = require("hollow.ui.recipes.common")
local components = require("hollow.ui.components.props")
local icons = require("hollow.ui.icons")
local list_row = require("hollow.ui.recipes.list_row")
local program_status = require("hollow.program_status")
local select_styles = require("hollow.ui.recipes.select")
local shared = require("hollow.ui.shared")
local sheet = require("hollow.ui.style.sheet")
local topbar_styles = require("hollow.ui.recipes.topbar")

local ui = _G.hollow.ui
local kit = {}

local mux_events = {
  "term:program_status_changed",
  "term:bell",
  "term:pane_focused",
  "term:pane_created",
  "term:pane_exited",
  "term:pane_respawned",
  "term:pane_closed",
  "term:pane_layout_changed",
  "term:title_changed",
  "term:cwd_changed",
  "term:foreground_process_changed",
  "term:tab_activated",
  "term:tab_closed",
  "workspace:new",
  "workspace:changed",
  "workspace:closed",
  "config:reloaded",
  "config:changed",
  "theme:changed",
  "term:command_started",
  "term:command_finished",
}

function kit.mux_layout_events(...)
  local events = { unpack(mux_events) }
  for i = 1, select("#", ...) do
    events[#events + 1] = select(i, ...)
  end
  return events
end

kit.theme = shared.widget_theme
kit.overlay_chrome = shared.theme_overlay_chrome
kit.bar_palette = shared.bar_palette
kit.icons = icons
kit.highlight = shared.highlight_inline_nodes
kit.match = shared.select_item_matches
kit.printable_char = shared.printable_char_for_key
kit.program_status = {
  badge = program_status.badge,
  color = program_status.color,
  workspace_badge = program_status.workspace_badge,
  workspace_attention_level = program_status.workspace_attention_level,
  workspace_needs_attention = program_status.workspace_needs_attention,
  attention_style = function(level)
    return topbar_styles(shared.palette("select"), { variant = level }).attention
  end,
}

function kit.rich_height(children, ctx)
  return require("hollow.ui.components.rich").height(children, ctx)
end
kit.stylesheet = {
  define = sheet.define,
  merge = sheet.merge,
  common = common,
  list_row = list_row,
}

function kit.cell_size(ctx)
  ctx = ctx or components.ctx()
  return { width = components.cell_w(ctx), height = components.cell_h(ctx) }
end

function kit.hover(style, hovered_id)
  if hovered_id == nil then
    hovered_id = require("hollow.state").get().ui.topbar_hovered_id
  end
  return shared.apply_hover(style, hovered_id)
end

function kit.match_style(theme)
  return select_styles(theme).match
end

function kit.tooltip(node, options, label, action)
  return require("hollow.ui.widgets.bars.topbar").with_tooltip(node, options, label, action)
end

function kit.workspace_menu(event, switch)
  return require("hollow.ui.widgets.bars.topbar").open_workspace_menu(event, switch)
end

function kit.notify_warn(message, ttl_ms)
  local warn = ui.notify and ui.notify.warn
  if type(warn) == "function" then
    warn(message, { ttl = ttl_ms })
  end
end

ui.workspace_color = require("hollow.ui.workspace_color").get

function kit.workspace_color(name)
  return ui.workspace_color(name)
end
ui.kit = kit
