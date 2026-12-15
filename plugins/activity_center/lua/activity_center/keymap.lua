local hollow = require("hollow")
local ui = hollow.ui
local kit = ui.kit
local util = hollow.util

local M = {}

function M.build(session)
  local copy_keys = ui.keys({
    ["y|<C-c>"] = session.copy,
  })

  local navigation_keys = {
    ["arrow_down|<C-j>"] = function()
      session.list.nav.index = util.cycle_index(session.list.nav.index, 1, #session.rows)
    end,
    ["arrow_up|<C-k>"] = function()
      session.list.nav.index = util.cycle_index(session.list.nav.index, -1, #session.rows)
    end,
    tab = function()
      session.set_view(session.view == "inbox" and "history" or "inbox")
    end,
    enter = function()
      session.activate(session.list.nav.index)
    end,
    ["<C-d>"] = function()
      hollow.activity.dismiss_all()
      session.refresh()
    end,
  }

  local search_keys = ui.keys(session.filter, session.list.nav, navigation_keys, {
    ["escape|<C-[>"] = session.close_search,
    backspace = function()
      if session.filter.value == "" then
        session.close_search()
      else
        session.filter.handlers.backspace()
      end
    end,
    ["<C-c>"] = session.copy,
  })

  local main_keys = ui.keys(session.list.nav, navigation_keys, {
    ["escape|<C-[>"] = function()
      session.modal.close()
    end,
    j = navigation_keys["arrow_down|<C-j>"],
    k = navigation_keys["arrow_up|<C-k>"],
    h = function()
      session.set_view("history")
    end,
    i = function()
      session.set_view("inbox")
    end,
    ["r|t"] = function()
      session.toggle_category("tasks")
    end,
    c = function()
      session.toggle_category("commands")
    end,
    space = function()
      local entry = session.rows[session.list.nav.index]
      if entry and entry.header_category then
        session.toggle_category(entry.header_category)
      end
    end,
    d = session.dismiss,
    v = session.inspect,
    y = session.copy,
    ["<C-c>"] = session.copy,
  })

  return function(key, mods)
    if not session.details then
      session.reveal_start = false
      session.copy_feedback = nil
      if session.searching then
        return search_keys(key, mods)
      end
      if kit.printable_char(key, mods) == "/" then
        session.searching = true
        return true
      end
      return main_keys(key, mods)
    end
    if key == "escape" then
      session.details = nil
      session.copy_feedback = nil
      return true
    end
    if copy_keys(key, mods) ~= false then
      return true
    end
    return session.detail_view.keys(key, mods)
  end
end

return M
