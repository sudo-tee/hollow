local M = {}

-- Retain IDs and labels only. A pane can disappear between deferred reads.
local function targets(hollow)
  local panes, seen = {}, {}
  local function add(pane, location)
    if pane.kind == "terminal" and not seen[pane.id] then
      seen[pane.id] = true
      panes[#panes + 1] = { id = pane.id, location = location }
    end
  end
  for _, ws in ipairs(hollow.term.mux_tree()) do
    local name = ws.name ~= "" and ws.name or ("Workspace " .. ws.index)
    for _, tab in ipairs(ws.tabs) do
      for _, pane in ipairs(tab.panes) do
        add(pane, name .. " / Tab " .. tab.index)
      end
    end
    for _, pane in ipairs(ws.docks) do
      add(pane, name .. " / Dock")
    end
  end
  for _, pane in ipairs(hollow.term.docks()) do
    if pane.dock and pane.dock.scope == "global" then
      add(pane, "Global dock")
    end
  end
  return panes
end

local function preview(text, needle)
  local start = text:lower():find(needle, 1, true)
  if not start then
    return nil
  end
  -- Keep the match in view without splitting a UTF-8 character at either edge.
  local left, right = math.max(1, start - 48), math.min(#text, start + 128)
  while left < start and text:byte(left) >= 128 and text:byte(left) < 192 do
    left = left + 1
  end
  while right < #text and text:byte(right + 1) >= 128 and text:byte(right + 1) < 192 do
    right = right - 1
  end
  local line = text:sub(left, start - 1):match("[^\n]*$") .. text:sub(start, right):match("^[^\n]*")
  return (line:gsub("%c", " "))
end

local function jump(hollow, id, query)
  local pane = hollow.term.pane_by_id(id)
  if not pane then
    hollow.ui.notify.warn("That pane has closed")
    return
  end
  if pane.is_hidden then
    hollow.term.set_pane_visible(id, true)
  end
  if not pcall(hollow.term.focus_pane_by_id, id) then
    hollow.ui.notify.warn("Could not focus that pane")
    return
  end
  -- Focus is queued by the host. Never send a query to the old pane.
  local attempts = 0
  local function open_find()
    local current = hollow.term.current_pane()
    if current and current.id == id then
      hollow.ui.find.open({ query = query })
    elseif attempts < 10 then
      attempts = attempts + 1
      hollow.defer(open_find, 20)
    else
      hollow.ui.notify.warn("The selected pane did not receive focus")
    end
  end
  hollow.defer(open_find, 1)
end

local function search(hollow, query)
  if not query or query == "" then
    return
  end
  if #query > 8192 or query:find("[%z\r\n]") then
    hollow.ui.notify.warn("Enter a single line of up to 8192 bytes")
    return
  end
  local panes, needle = targets(hollow), query:lower()
  local rows, next_index, cancelled = {}, 1, false
  local progress = { location = "Searching pane screens…" }
  local function scan()
    if cancelled then
      return
    end
    for i = next_index, math.min(next_index + 1, #panes) do
      local pane = panes[i]
      local line = preview(hollow.term.get_pane_text(pane.id), needle)
      if line then
        rows[#rows + 1] = {
          id = pane.id,
          location = pane.location .. " / Pane " .. pane.id,
          detail = line,
        }
      end
      next_index = i + 1
    end
    if next_index <= #panes then
      hollow.defer(scan, 1)
    end
  end

  hollow.ui.select.open({
    prompt = "Matching pane screens",
    on_mount = function()
      hollow.defer(scan, 1)
    end,
    on_unmount = function()
      cancelled = true
    end,
    items = function()
      if next_index <= #panes and #rows == 0 then
        return { progress }
      end
      return rows
    end,
    label = function(item)
      return item.location
    end,
    detail = function(item)
      return item.detail or ""
    end,
    actions = {
      {
        desc = "open in Find",
        when = function(item)
          return item ~= nil and item.id ~= nil
        end,
        fn = function(item)
          hollow.ui.select.close()
          jump(hollow, item.id, query)
        end,
      },
    },
  })
end

function M.open(hollow)
  hollow.ui.input.open({
    prompt = "Search pane screens across workspaces",
    confirm_label = "Search",
    on_confirm = function(query)
      search(hollow, query)
    end,
  })
end

return M
