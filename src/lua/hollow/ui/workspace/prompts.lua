local hollow = _G.hollow
local ui = hollow.ui
local trim_string = require("hollow.util").trim
local M = {}

-- The optional hooks let a picker maintain its own discovery history.
function M.open_create_input(opts, open)
  opts = opts or {}
  local input_opts = hollow.util.clone_value(opts)
  input_opts.domain = nil
  input_opts.prompt = opts.prompt or "New workspace name"
  input_opts.placeholder = opts.placeholder or "Workspace name"
  input_opts.confirm_label = opts.confirm_label or "Create"
  input_opts.on_confirm = function(value)
    local name = trim_string(value)
    if name == "" then
      ui.kit.notify_warn("Workspace name cannot be empty", 1400)
      return
    end
    local item = { name = name, cwd = "", domain = opts.domain }
    if open then
      open(item)
    else
      hollow.term.new_workspace(item)
    end
    if type(opts.on_confirm) == "function" then
      opts.on_confirm(name)
    end
  end
  ui.input.open(input_opts)
end

function M.open_rename_input(workspace, opts, renamed)
  opts = opts or {}
  local requested = workspace or hollow.term.current_workspace()
  local id = type(requested) == "table" and (requested.workspace_id or requested.id) or nil
  local target = type(id) == "number"
      and requested.is_open ~= false
      and hollow.term.workspace_by_id(id)
    or nil
  if target == nil then
    ui.kit.notify_warn("Only open workspaces can be renamed", 1400)
    return
  end
  local target_name = trim_string(target.name)
  if target_name == "" then
    return
  end
  local input_opts = hollow.util.clone_value(opts)
  input_opts.prompt = opts.prompt or "Rename workspace"
  input_opts.default = target_name
  input_opts.placeholder = opts.placeholder or "Workspace name"
  input_opts.confirm_label = opts.confirm_label or "Rename"
  input_opts.on_confirm = function(value)
    local live = hollow.term.workspace_by_id(target.id)
    if live == nil then
      ui.kit.notify_warn("Workspace is no longer open", 1400)
      return
    end
    local name = trim_string(value)
    if name == "" then
      ui.kit.notify_warn("Workspace name cannot be empty", 1400)
      return
    end
    hollow.term.set_workspace_name(name, target.id)
    if renamed then
      renamed(name, requested, live)
    end
    if type(opts.on_confirm) == "function" then
      opts.on_confirm(name, requested)
    end
  end
  ui.input.open(input_opts)
end

function M.close_workspace(workspace)
  local target = workspace or hollow.term.current_workspace()
  if type(target) ~= "table" or target.is_open == false then
    return
  end
  hollow.term.close_workspace(target.workspace_id or target.id)
end

return M
