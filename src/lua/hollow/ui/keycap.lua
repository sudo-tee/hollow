-- Readable keycap labels: "<C-r>" -> "Ctrl+r", "<CR>" -> "Enter", "n/<Esc>" -> "n/Esc".
local M = {}

local MODIFIERS = { C = "Ctrl", S = "Shift", A = "Alt", M = "Alt", D = "Super" }
local KEYS = {
  CR = "Enter",
  BS = "Backspace",
  Del = "Delete",
  Up = "↑",
  Down = "↓",
  Left = "←",
  Right = "→",
  equal = "=",
  leader = "Leader",
}

---@param name string Contents of one `<...>` token.
---@return string
local function token(name)
  local parts = {}
  while true do
    local mod, rest = name:match("^([CSAMD])%-(.+)$")
    if not mod then
      break
    end
    parts[#parts + 1], name = MODIFIERS[mod], rest
  end
  parts[#parts + 1] = KEYS[name] or name
  return table.concat(parts, "+")
end

---@param chord string
---@return string
local function single(chord)
  local keymap = _G.hollow.keymap
  local ok, key, mods = pcall(keymap.parse_chord, chord)
  if ok then
    chord = keymap.format_chord(key, mods)
  end
  local inner = chord:match("^<([^<>]+)>$")
  if inner then
    return token(inner)
  end
  local sequence = chord:gsub("<([^<>]+)>", function(name)
    return " " .. token(name) .. " "
  end)
  return KEYS[chord] or (sequence:gsub("%s+", " "):match("^%s*(.-)%s*$"))
end

--- Formats a chord, or alternatives joined by "/", for display.
---@param chord string
---@return string
function M.label(chord)
  chord = tostring(chord or "")
  if chord == "/" or not chord:find("/", 1, true) then
    return single(chord)
  end
  local parts = {}
  for part in chord:gmatch("[^/]+") do
    parts[#parts + 1] = single(part)
  end
  return table.concat(parts, "/")
end

--- Capitalizes a hint description: "rename" -> "Rename".
---@param text string
---@return string
function M.description(text)
  return (tostring(text or ""):gsub("^%l", string.upper))
end

return M
