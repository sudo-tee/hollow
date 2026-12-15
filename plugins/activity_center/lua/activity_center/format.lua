local hollow = require("hollow")
local ui = hollow.ui
local kit = ui.kit
local icons = kit.icons
local program_status = kit.program_status
local styles = require("hollow.bundled.activity_center.activity_center.styles")
local util = hollow.util

local M = {}

M.BADGE_LEVELS = { error = true, warn = true }
M.LEVEL_RANK = { info = 1, success = 1, warn = 2, error = 3 }
M.SECTIONS = { tasks = "Tasks", commands = "Commands", today = "Today", earlier = "Earlier" }

function M.now_ms()
  return hollow.time.now_ms()
end

local function seconds_since(timestamp)
  return math.max(0, math.floor((M.now_ms() - timestamp) / 1000))
end

-- Live work shows elapsed seconds; finished items read as a coarse age.
function M.age(entry)
  local live = entry.started_ms ~= nil
  local timestamp = entry.started_ms or entry.timestamp_ms
  if not timestamp then
    return "", 0
  end
  local seconds = seconds_since(timestamp)
  if seconds < 60 then
    return live and (seconds .. "s") or "now", seconds
  end
  if seconds < 3600 then
    return math.floor(seconds / 60) .. "m", seconds
  end
  return math.floor(seconds / 3600) .. "h", seconds
end

function M.same_day(timestamp)
  local a = os.date("*t", math.floor(timestamp / 1000))
  local b = os.date("*t", math.floor(M.now_ms() / 1000))
  return a.year == b.year and a.yday == b.yday
end

function M.title(entry)
  local label = entry.title
  if not label or label == "" then
    label = entry.state and ("Program " .. entry.state) or "Notification"
  end
  return label .. ((entry.count or 1) > 1 and (" ×" .. entry.count) or "")
end

function M.location(entry)
  return util.words(
    entry.workspace,
    entry.pane_title,
    entry.cwd,
    entry.pane_closed and "(pane closed)" or nil
  )
end

local function squash(value)
  return value and (value:gsub("%s+", " ")) or nil
end

-- Primary text carries identity; secondary carries state or message detail.
function M.row_parts(entry)
  if entry.source == "shell_command" then
    return squash(entry.title or "Command"), "Running"
  end
  if entry.kind == "program" then
    local app = entry.app and entry.app ~= "" and entry.app or "Program"
    local state = entry.state or "idle"
    return squash(app), (state:gsub("^%l", string.upper))
  end
  local label = M.title(entry)
  local message = entry.kind == "notification" and entry.message ~= "" and entry.message or nil
  if message and label == "Notification" then
    return squash(message), nil
  end
  if message == entry.title then
    message = nil
  end
  return squash(label), squash(message)
end

function M.row_label(entry)
  local primary, secondary = M.row_parts(entry)
  return secondary and (primary .. " · " .. secondary) or primary
end

function M.marker(entry)
  if entry.source == "shell_command" and entry.category ~= "task" then
    return "▸ "
  end
  if entry.kind == "program" then
    return program_status.badge({
      {
        program_status = {
          { state = entry.state, kind = entry.block_kind, progress = entry.progress },
        },
      },
    }) or ""
  end
  if entry.kind == "bell" then
    return icons.bell .. " "
  end
  return entry.pending == false and "○ " or "● "
end

local function state_color(theme, entry)
  if entry.source == "shell_command" and entry.category ~= "task" then
    return theme.muted
  end
  return program_status.color(entry.state) or theme.notify_levels[entry.level]
end

function M.entry_styles(theme, entry, row_state, columns, seconds)
  local read = entry.pending == false and not entry.started_ms
  local accent = state_color(theme, entry)
  local status_like = entry.kind == "program" or entry.source == "shell_command"
  local selected = row_state.selected
  local s = styles(theme, {
    variant = read and "read" or nil,
    selected = selected,
    hovered = row_state.hovered,
  })
  return {
    marker = ui.style(s.marker, not read and { fg = accent or row_state.fg }),
    primary = s.primary,
    secondary = ui.style(s.secondary, status_like and accent and { fg = accent }),
    stale = { fg = columns.stale },
    time = ui.style(s.time, seconds >= 3600 and not selected and { fg = columns.stale }),
  }
end

function M.copy_text(entry)
  local heading = entry.title
  if not heading or heading == "" then
    heading = entry.state and ("Program " .. entry.state) or "Notification"
  end
  local message = entry.message or ""
  return message == "" and heading
    or message == heading and message
    or (heading .. "\n\n" .. message)
end

function M.next_refresh_delay(rows)
  local now = M.now_ms()
  local delay
  for _, entry in ipairs(rows) do
    local timestamp = entry.started_ms or entry.timestamp_ms
    if not entry.header_category and timestamp then
      local seconds = math.max(0, math.floor((now - timestamp) / 1000))
      local interval = seconds < 60 and (entry.started_ms and 1000 or 60000)
        or seconds < 3600 and 60000
        or 3600000
      local next_delay = interval - math.max(0, now - timestamp) % interval
      delay = math.min(delay or next_delay, next_delay)
    end
    if entry.kind == "program" and entry.state == "working" then
      delay = math.min(delay or 100, 100 - now % 100)
    end
  end
  return delay
end

return M
