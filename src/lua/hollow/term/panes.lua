local snapshots = require("hollow.term.snapshots")
local tags = require("hollow.term.tags")

local M = {}

local SPLIT_PANE_FIELDS = {
  ratio = "number",
  domain = "string",
  cwd = "string",
  command_mode = "string",
  edge = "string",
  dock = "string",
  close_on_exit = "boolean",
  floating = "boolean",
  fullscreen = "boolean",
  x = "number",
  y = "number",
  width = "number",
  height = "number",
  command = "string",
}

local function check_pane_id(pane_id, name)
  if
    type(pane_id) ~= "number"
    or pane_id ~= pane_id
    or pane_id < 1
    or pane_id > 9007199254740991
    or pane_id % 1 ~= 0
  then
    error(("hollow.term.%s expects a positive integer pane id"):format(name))
  end
end

function M.setup(ctx)
  local hollow = ctx.hollow
  local host_api = ctx.host_api
  local term = hollow.term

  function term.get_pane_text(pane_id)
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.get_pane_text(pane_id) expects a number or nil")
    end
    local target = pane_id
    if target == nil then
      target = host_api.current_pane_id and host_api.current_pane_id() or nil
    end
    if target == nil or not host_api.get_pane_text then
      return ""
    end
    return host_api.get_pane_text(target)
  end

  function term.split_pane(direction, opts)
    if type(direction) == "table" then
      opts, direction = direction, direction.direction
    end

    if direction ~= nil and type(direction) ~= "string" then
      error("hollow.term.split_pane: direction must be a string")
    end
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.split_pane: opts must be a table")
    end

    local payload = { direction = direction }

    if opts ~= nil then
      for field, expected in pairs(SPLIT_PANE_FIELDS) do
        if opts[field] ~= nil and type(opts[field]) ~= expected then
          error(("hollow.term.split_pane: opts.%s must be a %s"):format(field, expected))
        end
        payload[field] = opts[field]
      end
      if opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
        error("hollow.term.split_pane: opts.on_complete must be a function")
      end
      if opts.edge ~= nil then
        assert(
          opts.edge == "left" or opts.edge == "right" or opts.edge == "top" or opts.edge == "bottom",
          "hollow.term.split_pane: invalid opts.edge"
        )
        assert(
          opts.floating ~= true,
          "hollow.term.split_pane: edge and floating are mutually exclusive"
        )
      end
      if opts.dock ~= nil then
        assert(
          opts.dock == "global" or opts.dock == "workspace",
          'hollow.term.split_pane: opts.dock must be "global" or "workspace"'
        )
        assert(opts.edge ~= nil, "hollow.term.split_pane: opts.dock requires opts.edge")
      end
      payload.on_complete = opts.on_complete
      local pane_tags = opts.tags
      if opts.tag ~= nil then
        if pane_tags ~= nil then
          error("hollow.term.split_pane: use opts.tag or opts.tags, not both")
        end
        pane_tags = { opts.tag }
      end
      if pane_tags ~= nil then
        if type(pane_tags) ~= "table" then
          error("hollow.term.split_pane: opts.tags must be a table of strings")
        end
        for _, tag in ipairs(pane_tags) do
          tags.normalize_tag(tag, "hollow.term.split_pane(opts.tags)")
        end
        -- Tag before the caller's callback so it can already find the pane by tag.
        local on_complete = opts.on_complete
        payload.on_complete = function(result)
          if
            type(result) == "table"
            and result.success
            and host_api.pane_exists(result.pane_id)
          then
            tags.set_pane_tags(ctx, pane_tags, result.pane_id)
          end
          if on_complete then
            return on_complete(result)
          end
        end
      end
    end

    host_api.split_pane(payload)
  end

  function term.set_pane_foreground_process(pane_id, process)
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error(
        "hollow.term.set_pane_foreground_process(pane_id, process) expects pane_id to be a number or nil"
      )
    end
    if process ~= nil and type(process) ~= "string" then
      error(
        "hollow.term.set_pane_foreground_process(pane_id, process) expects process to be a string or nil"
      )
    end

    local target = tags.resolve_pane_id(
      ctx,
      pane_id,
      "hollow.term.set_pane_foreground_process(pane_id, process)"
    )
    local previous = snapshots.pane_snapshot(ctx, target)
    local old_process = previous and previous.foreground_process or ""
    local new_process = process or ""

    host_api.set_pane_foreground_process(target, process)

    if old_process ~= new_process then
      hollow._emit_builtin_event("term:foreground_process_changed", {
        pane_id = target,
        old_process = old_process,
        new_process = new_process,
      })
    end
  end

  function term.toggle_pane_maximized(pane_id, opts)
    if pane_id ~= nil and type(pane_id) == "table" then
      opts = pane_id
      pane_id = nil
    end
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.toggle_pane_maximized(pane_id?, opts?) expects pane_id to be a number")
    end
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.toggle_pane_maximized(pane_id?, opts?) expects opts to be a table")
    end
    local show_background = opts ~= nil and opts.show_background == true or false
    host_api.toggle_pane_maximized(pane_id, show_background)
  end

  --- Hide a pane while keeping its PTY and process running. Cannot hide the last visible pane.
  function term.set_pane_visible(pane_id, visible)
    if
      type(pane_id) ~= "number"
      or pane_id ~= pane_id
      or pane_id < 1
      or pane_id > 9007199254740991
      or pane_id % 1 ~= 0
      or type(visible) ~= "boolean"
    then
      error(
        "hollow.term.set_pane_visible(pane_id, visible) expects a positive integer pane id and a boolean"
      )
    end
    host_api.set_pane_visible(pane_id, visible)
  end

  --- Minimize a floating pane's frame to a pill, or restore it.
  function term.set_pane_minimized(pane_id, minimized)
    check_pane_id(pane_id, "set_pane_minimized(pane_id, minimized)")
    if type(minimized) ~= "boolean" then
      error("hollow.term.set_pane_minimized: minimized must be a boolean")
    end
    host_api.set_pane_minimized(pane_id, minimized)
  end

  --- Queue a move into another tab in the same workspace, without restarting the pane.
  function term.move_pane_to_tab(pane_id, tab_id, opts)
    check_pane_id(pane_id, "move_pane_to_tab(pane_id, tab_id, opts)")
    check_pane_id(tab_id, "move_pane_to_tab: tab_id")
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.move_pane_to_tab: opts must be a table")
    end
    opts = opts or {}
    local direction = opts.direction == nil and "vertical" or opts.direction
    local ratio = opts.ratio == nil and 0.5 or opts.ratio
    if direction ~= "vertical" and direction ~= "horizontal" then
      error("hollow.term.move_pane_to_tab: direction must be vertical or horizontal")
    end
    if type(ratio) ~= "number" or not (ratio > 0 and ratio < 1) then
      error("hollow.term.move_pane_to_tab: ratio must be in (0, 1)")
    end
    return host_api.move_pane_to_tab(pane_id, tab_id, direction, ratio)
  end

  --- Move a pane into a window-edge dock that stays visible across tab switches.
  --- opts.edge is required; opts.scope is "global" (default) or "workspace";
  --- opts.ratio is the dock's share of the window (default 0.3).
  function term.dock_pane(pane_id, opts)
    check_pane_id(pane_id, "dock_pane(pane_id, opts)")
    if type(opts) ~= "table" then
      error("hollow.term.dock_pane(pane_id, opts) expects an opts table")
    end
    local edge, scope, ratio = opts.edge, opts.scope or "global", opts.ratio or 0.3
    if edge ~= "left" and edge ~= "right" and edge ~= "top" and edge ~= "bottom" then
      error("hollow.term.dock_pane: opts.edge must be left, right, top, or bottom")
    end
    if scope ~= "global" and scope ~= "workspace" then
      error('hollow.term.dock_pane: opts.scope must be "global" or "workspace"')
    end
    if type(ratio) ~= "number" or ratio <= 0 or ratio >= 1 then
      error("hollow.term.dock_pane: opts.ratio must be in (0, 1)")
    end
    host_api.dock_pane(pane_id, edge, scope, ratio)
  end

  --- Return a docked pane to the active tab as an edge split of the same size.
  function term.undock_pane(pane_id)
    check_pane_id(pane_id, "undock_pane(pane_id)")
    host_api.undock_pane(pane_id)
  end

  function term.set_pane_floating(pane_id, floating)
    if pane_id ~= nil and type(pane_id) == "table" then
      floating = pane_id.floating
      pane_id = pane_id.pane_id or pane_id.id
    end
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.set_pane_floating(pane_id, floating) expects pane_id to be a number")
    end
    if floating ~= nil and type(floating) ~= "boolean" then
      error("hollow.term.set_pane_floating(pane_id, floating) expects floating to be a boolean")
    end
    host_api.set_pane_floating(pane_id, floating ~= false)
  end

  function term.set_floating_pane_bounds(pane_id, opts)
    if type(pane_id) ~= "number" then
      error("hollow.term.set_floating_pane_bounds(pane_id, opts) expects pane_id to be a number")
    end
    if type(opts) ~= "table" then
      error("hollow.term.set_floating_pane_bounds(pane_id, opts) expects opts to be a table")
    end
    host_api.set_floating_pane_bounds(pane_id, opts.x, opts.y, opts.width, opts.height)
  end

  function term.move_pane(direction_or_opts, opts)
    local pane_id = nil
    local amount = nil
    local direction

    if type(direction_or_opts) == "table" then
      pane_id = direction_or_opts.pane_id or direction_or_opts.id
      direction = direction_or_opts.direction
      amount = direction_or_opts.amount
    else
      direction = direction_or_opts
      if opts ~= nil then
        if type(opts) ~= "table" then
          error("hollow.term.move_pane(direction, opts) expects opts to be a table")
        end
        pane_id = opts.pane_id or opts.id
        amount = opts.amount
      end
    end

    if type(direction) ~= "string" then
      error("hollow.term.move_pane(...) expects a direction string")
    end
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.move_pane(...) expects pane_id to be a number")
    end
    if amount ~= nil and type(amount) ~= "number" then
      error("hollow.term.move_pane(...) expects amount to be a number")
    end

    host_api.move_pane(pane_id, direction, amount or 0.08)
  end

  function term.close_pane(pane_id)
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.close_pane(pane_id?) expects pane_id to be a number")
    end
    if pane_id ~= nil and host_api.close_pane_by_id ~= nil then
      if not host_api.close_pane_by_id(pane_id) then
        error("unknown pane id: " .. tostring(pane_id))
      end
      return
    end
    host_api.close_pane()
  end

  function term.respawn_pane(pane_id)
    if pane_id ~= nil and type(pane_id) ~= "number" then
      error("hollow.term.respawn_pane(pane_id?) expects pane_id to be a number")
    end
    if host_api.respawn_pane == nil then
      return false, "unavailable"
    end
    return host_api.respawn_pane(pane_id)
  end

  function term.focus_pane(direction)
    if type(direction) ~= "string" then
      error("hollow.term.focus_pane(direction) expects a direction string")
    end
    host_api.focus_pane(direction)
  end

  function term.focus_pane_by_id(pane_id)
    if type(pane_id) ~= "number" then
      error("hollow.term.focus_pane_by_id(pane_id) expects a pane id")
    end
    if host_api.focus_pane_by_id == nil or not host_api.focus_pane_by_id(pane_id) then
      error("unknown pane id: " .. tostring(pane_id))
    end
  end

  function term.resize_pane(axis_or_direction, delta)
    if type(axis_or_direction) ~= "string" then
      error("hollow.term.resize_pane(axis_or_direction, delta) expects a string axis or direction")
    end
    if type(delta) ~= "number" then
      error("hollow.term.resize_pane(axis_or_direction, delta) expects a number delta")
    end

    local axis = axis_or_direction
    if axis_or_direction == "left" or axis_or_direction == "right" then
      axis = "horizontal"
    elseif axis_or_direction == "up" or axis_or_direction == "down" then
      axis = "vertical"
    end

    host_api.resize_pane(axis, delta)
  end
end

return M
