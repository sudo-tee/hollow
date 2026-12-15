local format = require("hollow.bundled.activity_center.activity_center.format")
local hollow = require("hollow")
local keymap = require("hollow.bundled.activity_center.activity_center.keymap")
local render = require("hollow.bundled.activity_center.activity_center.render")

local ui = hollow.ui
local kit = ui.kit
local util = hollow.util

local M = {}
local active

local DEFAULT_WIDTH = 100
local DEFAULT_HEIGHT = 24

local function build_session(opts)
  local view = opts.view or "inbox"
  assert(view == "inbox" or view == "history", "activity view must be inbox or history")
  local theme = kit.theme("select", opts.theme)
  local width = opts.width or DEFAULT_WIDTH
  local height = opts.height or opts.max_height or DEFAULT_HEIGHT
  height = math.min(height, opts.max_height or height)
  local detail_options = {
    width = width - 6,
    row_budget = math.min(20, math.max(1, height - 4)),
  }

  local session = {
    view = view,
    theme = theme,
    width = width,
    height = height,
    clay_budget = math.min(20, math.max(1, height - 6)),
    expanded = { tasks = true, commands = false, today = true, earlier = true },
    search_expanded = {},
    searching = false,
    reveal_start = false,
    details = nil,
    copy_feedback = nil,
    detail_options = detail_options,
    detail_view = ui.text_view(detail_options),
    rows = {},
    row_group = {},
  }

  local function category_expanded(category)
    if session.filter.value ~= "" then
      return session.search_expanded[category] ~= false
    end
    return session.expanded[category]
  end

  function session.refresh()
    local selected = session.list and session.rows[session.list.nav.index]
    local selected_id = selected and selected.id
    local entries = hollow.activity.list({ view = session.view })
    local running = session.view == "inbox" and hollow.activity.running() or {}
    local blocked = {}
    for _, entry in ipairs(entries) do
      if entry.kind == "program" and entry.state == "blocked" then
        blocked["program:" .. entry.pane_id .. ":" .. entry.program_id] = true
      end
    end
    running = hollow
      .tbl(running)
      :filter(function(entry)
        return entry.state ~= "blocked" or not blocked[entry.id]
      end)
      :get()
    local fuzzy = session.view ~= "history"
    local function matching(items)
      local matches = {}
      for _, entry in ipairs(items) do
        local text = util.words(
          format.row_label(entry),
          format.title(entry),
          entry.message,
          format.location(entry),
          entry.state
        )
        if session.filter.value == "" or kit.match(session.filter.value, text, fuzzy) then
          matches[#matches + 1] = entry
        end
      end
      return matches
    end
    local rows = {}
    local row_group = {}
    local groups = { tasks = {}, commands = {}, today = {}, earlier = {} }
    local order = { "tasks", "commands" }
    if session.view == "history" then
      order = { "today", "earlier" }
      for _, entry in ipairs(entries) do
        local category = (not entry.timestamp_ms or format.same_day(entry.timestamp_ms)) and "today"
          or "earlier"
        groups[category][#groups[category] + 1] = entry
      end
    else
      rows = matching(entries)
    end
    for _, entry in ipairs(running) do
      local category = entry.source == "shell_command" and entry.category ~= "task" and "commands"
        or "tasks"
      groups[category][#groups[category] + 1] = entry
    end
    for _, category in ipairs(order) do
      local items = matching(groups[category])
      if #items > 0 then
        local open = category_expanded(category)
        rows[#rows + 1] = {
          id = "category:" .. category,
          header_category = category,
          title = format.SECTIONS[category],
          count = #items,
          expanded = open,
        }
        if open then
          for _, entry in ipairs(items) do
            rows[#rows + 1] = entry
            row_group[entry] = category
          end
        end
      end
    end
    session.rows = rows
    session.row_group = row_group
    if session.list then
      for index, entry in ipairs(rows) do
        if entry.id == selected_id then
          session.list.nav.index = index
          return
        end
      end
      session.list.nav.index = math.max(1, math.min(session.list.nav.index, #rows))
    end
  end

  local function skip_leading_header()
    local rows = session.rows
    if rows[1] and rows[1].header_category and rows[2] and not rows[2].header_category then
      session.list.nav.index = 2
    end
  end

  session.filter = ui.text_input({
    on_change = function(value)
      session.search_expanded = {}
      session.list.nav.index = 1
      session.refresh()
      if value ~= "" then
        skip_leading_header()
      end
    end,
  })

  function session.set_view(value)
    session.view = value
    session.list.nav.index = 1
    session.refresh()
    skip_leading_header()
  end

  function session.toggle_category(category)
    local selected = session.rows[session.list.nav.index]
    local target = session.filter.value ~= "" and session.search_expanded or session.expanded
    target[category] = not category_expanded(category)
    if selected and session.row_group[selected] == category and not target[category] then
      for index, entry in ipairs(session.rows) do
        if entry.header_category == category then
          session.list.nav.index = index
          break
        end
      end
    end
    session.refresh()
  end

  function session.can_open(entry)
    return entry.pane_id and not entry.pane_closed and hollow.term.pane_by_id(entry.pane_id) ~= nil
  end

  function session.activate(index)
    local entry = session.rows[index]
    if entry and entry.header_category then
      session.toggle_category(entry.header_category)
      return
    end
    if not entry or not session.can_open(entry) then
      return
    end
    hollow.term.focus_pane_by_id(entry.pane_id)
    if type(entry.id) == "number" then
      hollow.activity.dismiss(entry.id)
    end
    session.modal.close()
  end

  function session.dismiss()
    local entry = session.rows[session.list.nav.index]
    if entry and type(entry.id) == "number" then
      hollow.activity.dismiss(entry.id)
      session.refresh()
    end
  end

  function session.inspect()
    session.copy_feedback = nil
    local entry = session.rows[session.list.nav.index]
    session.details = entry and not entry.header_category and entry or nil
    if session.details then
      session.detail_view.set(
        format.title(session.details)
          .. "\n\n"
          .. (session.details.message or "")
          .. "\n\n"
          .. format.location(session.details)
      )
    end
  end

  function session.copy()
    local entry = session.details or session.rows[session.list.nav.index]
    if not entry or entry.header_category then
      return
    end
    session.copy_feedback = hollow.clipboard.write(format.copy_text(entry)) and "Copied"
      or "Copy failed"
  end

  function session.close_search()
    session.searching = false
    session.filter.set("")
    session.refresh()
  end

  session.refresh()
  session.list = ui.selectable_list({
    id_prefix = "activity",
    items = function()
      return session.rows
    end,
    row_budget = function()
      return session.clay_budget
    end,
    on_activate = session.activate,
  })
  skip_leading_header()

  return session
end

---@param opts? HollowUiActivityOptions
---@return HollowUiModalHandle | nil
function M.open(opts)
  if active then
    return active
  end
  opts = opts or {}
  local session = build_session(opts)
  local chrome = opts.chrome
  if chrome == nil then
    chrome = kit.overlay_chrome(session.theme)
  end
  local backdrop = opts.backdrop
  if backdrop == nil then
    backdrop = session.theme.backdrop
  end

  local modal = ui.modal({
    title = "Activity",
    exclusive = false,
    on_unmount = function()
      active = nil
    end,
    theme = session.theme,
    width = session.width,
    height = opts.height,
    max_height = opts.max_height or session.height,
    chrome = chrome,
    backdrop = backdrop,
    theme_backdrop = opts.backdrop == nil,
    layout_events = ui.kit.mux_layout_events("activity:changed"),
    layout_refresh_after = function()
      if session.details then
        return nil
      end
      return format.next_refresh_delay(session.rows)
    end,
    render = function(render_theme, state, ctx)
      return render.render_layout(session, render_theme, state, ctx)
    end,
    on_event = function(name, event)
      local consumed = (session.details and session.detail_view or session.list).on_event(
        name,
        event
      )
      if
        not session.details
        and consumed
        and (
          name == "overlay:scrollbar"
          or name == "overlay:scroll" and (event and event.delta or 0) ~= 0
        )
      then
        session.reveal_start = true
      end
      return consumed
    end,
    keys = keymap.build(session),
  })
  session.modal = modal
  active = modal
  return modal
end

return M
