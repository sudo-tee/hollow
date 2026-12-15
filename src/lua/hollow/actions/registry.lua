local shape = require("hollow.shape")

local M = {}

local CATEGORY_ORDER = {
  tab = 1,
  pane = 2,
  workspace = 3,
  window = 4,
  scroll = 5,
  copy_mode = 6,
  general = 7,
  user = 8,
  debug = 9,
}

local function copy(value, seen)
  if type(value) ~= "table" or shape.is_schema(value) then
    return value
  end
  seen = seen or {}
  if seen[value] then
    return seen[value]
  end
  local out = {}
  seen[value] = out
  for k, v in pairs(value) do
    out[k] = copy(v, seen)
  end
  return out
end

local function pack(...)
  return { n = select("#", ...), ... }
end

function M.setup(hollow)
  local registry = {}
  local overrides = {}
  local in_override = false
  local active_context

  local function prepare_arguments(name, ...)
    local args = { n = select("#", ...), ... }
    local schema = registry[name].arguments
    if schema then
      if args.n > 1 then
        error("typed actions accept one named argument table", 0)
      end
      local input = args[1]
      if input == nil then
        input = {}
      end
      if type(input) ~= "table" then
        error("action arguments must be a table", 0)
      end
      args = { n = 1, schema:parse(copy(input)) }
    end
    return args
  end

  local function make_context(name, ...)
    return {
      name = name,
      args = { n = select("#", ...), ... },
      pane = hollow.term.current_pane(),
      tab = hollow.term.current_tab(),
      workspace = hollow.term.current_workspace(),
    }
  end

  local function dispatch_body(name, ...)
    local handlers = overrides[name]
    if not in_override and handlers and #handlers > 0 then
      local ctx = make_context(name, ...)
      ctx.origin = active_context.origin
      ctx.caller = active_context.caller
      -- Snapshot the chain: additions take effect on the next invocation.
      local chain = {}
      for i, handler in ipairs(handlers) do
        chain[i] = handler
      end
      for _, handler in ipairs(chain) do
        if handler.active then
          in_override = true
          local ok, handled = pcall(handler.fn, ctx)
          in_override = false
          if not ok then
            pcall(
              hollow.ui.notify.error,
              "Action override " .. name .. " failed: " .. tostring(handled)
            )
          elseif handled then
            return
          end
        end
      end
    end
    return registry[name].run(...)
  end

  -- Preserve legacy callback signatures and multiple returns, even on nesting.
  local function dispatch_prepared(name, metadata, args)
    local ctx = make_context(name, unpack(args, 1, args.n))
    ctx.origin = metadata and metadata.origin or "lua"
    ctx.caller = metadata and copy(metadata.caller) or nil
    local previous = active_context
    active_context = ctx
    local result = pack(pcall(dispatch_body, name, unpack(args, 1, args.n)))
    active_context = previous
    if not result[1] then
      error(result[2], 0)
    end
    return unpack(result, 2, result.n)
  end

  local function dispatch(name, metadata, ...)
    return dispatch_prepared(name, metadata, prepare_arguments(name, ...))
  end

  local function override(name, fn)
    if
      type(name) ~= "string"
      or (not registry[name] and not hollow.plugins._awaits_action(name))
    then
      error("hollow.action.override: unknown action " .. tostring(name))
    end
    if type(fn) ~= "function" then
      error("hollow.action.override: handler must be a function")
    end
    local handler = { fn = fn, active = true }
    overrides[name] = overrides[name] or {}
    local handlers = overrides[name]
    handlers[#handlers + 1] = handler
    return function()
      if not handler.active then
        return
      end
      handler.active = false
      for i, item in ipairs(handlers) do
        if item == handler then
          table.remove(handlers, i)
          break
        end
      end
    end
  end

  ---@param name string
  ---@param spec HollowActionSpec
  local function register(name, spec)
    if type(spec) ~= "table" then
      error("hollow.action.register: spec must be a table")
    end
    if type(name) ~= "string" or name == "" then
      error("hollow.action.register: name must be a non-empty string")
    end
    if
      name == "register"
      or name == "list"
      or name == "override"
      or name == "invoke"
      or name == "context"
    then
      error("reserved action name: " .. name)
    end
    if type(spec.run) ~= "function" then
      error("hollow.action.register: run must be a function")
    end
    if spec.arguments ~= nil and not shape.is_schema(spec.arguments) then
      error("hollow.action.register: arguments must be a hollow.shape schema")
    end
    if spec.available ~= nil and type(spec.available) ~= "function" then
      error("hollow.action.register: available must be a function")
    end
    if spec.keys ~= nil and type(spec.keys) ~= "table" then
      error("hollow.action.register: keys must be an array of chords")
    end
    for _, chord in ipairs(spec.keys or {}) do
      if type(chord) ~= "string" then
        error("hollow.action.register: keys must contain only chord strings")
      end
    end
    if spec.keys and #spec.keys > 0 and type(hollow.keymap.default) ~= "function" then
      error("hollow.action.register: keymap must be initialized before registering keys")
    end

    -- Schema objects keep their metatables and parser closures intact.
    registry[name] = copy(spec)
    hollow.action[name] = function(...)
      return dispatch(name, nil, ...)
    end

    if spec.keys then
      for _, chord in ipairs(spec.keys) do
        hollow.keymap.default(chord, name, { desc = spec.desc })
      end
    end
  end

  local function list()
    local entries = {}
    for name, spec in pairs(registry) do
      entries[#entries + 1] = {
        name = name,
        desc = spec.desc or "",
        category = spec.category or "general",
        run = hollow.action[name],
        available = spec.available,
        workspace_targetable = spec.workspace_targetable or false,
        arguments = copy(spec.arguments),
      }
    end
    table.sort(entries, function(a, b)
      if a.category ~= b.category then
        return (CATEGORY_ORDER[a.category] or 99) < (CATEGORY_ORDER[b.category] or 99)
      end
      return a.name < b.name
    end)
    return entries
  end

  ---@type HollowActionNamespace
  hollow.action = hollow.action or {}
  hollow.action.register = register
  hollow.action.list = list
  hollow.action.override = override
  hollow.action.context = function()
    return copy(active_context)
  end
  hollow.action.invoke = function(name, args, ctx)
    if type(name) ~= "string" or not registry[name] then
      return { success = false, status = "unknown_action", error = "Unknown action" }
    end
    if
      ctx ~= nil
      and (
        type(ctx) ~= "table"
        or (ctx.origin ~= nil and type(ctx.origin) ~= "string")
        or (ctx.caller ~= nil and type(ctx.caller) ~= "table")
      )
    then
      return { success = false, status = "invalid_context", error = "Invalid action context" }
    end
    if args ~= nil and type(args) ~= "table" then
      return {
        success = false,
        status = "invalid_arguments",
        error = "Action arguments must be a table",
      }
    end
    local ok, prepared
    if args == nil then
      ok, prepared = pcall(prepare_arguments, name)
    else
      ok, prepared = pcall(prepare_arguments, name, args)
    end
    if not ok then
      return { success = false, status = "invalid_arguments", error = tostring(prepared) }
    end
    local ok_dispatch, value = pcall(dispatch_prepared, name, ctx, prepared)
    if not ok_dispatch then
      return { success = false, status = "action_failed", error = tostring(value) }
    end
    return { success = true, status = "ok", value = value }
  end

  return register
end

return M
