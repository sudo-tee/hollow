local chrome = require("hollow.ui.chrome")
local palettes = require("hollow.ui.palettes")
local search = require("hollow.ui.search")
local state = require("hollow.state").get()
local text_nodes = require("hollow.ui.text_nodes")
local util = require("hollow.util")

local hollow = _G.hollow
local host_api = state.host_api

local M = {}

palettes.attach(M)
chrome.attach(M)
for key, value in pairs(search) do
  M[key] = value
end
for key, value in pairs(text_nodes) do
  M[key] = value
end

local DIGIT_SHIFT_MAP = {
  ["1"] = "!",
  ["2"] = "@",
  ["3"] = "#",
  ["4"] = "$",
  ["5"] = "%",
  ["6"] = "^",
  ["7"] = "&",
  ["8"] = "*",
  ["9"] = "(",
  ["0"] = ")",
}

local SPECIAL_PRINTABLE_KEYS = {
  space = function()
    return " "
  end,
  minus = function(shifted)
    return shifted and "_" or "-"
  end,
  equal = function(shifted)
    return shifted and "+" or "="
  end,
  bracket_left = function(shifted)
    return shifted and "{" or "["
  end,
  bracket_right = function(shifted)
    return shifted and "}" or "]"
  end,
  backslash = function(shifted)
    return shifted and "|" or "\\"
  end,
  semicolon = function(shifted)
    return shifted and ":" or ";"
  end,
  quote = function(shifted)
    return shifted and '"' or "'"
  end,
  backquote = function(shifted)
    return shifted and "~" or "`"
  end,
  comma = function(shifted)
    return shifted and "<" or ","
  end,
  period = function(shifted)
    return shifted and ">" or "."
  end,
  slash = function(shifted)
    return shifted and "?" or "/"
  end,
}

-- ---------------------------------------------------------------------------
-- Helpers: time, window size
-- ---------------------------------------------------------------------------

---@return integer
function M.epoch_now_ms()
  return math.floor(os.time() * 1000)
end

---@return HollowWindowSizeSnapshot
function M.window_size_snapshot()
  return {
    rows = 0,
    cols = 0,
    width = host_api.get_window_width and host_api.get_window_width() or 0,
    height = host_api.get_window_height and host_api.get_window_height() or 0,
  }
end

-- ---------------------------------------------------------------------------
-- Key input
-- ---------------------------------------------------------------------------

-- Layout text paired with the key being dispatched; nil when unknown.
local key_text

---Set the layout text for the key being dispatched. Returns the previous value.
---@param text string|nil
---@return string|nil
function M.set_key_text(text)
  local previous = key_text
  key_text = type(text) == "string" and text or nil
  return previous
end

---True while dispatching a key the host reported layout text for, even
---empty text (a dead key), so text inputs can consume it.
---@return boolean
function M.has_key_text()
  return key_text ~= nil
end

---Text a key types: the layout's text when the host supplied it (so non-US
---layouts, dead keys and AltGr work), otherwise derived from the US key name.
---@param key any
---@param mods string|nil
---@return string|nil
function M.printable_char_for_key(key, mods)
  if key_text ~= nil then
    return key_text ~= "" and key_text or nil
  end

  local shifted = mods == "<S>"
  if mods ~= nil and mods ~= "" and not shifted then
    return nil
  end

  if type(key) ~= "string" or key == "" then
    return nil
  end

  if #key == 1 then
    return shifted and key:upper() or key
  end

  if key:match("^digit_[0-9]$") then
    local digit = key:sub(-1)
    if not shifted then
      return digit
    end
    return DIGIT_SHIFT_MAP[digit]
  end

  local resolver = SPECIAL_PRINTABLE_KEYS[key]
  return resolver and resolver(shifted) or nil
end

-- ---------------------------------------------------------------------------
-- Widget rendering helpers
-- ---------------------------------------------------------------------------

---@return HollowWidgetCtx
function M.widget_ctx()
  local current_tab = util.safe_call(hollow.term.current_tab, nil)
  local current_pane = util.safe_call(hollow.term.current_pane, nil)

  return {
    term = {
      tab = current_tab,
      pane = current_pane,
      tabs = util.safe_call(hollow.term.tabs, {}),
      workspace = util.safe_call(hollow.term.current_workspace, nil),
      workspaces = util.safe_call(hollow.term.workspaces, {}),
      docks = util.safe_call(hollow.term.docks, {}),
    },
    size = M.window_size_snapshot(),
    time = {
      epoch_ms = M.epoch_now_ms(),
      iso = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    },
  }
end

---@param widget HollowUiWidget|nil
---@return any
function M.render_widget(widget)
  if widget == nil or type(widget.render) ~= "function" then
    return nil
  end

  local ok_ctx, ctx = pcall(M.widget_ctx)
  if not ok_ctx then
    hollow.log("[hollow.ui] render_widget: widget_ctx error: " .. tostring(ctx))
    return nil
  end

  local ok, rendered = pcall(widget.render, ctx)
  if not ok then
    hollow.log("[hollow.ui] render_widget: render error: " .. tostring(rendered))
    return nil
  end

  return rendered
end

return M
