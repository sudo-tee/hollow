local hollow = require("hollow")
local M = {}
local api = {}
local provider
local pending = {}
local warned = false

local function warn_unavailable()
  if not warned then
    warned = true
    hollow.log("hollow.ui.workspace: workspace_switcher plugin is unavailable")
  end
end

function api.configure(opts)
  if provider then
    return provider.configure(opts)
  elseif pending then
    pending[#pending + 1] = opts or {}
  else
    warn_unavailable()
  end
end

local methods = {
  "clear_cache",
  "known_workspaces",
  "items",
  "create",
  "rename",
  "close",
  "open",
  "open_switcher",
  "topbar_button",
}
for _, name in ipairs(methods) do
  api[name] = function(...)
    if provider then
      return provider[name](...)
    end
    warn_unavailable()
  end
end
api.switcher = api.open_switcher
hollow.ui.workspace = api

function api.register(provider_api, opts)
  assert(type(provider_api) == "table", "expected a workspace picker provider")
  assert(type(provider_api.configure) == "function", "workspace picker provider needs configure")
  for _, name in ipairs(methods) do
    assert(type(provider_api[name]) == "function", "workspace picker provider needs " .. name)
  end
  for _, config in ipairs(pending or {}) do
    provider_api.configure(config)
  end
  if opts then
    provider_api.configure(opts)
  end
  provider = provider_api
  pending = nil
  hollow.ui.topbar.invalidate()
end

function M.ready()
  if pending and #pending > 0 then
    warn_unavailable()
  end
  pending = nil
  if
    not provider
    and hollow.config.get("load_default_keymaps") ~= false
    and hollow.keymap.get("<C-S-p>") == nil
  then
    hollow.keymap.set("<C-S-p>", "workspace_switcher")
  end
end

function M.open_fallback()
  return hollow.ui.select.open({
    prompt = "Workspaces",
    items = hollow.term.workspaces,
    label = function(workspace)
      return workspace.name or ("Workspace " .. workspace.id)
    end,
    actions = {
      {
        name = "switch",
        desc = "Switch workspace",
        when = function(selected)
          return selected ~= nil
        end,
        fn = function(selected)
          for _, workspace in ipairs(hollow.term.workspaces()) do
            if workspace.id == selected.id then
              hollow.ui.select.close()
              hollow.term.switch_workspace(workspace.index)
              return
            end
          end
        end,
      },
    },
  })
end

return M
