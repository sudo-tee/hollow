local M = {}

function M.attach(ctx)
  local host_api = ctx.host_api
  local recorded = ctx.recorded

  function host_api.window_is_maximized()
    return false
  end

  function host_api.get_window_width()
    return 1440
  end

  function host_api.get_window_height()
    return 900
  end

  function host_api.copy_selection()
    return nil
  end

  function host_api.clipboard_write(text)
    recorded.clipboard = text
    return true
  end

  function host_api.paste_clipboard()
    return nil
  end

  function host_api.scroll_active(_amount)
    recorded.scroll = { kind = "delta", amount = _amount }
    return nil
  end

  function host_api.scroll_active_page(_amount)
    recorded.scroll = { kind = "page", amount = _amount }
    return nil
  end

  function host_api.scroll_active_top()
    recorded.scroll = { kind = "top" }
    return nil
  end

  function host_api.scroll_active_bottom()
    recorded.scroll = { kind = "bottom" }
    return nil
  end

  function host_api.copy_mode_enter()
    recorded.copy_mode = { kind = "enter" }
    _G.hollow._emit_builtin_event("copy_mode:changed", {
      active = true,
      query = "",
      match_count = 0,
      match_index = nil,
      selecting = false,
      block = false,
    })
    return nil
  end

  function host_api.copy_mode_exit()
    recorded.copy_mode = { kind = "exit" }
    _G.hollow._emit_builtin_event("copy_mode:changed", {
      active = false,
      query = "",
      match_count = 0,
      match_index = nil,
      selecting = false,
      block = false,
    })
    return nil
  end

  function host_api.copy_mode_move(direction, extend)
    recorded.copy_mode = { kind = "move", direction = direction, extend = extend }
    return nil
  end

  function host_api.copy_mode_begin_selection(block)
    recorded.copy_mode = { kind = "begin_selection", block = block == true }
    _G.hollow._emit_builtin_event("copy_mode:changed", {
      active = true,
      query = "",
      match_count = 0,
      match_index = nil,
      selecting = true,
      block = block == true,
    })
    return nil
  end

  function host_api.copy_mode_clear_selection()
    recorded.copy_mode = { kind = "clear_selection" }
    _G.hollow._emit_builtin_event("copy_mode:changed", {
      active = true,
      query = "",
      match_count = 0,
      match_index = nil,
      selecting = false,
      block = false,
    })
    return nil
  end

  function host_api.copy_mode_copy()
    recorded.copy_mode = { kind = "copy" }
    return nil
  end

  function host_api.copy_mode_open_search()
    recorded.copy_mode = { kind = "open_search" }
    _G.hollow._emit_builtin_event("copy_mode:search_requested", {})
    return nil
  end

  function host_api.copy_mode_search_set_query(query)
    recorded.copy_mode = { kind = "search_set_query", query = query }
    _G.hollow._emit_builtin_event("copy_mode:changed", {
      active = true,
      query = query,
      match_count = 0,
      match_index = nil,
      selecting = false,
      block = false,
    })
    return nil
  end

  function host_api.copy_mode_search_next()
    recorded.copy_mode = { kind = "search_next" }
    _G.hollow._emit_builtin_event("copy_mode:changed", {
      active = true,
      query = "",
      match_count = 3,
      match_index = 1,
      selecting = false,
      block = false,
    })
    return nil
  end

  function host_api.copy_mode_search_prev()
    recorded.copy_mode = { kind = "search_prev" }
    _G.hollow._emit_builtin_event("copy_mode:changed", {
      active = true,
      query = "",
      match_count = 3,
      match_index = 3,
      selecting = false,
      block = false,
    })
    return nil
  end

  function host_api.quick_select_start(action)
    recorded.quick_select = action
  end

  function host_api.quick_select_handlers(match_handler, action_handler)
    recorded.quick_select_match_handler = match_handler
    recorded.quick_select_action_handler = action_handler
  end

  function host_api.link_route_handler(handler)
    recorded.link_route_handler = handler
  end
end

return M
