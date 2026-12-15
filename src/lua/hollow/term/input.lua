local tags = require("hollow.term.tags")

local M = {}

local MODS_SHIFT = 0x01
local MODS_CTRL = 0x02
local MODS_ALT = 0x04
local MODS_SUPER = 0x08

local KEY_ALIASES = {
  left = "arrow_left",
  right = "arrow_right",
  up = "arrow_up",
  down = "arrow_down",
  esc = "escape",
  cr = "enter",
  ["return"] = "enter",
  bs = "backspace",
  tab = "tab",
  space = "space",
  pageup = "page_up",
  pgup = "page_up",
  pagedown = "page_down",
  pgdn = "page_down",
  pgdown = "page_down",
  home = "home",
  ["end"] = "end",
  insert = "insert",
  ins = "insert",
  delete = "delete",
  del = "delete",
}

local function normalize_key_name(key)
  if key == " " then
    return "space"
  end
  local lower = key:lower()
  return KEY_ALIASES[lower] or lower
end

local function modifier_mask(token)
  local lower = token:lower()
  if lower == "ctrl" or lower == "c" then
    return MODS_CTRL
  end
  if lower == "alt" or lower == "a" or lower == "m" or lower == "meta" then
    return MODS_ALT
  end
  if lower == "shift" or lower == "s" then
    return MODS_SHIFT
  end
  if lower == "super" or lower == "d" or lower == "cmd" or lower == "w" then
    return MODS_SUPER
  end
  return 0
end

function M.setup(ctx)
  local host_api = ctx.host_api
  local term = ctx.hollow.term

  function term.send_key(combo, pane_id)
    if type(combo) ~= "string" then
      error("hollow.term.send_key(combo, pane_id?) expects a string combo")
    end

    local mods = 0
    local key

    if combo:sub(1, 1) == "<" and combo:sub(-1, -1) == ">" then
      local inner = combo:sub(2, -2)
      local parts = {}
      for part in inner:gmatch("[^-]+") do
        table.insert(parts, part)
      end
      if #parts == 0 then
        error("empty key chord")
      end
      key = normalize_key_name(table.remove(parts))
      for _, mod in ipairs(parts) do
        mods = mods + modifier_mask(mod)
      end
    else
      key = normalize_key_name(combo)
    end

    if pane_id ~= nil then
      if not host_api.send_key_to_pane(pane_id, key, mods) then
        error("failed to send key: " .. tostring(combo))
      end
      return
    end
    if not host_api.send_key_to_pane(host_api.get_current_pane_id(), key, mods) then
      error("failed to send key: " .. tostring(combo))
    end
  end

  function term.send_text(text, pane_id)
    if type(text) ~= "string" then
      error("hollow.term.send_text(text) expects a string")
    end
    local target = pane_id or (host_api.current_pane_id and host_api.current_pane_id())
    local content = target and host_api.get_pane_content and host_api.get_pane_content(target)
    if content and content.kind == "lua" then
      if not require("hollow.ui.widgets.pane")._send_input(target, text) then
        error("Lua pane is not ready: " .. tostring(target))
      end
      return
    end
    if pane_id ~= nil then
      if not host_api.send_text_to_pane(pane_id, text) then
        error("unknown pane id: " .. tostring(pane_id))
      end
      return
    end
    host_api.send_text(text)
  end

  function term.bell(pane_id)
    local target = tags.resolve_pane_id(ctx, pane_id, "hollow.term.bell(pane_id?)")
    if not host_api.bell_pane(target) then
      error("unknown pane id: " .. tostring(target))
    end
  end

  function term.scroll(where)
    if type(where) ~= "string" then
      error("hollow.term.scroll(where) expects a string")
    end
    if where == "top" then
      host_api.scroll_active_top()
      return
    end
    if where == "bottom" then
      host_api.scroll_active_bottom()
      return
    end
    if where == "page-up" then
      host_api.scroll_active_page(-1)
      return
    end
    if where == "page-down" then
      host_api.scroll_active_page(1)
      return
    end
    error("unknown scroll target: " .. tostring(where))
  end
end

return M
