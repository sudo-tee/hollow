local M = {}

function M.invalidate(mark_dirty)
  local hollow = _G.hollow
  local ui = type(hollow) == "table" and hollow.ui
  if type(ui) == "table" then
    local topbar, bottombar = ui.topbar, ui.bottombar
    if type(topbar) == "table" and type(topbar.invalidate) == "function" then
      topbar.invalidate()
    end
    if type(bottombar) == "table" and type(bottombar.invalidate) == "function" then
      bottombar.invalidate()
    end
    if not mark_dirty then
      return
    end
  end

  -- Config and keymaps can change before bar widgets are mounted.
  local ok, state = pcall(function()
    return require("hollow.state").get()
  end)
  if ok and type(state) == "table" and type(state.ui) == "table" then
    state.ui.topbar_cache_dirty = true
    state.ui.bottombar_cache_dirty = true
  end
end

return M
