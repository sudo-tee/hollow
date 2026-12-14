-- Optional, local to this Lua runtime. Keep only the fields the picker needs.
local hollow = require("hollow")
local M = {}
local rows, by_id, serial = {}, {}, 0
local limit, filter, installed

function M.clear()
  rows, by_id = {}, {}
end

local function record(event)
  local command, pane = event.command, event.pane
  if not pane or type(command) ~= "string" or #command == 0 or #command > 4096
    or command:match("^%s") or command:find("%c")
  then
    return
  end
  if filter then
    local ok, keep = pcall(filter, command, pane)
    if not ok or keep ~= true then
      return
    end
  end
  local status = event.status == nil and "unknown" or "exit " .. event.status
  local elapsed = event.took_ms and (" · " .. event.took_ms .. " ms") or ""
  serial = serial + 1
  table.insert(rows, 1, serial)
  by_id[serial] = {
    command = command,
    pane_id = pane.id,
    pid = pane.pid,
    detail = ("%s · pane %d · %s%s"):format(pane.domain or "local", pane.id, status, elapsed),
  }
  if #rows > limit then
    by_id[table.remove(rows)] = nil
  end
end

local function closed(event)
  if not event.pane then
    return
  end
  for _, row in pairs(by_id) do
    if row.pane_id == event.pane.id then
      row.closed = true
    end
  end
end

local function can_copy(id)
  return by_id[id] ~= nil
end

local function jump(id)
  local row = by_id[id]
  local pane = hollow.term.pane_by_id(row.pane_id)
  if row.closed or not pane or pane.pid ~= row.pid then
    hollow.ui.notify.warn("The original shell is no longer available")
    return
  end
  if pane.is_hidden then
    hollow.term.set_pane_visible(pane.id, true)
  end
  if pcall(hollow.term.focus_pane_by_id, pane.id) then
    hollow.ui.select.close()
  else
    hollow.ui.notify.warn("Could not focus the original pane")
  end
end

local function copy(id)
  if hollow.clipboard.write(by_id[id].command) then
    hollow.ui.select.close()
  else
    hollow.ui.notify.warn("Could not copy the command")
  end
end

local function open()
  if #rows == 0 then
    hollow.ui.notify.info("No completed commands yet. Check shell integration if this stays empty.")
    return
  end
  -- Use a snapshot so a background command cannot move the selection.
  local items = {}
  for i, id in ipairs(rows) do
    items[i] = id
  end
  hollow.ui.select.open({
    prompt = "Command history",
    items = items,
    label = function(id)
      return by_id[id].command
    end,
    detail = function(id)
      local row = by_id[id]
      return row.detail .. (row.closed and " · closed" or "")
    end,
    actions = {
      {
        desc = "go to pane",
        when = function(id)
          return can_copy(id) and not by_id[id].closed
        end,
        fn = jump,
      },
      { key = "<C-y>", desc = "copy command", when = can_copy, fn = copy },
    },
  })
end

function M.setup(opts)
  opts = opts or {}
  local size = opts.limit or 100
  assert(type(size) == "number" and size % 1 == 0 and size >= 1 and size <= 500,
    "command history limit must be an integer from 1 to 500")
  assert(opts.filter == nil or type(opts.filter) == "function", "expected a command history filter")
  limit, filter = size, opts.filter
  if installed then
    M.clear()
    return
  end
  installed = true
  hollow.events.on("term:command_finished", record)
  hollow.events.on("term:pane_closed", closed)
  hollow.events.on("term:pane_exited", closed)
  hollow.action.register("command_history", { desc = "Browse completed shell commands", run = open })
  hollow.action.register("clear_command_history", {
    desc = "Clear command history in this window",
    run = M.clear,
  })
end

return M
