-- REPL input: draft text, UTF-8 aware cursor and command history.
-- The draft survives closing the console; history also survives restarts.
local history_file = require("hollow.ui.widgets.lua_repl.history_file")
local util = require("hollow.util")
local function new(opts)
  opts = opts or {}
  local M = { text = "", cursor = 0 }
  local MAX_HISTORY = 100
  local history, history_index, saved = nil, 1, ""
  local recalled, prefix, filtered_mode
  local preferred_column

  local function continuation_byte(pos)
    local byte = M.text:byte(pos + 1)
    return byte ~= nil and byte >= 128 and byte < 192
  end

  function M.prev(pos)
    pos = math.max(0, pos - 1)
    while pos > 0 and continuation_byte(pos) do
      pos = pos - 1
    end
    return pos
  end

  function M.next(pos)
    pos = math.min(#M.text, pos + 1)
    while pos < #M.text and continuation_byte(pos) do
      pos = pos + 1
    end
    return pos
  end

  function M.set(text, cursor)
    M.text, M.cursor = text, cursor or #text
    preferred_column = nil
  end

  function M.clear()
    M.set("", 0)
  end

  function M.insert(text)
    text = text:gsub("\r\n?", "\n")
    local before, after = M.text:sub(1, M.cursor), M.text:sub(M.cursor + 1)
    M.set(before .. text .. after, M.cursor + #text)
  end

  function M.left()
    M.set(M.text, M.prev(M.cursor))
  end

  function M.right()
    M.set(M.text, M.next(M.cursor))
  end

  function M.line_start()
    M.set(M.text, #(M.text:sub(1, M.cursor):match(".*\n") or ""))
  end

  function M.line_end()
    M.set(M.text, (M.text:find("\n", M.cursor + 1, true) or (#M.text + 1)) - 1)
  end

  function M.backspace()
    local pos = M.prev(M.cursor)
    M.set(M.text:sub(1, pos) .. M.text:sub(M.cursor + 1), pos)
  end

  function M.delete()
    M.set(M.text:sub(1, M.cursor) .. M.text:sub(M.next(M.cursor) + 1), M.cursor)
  end

  -- Draft lines with the byte offset where each one starts.
  function M.lines()
    local lines, offset = {}, 0
    for line in (M.text .. "\n"):gmatch("(.-)\n") do
      table.insert(lines, { text = line, offset = offset })
      offset = offset + #line + 1
    end
    return lines
  end

  -- Keep the original column when moving across a shorter line.
  function M.move_vertical(delta)
    local lines = M.lines()
    for index, line in ipairs(lines) do
      if M.cursor <= line.offset + #line.text then
        local target = lines[index + delta]
        if not target then
          return false
        end
        preferred_column = preferred_column
          or util.display_width(line.text:sub(1, M.cursor - line.offset))
        local cursor, column = target.offset, 0
        for _, cluster in ipairs(util.text_graphemes(target.text)) do
          column = column + cluster.width
          if column > preferred_column then
            break
          end
          cursor = cursor + #cluster.text
        end
        M.cursor = cursor
        return true
      end
    end
    return false
  end

  -- Starts history browsing from the current draft. Loads saved history the
  -- first time the console opens.
  function M.start_history()
    if not history then
      history = opts.memory_only and {} or history_file.load(opts.history_name)
      while #history > MAX_HISTORY do
        table.remove(history, 1)
      end
    end
    history_index, saved = #history + 1, M.text
    recalled, prefix, filtered_mode = nil, nil, nil
    preferred_column = nil
  end

  function M.recall(delta, filtered)
    if not history then
      M.start_history()
    end
    if recalled ~= M.text or filtered_mode ~= filtered then
      history_index = #history + 1
      saved = M.text
      prefix = filtered and M.text or ""
    end
    filtered_mode = filtered
    local index = history_index + delta
    while index >= 1 and index <= #history do
      if history[index]:sub(1, #prefix) == prefix then
        break
      end
      index = index + delta
    end
    if index < 1 then
      recalled = M.text
      return
    end
    local next_index = math.min(#history + 1, index)
    if next_index ~= history_index then
      history_index = next_index
      M.set(history[history_index] or saved)
    end
    recalled = M.text
  end

  -- Records the submitted draft and clears it.
  function M.commit()
    if history[#history] ~= M.text then
      table.insert(history, M.text)
      if #history > MAX_HISTORY then
        table.remove(history, 1)
      end
      if not opts.memory_only then
        history_file.save(history, opts.history_name)
      end
    end
    M.clear()
    history_index, saved = #history + 1, ""
    recalled, prefix, filtered_mode = nil, nil, nil
  end

  return M
end

local M = new()
M.new = new
return M
