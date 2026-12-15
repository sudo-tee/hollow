local format = require("hollow.bundled.activity_center.activity_center.format")
local hollow = require("hollow")
local styles = require("hollow.bundled.activity_center.activity_center.styles")

local ui = hollow.ui
local kit = ui.kit
local color = hollow.color
local icons = kit.icons
local list_row = kit.stylesheet.list_row
local util = hollow.util

local M = {}

local DETAIL_HINTS = {
  { "↑/↓", "scroll" },
  { "PgUp/PgDn", "page" },
  { "y/<C-c>", "copy" },
}

local function render_details_header(session)
  local theme = session.theme
  return {
    ui.text("Activity details", styles(theme).title),
    ui.spacer(),
    ui.components.button({
      id = "activity:copy",
      text = session.copy_feedback or "Copy",
      theme = theme,
      style = styles(theme).label,
      on_click = session.copy,
    }),
  }
end

local function render_header(session)
  local theme = session.theme
  local summary = hollow.activity.summary()
  local worst
  for _, entry in ipairs(hollow.activity.list({ view = "inbox" })) do
    if (format.LEVEL_RANK[entry.level] or 0) > (format.LEVEL_RANK[worst] or 0) then
      worst = entry.level
    end
  end
  return {
    ui.text("Activity  ", styles(theme).title),
    ui.components.tabs({
      theme = theme,
      gap = "1ch",
      active = "activity:" .. session.view,
      on_select = function(id)
        return session.set_view(id:match("^activity:(.+)$"))
      end,
      tabs = {
        {
          id = "activity:inbox",
          label = "Inbox",
          badge = summary.count > 0
              and {
                text = tostring(summary.count),
                color = format.BADGE_LEVELS[worst] and theme.notify_levels[worst] or theme.title,
              }
            or nil,
        },
        { id = "activity:history", label = "History" },
      },
    }),
    ui.spacer(),
    ui.when(summary.count > 0, function()
      return ui.components.button({
        id = "activity:dismiss-all",
        text = "Dismiss all",
        theme = theme,
        style = styles(theme).muted,
        on_click = function()
          return hollow.activity.dismiss_all()
        end,
      })
    end, function()
      return ui.text("")
    end),
  }
end

local function measure_columns(session)
  local theme = session.theme
  -- Fixed-width trailing columns keep pills and ages aligned across rows.
  local pill_cap = math.min(20, math.floor(session.width / 4))
  local pill_width, time_width = 0, 0
  for _, entry in ipairs(session.rows) do
    if not entry.header_category then
      pill_width =
        math.max(pill_width, util.display_width(util.truncate_end(entry.workspace or "", pill_cap)))
      time_width = math.max(time_width, util.display_width((format.age(entry))))
    end
  end
  return {
    pill_cap = pill_cap,
    pill_width = pill_width,
    time_width = time_width,
    stale = theme.stale or color.darken_hex_color(theme.muted, 0.35, theme.muted),
  }
end

local function category_nodes(theme, entry, row_state)
  local selected = row_state.selected
  local s = styles(theme, { selected = selected })
  return {
    ui.text("  ", list_row(theme, { selected = selected }).section_indicator),
    ui.text((entry.expanded and icons.expanded or icons.collapsed) .. " ", s.category_arrow),
    ui.text(entry.title, s.category_title),
    ui.text(" (" .. entry.count .. ")", s.category_count),
  }
end

local function render_workspace_pill(theme, entry, workspace, columns)
  return ui.when(columns.pill_width > 0, function()
    return ui.when(workspace ~= "", function()
      local colors = ui.workspace_color(entry.workspace)
      return {
        ui.text(workspace, ui.style(styles(theme).pill, { fg = colors.fg, bg = colors.bg })),
        ui.text(string.rep(" ", columns.pill_width - util.display_width(workspace))),
      }
    end, function()
      return ui.text(string.rep(" ", columns.pill_width), styles(theme).pill_gap)
    end)
  end)
end

local function render_dismiss_button(theme, entry, row_state)
  return ui.when(entry.pending, function()
    return ui.components.button({
      id = "activity:dismiss:" .. entry.id,
      text = icons.close,
      theme = theme,
      style = styles(theme, { selected = row_state.selected }).dismiss,
      on_click = function()
        return hollow.activity.dismiss(entry.id)
      end,
    })
  end, function()
    return ui.text(" ", styles(theme).dismiss_gap)
  end)
end

local function entry_nodes(session, entry, row_state, columns)
  local theme = session.theme
  local selected = row_state.selected
  local workspace = util.truncate_end(entry.workspace or "", columns.pill_cap)
  local time, seconds = format.age(entry)
  local indent = session.row_group[entry] and "  " or ""
  local reserved = 11
    + util.display_width(indent)
    + columns.time_width
    + (columns.pill_width > 0 and columns.pill_width + 4 or 0)
    + (entry.pane_closed and 13 or 0)
  local budget = math.max(8, session.width - reserved)
  local primary, secondary = format.row_parts(entry)
  primary = util.truncate_end(primary, budget)
  local rest = budget - util.display_width(primary) - 3
  secondary = secondary and rest > 0 and util.truncate_end(secondary, rest) or nil
  local entry_s = format.entry_styles(theme, entry, row_state, columns, seconds)
  return {
    ui.text("  ", list_row(theme, { selected = selected }).indicator),
    ui.text(indent),
    ui.text(format.marker(entry), entry_s.marker),
    ui.text(primary, entry_s.primary),
    ui.text(secondary and " · " or "", styles(theme).muted),
    ui.text(secondary or "", entry_s.secondary),
    ui.spacer(),
    ui.text(entry.pane_closed and "pane closed  " or "", entry_s.stale),
    render_workspace_pill(theme, entry, workspace, columns),
    ui.text(
      "  " .. string.rep(" ", columns.time_width - util.display_width(time)) .. time,
      entry_s.time
    ),
    ui.text("  "),
    render_dismiss_button(theme, entry, row_state),
  }
end

local function build_line(c, cell_h, prefix, nodes)
  return c.rich({ prefix = prefix, width = "grow", height = cell_h, scroll_x = true, nodes })
end

local function build_footer(c, theme, cell_h, row_hints, global_hints)
  if row_hints.kind == nil then
    row_hints.theme, row_hints.description_style = theme, { fg = theme.fg }
    row_hints = c.hints(row_hints)
  end
  global_hints.theme, global_hints.description_style = theme, styles(theme).muted
  return c.row({
    row_hints,
    c.spacer(),
    c.hints(global_hints),
  }, { id = "activity:hints", width = "grow", height = cell_h, scroll_x = true })
end

local function render_details(session, ctx, cell_h)
  local c = ui.components
  local theme = session.theme
  local measured = ctx.metrics and ctx.metrics["activity:details"]
  if measured then
    session.detail_options.row_budget =
      math.max(1, math.min(20, math.floor(measured.height / cell_h)))
  end
  local detail_viewport = session.detail_view.visible()
  local body = c.each(detail_viewport.lines, function(text)
    return c.text(text, { fg = theme.fg }, { wrap = "none" })
  end)
  local header = render_details_header(session)
  local scrollbar = detail_viewport.scrollbar
  return c.stack({
    theme = theme,
    divided = true,
    width = "grow",
    height = "grow",
    gap = cell_h,
    build_line(c, cell_h, "activity:details:header", header),
    c.scroll({
      id = "activity:details",
      theme = theme,
      ctx = ctx,
      width = "grow",
      height = "grow",
      measure = true,
      scrollbar = scrollbar and {
        id = scrollbar.id,
        ratio = scrollbar.ratio,
        size = scrollbar.size,
        track_color = theme.scrollbar_track,
        thumb_color = theme.scrollbar_thumb,
      } or nil,
      body,
    }),
    build_footer(c, theme, cell_h, util.clone_value(DETAIL_HINTS), { { "Esc", "back" } }),
  }),
    session.height * cell_h
end

local function build_row_hints(session, c)
  local theme = session.theme
  local selected = session.rows[session.list.nav.index]
  if session.copy_feedback then
    return c.text(session.copy_feedback, styles(theme).success, { wrap = "none" })
  end
  local row_hints = {}
  if selected and selected.header_category then
    row_hints[1] = { "Enter", selected.expanded and "collapse" or "expand" }
  elseif selected then
    if session.can_open(selected) then
      row_hints[#row_hints + 1] = { "Enter", "open" }
    end
    if not session.searching then
      row_hints[#row_hints + 1] = { "v", "details" }
    end
    row_hints[#row_hints + 1] = { session.searching and "<C-c>" or "y", "copy" }
    if not session.searching and selected.pending and type(selected.id) == "number" then
      row_hints[#row_hints + 1] = { "d", "dismiss" }
    end
  end
  return row_hints
end

function M.render_layout(session, _render_theme, state, ctx)
  local c = ui.components
  local theme = session.theme
  local cell_h = ui.kit.cell_size(ctx).height
  if session.details then
    return render_details(session, ctx, cell_h)
  end

  session.refresh()
  local measured = ctx.metrics and ctx.metrics["activity:viewport"]
  local columns = measure_columns(session)
  local function row_nodes(entry, row_state)
    return entry.header_category and category_nodes(theme, entry, row_state)
      or entry_nodes(session, entry, row_state, columns)
  end
  local row_height = session.rows[1]
      and kit.rich_height(
        row_nodes(session.rows[1], { selected = false, hovered = false, fg = theme.fg }),
        ctx
      )
    or cell_h
  if measured then
    session.clay_budget = math.max(1, math.min(20, math.floor(measured.height / row_height)))
  end
  local viewport = session.list.visible_range()

  local function make_item(entry, index, item_view)
    local id = "activity:item:" .. tostring(entry.id)
    local selected, hovered = index == session.list.nav.index, state.hovered_id == id
    local row_state = {
      selected = selected,
      hovered = hovered,
      fg = styles(theme, { selected = selected, hovered = hovered }).row.fg,
    }
    local entry_id = entry.id
    return c.list_item({
      id = id,
      theme = theme,
      label = entry.header_category and entry.title or format.row_label(entry),
      selected = selected,
      hovered = hovered,
      on_activate = function()
        session.refresh()
        for current, candidate in ipairs(session.rows) do
          if candidate.id == entry_id then
            session.list.nav.index = current
            session.activate(current)
            break
          end
        end
      end,
      c.rich({
        width = "grow",
        prefix = id,
        plain = item_view.plain,
        row_nodes(entry, row_state),
      }),
    })
  end

  local target = session.rows[session.reveal_start and viewport.start_idx or session.list.nav.index]
  local header = build_line(c, cell_h, "activity:header", render_header(session))
  local filter_node
  if session.searching then
    filter_node = c.row({
      c.text("/ ", styles(theme).label),
      c.input({
        behavior = session.filter,
        theme = theme,
        boxed = false,
        -- Search mode owns the filter's keys.
        focusable = false,
      }),
    }, { width = "grow" })
  end

  local list_props = {
    id = "activity:viewport",
    measure = true,
    reveal = target and ("activity:item:" .. tostring(target.id)) or nil,
    reveal_start = session.reveal_start,
    viewport = viewport,
    items = session.rows,
    selected = session.list.nav.index,
    window = 23,
    render_item = make_item,
    empty = c.empty({
      text = session.filter.value ~= "" and "No matching activity"
        or session.view == "inbox" and "All caught up"
        or "No activity recorded",
      style = styles(theme).empty,
      wrap = "words",
    }),
  }

  return c.picker({
    id = "activity:picker",
    theme = theme,
    gap = cell_h,
    list = list_props,
    header = header,
    filter = filter_node,
    hints = build_footer(c, theme, cell_h, build_row_hints(session, c), {
      session.searching and { "Esc", "clear search" } or { "/", "search" },
      { "Tab", "views" },
    }),
  }),
    session.height * cell_h
end

return M
