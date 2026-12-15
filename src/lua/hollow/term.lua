local input = require("hollow.term.input")
local panes = require("hollow.term.panes")
local run = require("hollow.term.run")
local sessions = require("hollow.term.sessions")
local snapshots = require("hollow.term.snapshots")
local tags = require("hollow.term.tags")

local M = {}

local function register_workspace_and_tab_ops(ctx)
  local hollow = ctx.hollow
  local host_api = ctx.host_api
  local term = hollow.term

  function term.set_workspace_name(name, workspace_id)
    if type(name) ~= "string" then
      error("hollow.term.set_workspace_name(name) expects a string")
    end
    if workspace_id ~= nil and type(workspace_id) ~= "number" then
      error("hollow.term.set_workspace_name(name, workspace_id) expects a number or nil")
    end
    host_api.set_workspace_name(name, workspace_id)
  end

  function term.set_workspace_default_cwd(cwd)
    if type(cwd) ~= "string" then
      error("hollow.term.set_workspace_default_cwd(cwd) expects a string")
    end
    host_api.set_workspace_default_cwd(cwd)
  end

  function term.new_workspace(opts)
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.new_workspace(opts) expects a table or nil")
    end
    if opts ~= nil and opts.cwd ~= nil and type(opts.cwd) ~= "string" then
      error("hollow.term.new_workspace(opts) expects opts.cwd to be a string")
    end
    if opts ~= nil and opts.domain ~= nil and type(opts.domain) ~= "string" then
      error("hollow.term.new_workspace(opts) expects opts.domain to be a string")
    end
    if opts ~= nil and opts.command ~= nil and type(opts.command) ~= "string" then
      error("hollow.term.new_workspace(opts) expects opts.command to be a string")
    end
    if opts ~= nil and opts.name ~= nil and type(opts.name) ~= "string" then
      error("hollow.term.new_workspace(opts) expects opts.name to be a string")
    end
    if opts ~= nil and opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
      error("hollow.term.new_workspace(opts) expects opts.on_complete to be a function")
    end
    host_api.new_workspace(opts)
  end

  function term.close_workspace(id)
    if id ~= nil and type(id) ~= "number" then
      error("hollow.term.close_workspace(id) expects a number or nil")
    end
    host_api.close_workspace(id)
  end

  function term.next_workspace()
    host_api.next_workspace()
  end

  function term.prev_workspace()
    host_api.prev_workspace()
  end

  function term.switch_workspace(index)
    if type(index) ~= "number" then
      error("hollow.term.switch_workspace(index) expects a number")
    end
    host_api.switch_workspace(index - 1)
  end

  function term.move_tab_to_workspace(tab_id, workspace_index)
    if type(tab_id) ~= "number" then
      error(
        "hollow.term.move_tab_to_workspace(tab_id, workspace_index) expects tab_id to be a number"
      )
    end
    if type(workspace_index) ~= "number" then
      error(
        "hollow.term.move_tab_to_workspace(tab_id, workspace_index) expects workspace_index to be a number"
      )
    end
    return host_api.move_tab_to_workspace(tab_id, workspace_index - 1)
  end

  function term.move_pane_to_workspace(pane_id, workspace_index)
    if type(pane_id) ~= "number" then
      error(
        "hollow.term.move_pane_to_workspace(pane_id, workspace_index) expects pane_id to be a number"
      )
    end
    if type(workspace_index) ~= "number" then
      error(
        "hollow.term.move_pane_to_workspace(pane_id, workspace_index) expects workspace_index to be a number"
      )
    end
    return host_api.move_pane_to_workspace(pane_id, workspace_index - 1)
  end

  function term.new_tab(opts)
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.new_tab(opts) expects a table or nil")
    end
    if opts ~= nil and opts.cwd ~= nil and type(opts.cwd) ~= "string" then
      error("hollow.term.new_tab(opts) expects opts.cwd to be a string")
    end
    if opts ~= nil and opts.domain ~= nil and type(opts.domain) ~= "string" then
      error("hollow.term.new_tab(opts) expects opts.domain to be a string")
    end
    if opts ~= nil and opts.command ~= nil and type(opts.command) ~= "string" then
      error("hollow.term.new_tab(opts) expects opts.command to be a string")
    end
    if opts ~= nil and opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
      error("hollow.term.new_tab(opts) expects opts.on_complete to be a function")
    end
    host_api.new_tab(opts)
    return nil
  end

  function term.focus_tab(id)
    if type(id) ~= "number" then
      error("hollow.term.focus_tab(id) expects a tab id")
    end
    if not host_api.switch_tab_by_id(id) then
      error("unknown tab id: " .. tostring(id))
    end
  end

  function term.focus_tab_by_index(index)
    if type(index) ~= "number" then
      error("hollow.term.focus_tab_by_index(index) expects a tab index")
    end
    host_api.switch_tab(index)
  end

  function term.close_tab(id)
    if type(id) ~= "number" then
      error("hollow.term.close_tab(id) expects a tab id")
    end
    if not host_api.close_tab_by_id(id) then
      error("unknown tab id: " .. tostring(id))
    end
  end

  function term.next_tab()
    host_api.next_tab()
  end

  function term.prev_tab()
    host_api.prev_tab()
  end

  function term.set_title(title, tab_id)
    if type(title) ~= "string" then
      error("hollow.term.set_title(title) expects a string")
    end
    local pane_id = nil
    if tab_id ~= nil then
      local tab = term.tab_by_id(tab_id)
      pane_id = tab and tab.pane and tab.pane.id or nil
    else
      pane_id = host_api.current_pane_id and host_api.current_pane_id() or nil
    end
    local previous = pane_id ~= nil and snapshots.pane_snapshot(ctx, pane_id) or nil
    if tab_id ~= nil then
      if not host_api.set_tab_title_by_id(tab_id, title) then
        error("unknown tab id: " .. tostring(tab_id))
      end
    else
      host_api.set_tab_title(title)
    end

    if previous ~= nil and previous.title ~= title then
      hollow._emit_builtin_event("term:title_changed", {
        pane_id = previous.id,
        old_title = previous.title,
        new_title = title,
      })
    end
  end

  function term.reload_config()
    if not host_api.reload_config() then
      error("hollow.term.reload_config() failed")
    end
  end

  function term.set_theme(name)
    if type(name) ~= "string" then
      error("hollow.term.set_theme(name) expects a string")
    end
    hollow.config.set({ theme = name })
  end
end

function M.setup(hollow, host_api)
  local ctx = {
    hollow = hollow,
    host_api = host_api,
    pane_tags = {},
    command_states = {},
    pending_runs = {},
    now_ms = function()
      local value = host_api.now_ms and host_api.now_ms() or 0
      return type(value) == "number" and value or 0
    end,
  }

  local snapshot_helpers = snapshots.setup(ctx)
  tags.setup(ctx)
  sessions.setup(ctx)
  panes.setup(ctx)
  input.setup(ctx)
  local run_helpers = run.setup(ctx)
  register_workspace_and_tab_ops(ctx)

  return {
    domain_snapshot = snapshot_helpers.domain_snapshot,
    pane_snapshot = snapshot_helpers.pane_snapshot,
    workspace_snapshot = snapshot_helpers.workspace_snapshot,
    tab_snapshot = snapshot_helpers.tab_snapshot,
    command_started = run_helpers.command_started,
    command_finished = run_helpers.command_finished,
    prompt_ready = run_helpers.prompt_ready,
    clear_running_command = run_helpers.clear_running_command,
    forget_pane = run_helpers.forget_pane,
  }
end

return M
