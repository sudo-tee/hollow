---@type HollowHostBridge
local host_api = assert(rawget(_G, "host_api"), "global host_api bridge is missing")

---@type Hollow
local hollow = {
  keymap = {},
  config = {},
  fonts = {},
  term = {},
  events = {},
  async = {},
  time = {},
  ui = {},
  route = {},
  htp = {},
  fs = {},
  process = {},
  plugins = {},
  platform = host_api.platform or {},
  util = {},
}

_G.hollow = hollow

if package ~= nil and package.loaded ~= nil then
  package.loaded.hollow = hollow
end

local actions = require("hollow.actions")
local async = require("hollow.async")
local config = require("hollow.config")
local copy_mode = require("hollow.copy_mode")
local events = require("hollow.events")
local htp = require("hollow.htp")
local json = require("hollow.json")
local keymap = require("hollow.keymap")
local plugins = require("hollow.plugins")
local route = require("hollow.route")
local state = require("hollow.state").new(host_api)
local tbl = require("hollow.tbl")
local term = require("hollow.term")
local theme = require("hollow.theme")
local util = require("hollow.util")
local workspace = require("hollow.workspace")

hollow.tbl = tbl
hollow.util = util
hollow.color = require("hollow.color")
function hollow.time.now_ms()
  return util.host_now_ms(host_api)
end

hollow.shape = require("hollow.shape")
hollow.async = async
hollow.host = require("hollow.host")
require("hollow.host.pty").setup(hollow)
hollow.theme = theme
hollow.json = json
hollow.resume = { match = require("hollow.resume").match }
hollow.shader = {
  validate = function(path)
    return host_api.shader_validate(path)
  end,
}
hollow.workspace = workspace
hollow.copy_mode = copy_mode
hollow.clipboard = {
  write = function(text)
    assert(type(text) == "string", "clipboard text must be a string")
    if text:find("\0", 1, true) or type(host_api.clipboard_write) ~= "function" then
      return false
    end
    return host_api.clipboard_write(text) == true
  end,
}
hollow.plugins = plugins

config.setup(hollow, host_api, state)
local term_helpers = term.setup(hollow, host_api)
require("hollow.term.jobs").setup(hollow, host_api)
local ui_exports = require("hollow.ui")
for name, value in pairs(ui_exports) do
  hollow.ui[name] = value
end
actions.setup(hollow, host_api)
keymap.setup(hollow, host_api, state)
hollow.route = route.setup(hollow, host_api)
state.config.values.load_default_keymaps = true
local events_runtime = events.setup(hollow, state, term_helpers)
require("hollow.workspace_history").setup(hollow, host_api)
hollow.events.on("config:ready", require("hollow.ui.workspace.api").ready)
hollow.events.on("term:context_menu", function(event)
  require("hollow.ui.widgets.terminal_menu").open(hollow, host_api, event)
end)
for _, event in ipairs({
  "window:blurred",
  "config:reloaded",
  "workspace:changed",
  "term:tab_activated",
  "term:pane_focused",
}) do
  hollow.events.on(event, function()
    require("hollow.ui.widgets.menu").close()
  end)
end
hollow.events.on("window:focused", function()
  state.ui.window_focused = true
end)
hollow.events.on("window:blurred", function()
  state.ui.window_focused = false
  hollow.keymap.cancel()
end)
-- A mode transition must not leave a stale leader HUD over the new interaction.
hollow.events.on("copy_mode:changed", function()
  hollow.keymap.cancel()
end)
require("hollow.activity").setup(hollow, host_api)
require("hollow.session_restore").setup(hollow, host_api)
copy_mode.setup()
require("hollow.ui.widgets.clipboard").setup()
require("hollow.ui.widgets.paste_confirm").setup()
require("hollow.ui.widgets.session_takeover").setup()
state.quick_select = state.quick_select or { active = false, action = "open" }
hollow.events.on("quick_select:changed", function(payload)
  state.quick_select.active = payload and payload.active == true
  state.quick_select.action = payload and payload.action or "open"
end)
host_api.quick_select_handlers(function(row_text)
  local quick_select = state.config.values.quick_select
  local patterns = type(quick_select) == "table" and quick_select.patterns or nil
  if type(patterns) ~= "table" then
    return {}
  end

  local matches = {}
  for pattern_index, spec in ipairs(patterns) do
    local pattern = type(spec) == "string" and spec or type(spec) == "table" and spec.pattern or nil
    local enabled = type(spec) ~= "table" or spec.enabled ~= false
    if enabled and type(pattern) == "string" and pattern ~= "" then
      local offset = 1
      while offset <= #row_text and #matches < 676 do
        local ok, first, last = pcall(string.find, row_text, pattern, offset)
        if not ok then
          hollow.log("quick-select pattern " .. pattern_index .. " failed: " .. tostring(first))
          break
        end
        if first == nil then
          break
        end
        if last >= first then
          matches[#matches + 1] = {
            start_col = first - 1,
            end_col = last,
            text = row_text:sub(first, last),
            pattern_index = pattern_index,
          }
        end
        offset = math.max(first + 1, last + 1)
      end
    end
  end
  return matches
end, function(kind, pattern_index, text, fallback)
  local quick_select = state.config.values.quick_select
  if type(quick_select) ~= "table" then
    return fallback
  end

  local action
  if kind == "custom" then
    local spec = type(quick_select.patterns) == "table" and quick_select.patterns[pattern_index]
      or nil
    action = type(spec) == "table" and spec.action or nil
  else
    action = type(quick_select.actions) == "table" and quick_select.actions[kind] or nil
  end
  if action == nil then
    return fallback
  end
  if action == "open" or action == "copy" then
    return action
  end

  local context = { kind = kind, pattern_index = kind == "custom" and pattern_index or nil }
  if type(action) == "function" then
    local ok, err = pcall(action, text, context)
    if not ok then
      hollow.log("quick-select action failed: " .. tostring(err))
      hollow.ui.notify.error("Quick select action failed", { ttl = 2400 })
      return "failed"
    end
    return "handled"
  end
  if type(action) == "table" and type(action.command) == "table" then
    local args = {}
    for index, arg in ipairs(action.command) do
      args[index] = tostring(arg):gsub("{match}", function()
        return text
      end)
    end
    return args
  end
  return fallback
end)
if type(hollow.ui._register_bar_invalidation_hooks) == "function" then
  hollow.ui._register_bar_invalidation_hooks()
end
htp.setup(hollow, host_api, state, util, term_helpers)
hollow.events.on("term:notification", function(event)
  if event.close then
    if event.id ~= nil then
      hollow.ui.notify.clear(tostring(event.pane.id) .. ":" .. event.id)
    end
    return
  end

  hollow.ui.notify.show(event.message, {
    level = event.level,
    title = event.title ~= "" and event.title or nil,
    ttl = event.ttl_ms,
    id = event.id ~= nil and (tostring(event.pane.id) .. ":" .. event.id) or nil,
    pane_id = event.pane.id,
  })
end)

hollow.events.on("session:handoff", function(event)
  local message = event.ok and "Owner upgraded in place (%s -> %s); sessions kept."
    or "Upgrade from %s to %s failed; the old owner kept running. See owner.log."
  hollow.ui.notify.show(message:format(event.from, event.to), {
    level = event.ok and "success" or "warn",
    title = "Session handoff",
  })
end)

-- Native persistent-session notices; clicking cancels a connect or dismisses a failure.
hollow.events.on("session:notice", function(event)
  local id = "session-notice:" .. tostring(event.id)
  if event.close then
    hollow.ui.notify.clear(id)
    return
  end
  hollow.ui.notify.show(event.message, {
    id = id,
    title = event.title,
    level = event.level,
    ttl = 0,
    action = {
      label = event.connecting and "Cancel" or "Dismiss",
      fn = function()
        host_api.activate_session_notice(event.id)
      end,
    },
  })
end)

function hollow.on_gui_ready(handler)
  return host_api.on_gui_ready(handler)
end

function hollow.on_file_drop(handler)
  if handler == nil then
    return host_api.on_file_drop(nil)
  end
  if type(handler) ~= "function" then
    error("hollow.on_file_drop expects a function or nil")
  end
  return host_api.on_file_drop(function(payload)
    payload.pane = hollow.term.pane_by_id(payload.pane_id)
    return handler(payload)
  end)
end

hollow.on_gui_ready(function()
  events_runtime.emit_event("gui:ready", {}, true)
  hollow.workspace.auto_bootstrap()
end)

function hollow._emit_builtin_event(name, payload)
  if name == "topbar:invalidate" then
    hollow.ui.topbar.invalidate()
    return
  end
  if name == "topbar:context_menu" then
    hollow.ui.handle_bar_node_event(name, payload)
    return
  end
  if name == "overlay:menu_hover" then
    hollow.ui.dispatch_widget_event(name, payload)
    return
  end
  local adapted = events_runtime.adapt_builtin_payload(name, payload)

  if
    name == "topbar:hover"
    or name == "topbar:leave"
    or name == "topbar:click"
    or name == "bottombar:hover"
    or name == "bottombar:leave"
    or name == "bottombar:click"
    or name == "sidebar:hover"
    or name == "sidebar:leave"
    or name == "sidebar:click"
  then
    hollow.ui.handle_bar_node_event(name, adapted)
  end
  hollow.ui.dispatch_widget_event(name, adapted)
  events_runtime.emit_event(name, adapted, true)
end

function hollow.read_dir(path)
  return host_api.read_dir(path)
end

function hollow.fs.data_dir()
  return host_api.data_dir()
end

function hollow.fs.glob(pattern)
  return host_api.glob(pattern)
end

function hollow.fs.is_dir(path)
  return host_api.is_dir(path)
end

function hollow.fs.mkdir_p(path)
  return host_api.mkdir_p(path)
end

function hollow.schedule(...)
  return host_api.schedule(...)
end

function hollow.defer(...)
  return host_api.defer(...)
end

local function format_log_value(value, seen, depth)
  local value_type = type(value)
  if value_type == "string" then
    return string.format("%q", value)
  end
  if value_type ~= "table" then
    return tostring(value)
  end

  seen = seen or {}
  if seen[value] then
    return "<cycle>"
  end
  if (depth or 0) >= 4 then
    return "<max-depth>"
  end

  seen[value] = true
  local parts = {}
  for key, item in pairs(value) do
    parts[#parts + 1] = "["
      .. format_log_value(key, seen, (depth or 0) + 1)
      .. "]="
      .. format_log_value(item, seen, (depth or 0) + 1)
  end
  seen[value] = nil
  table.sort(parts)
  return "{" .. table.concat(parts, ", ") .. "}"
end

function hollow.inspect(value)
  return format_log_value(value)
end

function hollow.log(...)
  local parts = {}
  local values = { ... }
  for index = 1, select("#", ...) do
    parts[index] = format_log_value(values[index])
  end
  host_api.log(table.concat(parts, " "))
end

function hollow.fonts.list()
  return host_api.list_fonts()
end

local function normalize_font_query(value)
  return (tostring(value or ""):lower():gsub("[^%w]", ""))
end

function hollow.fonts.find(query)
  local normalized_query = normalize_font_query(query)
  if normalized_query == "" then
    return hollow.fonts.list()
  end

  local matches = {}
  for _, font in ipairs(hollow.fonts.list()) do
    local family_match = normalize_font_query(font.family):find(normalized_query, 1, true) ~= nil
    local style_match = false
    if not family_match then
      for _, style in ipairs(font.styles or {}) do
        if normalize_font_query(style):find(normalized_query, 1, true) ~= nil then
          style_match = true
          break
        end
      end
    end
    if family_match or style_match then
      matches[#matches + 1] = font
    end
  end
  return matches
end

function hollow.fonts.has(family, style)
  local family_query = normalize_font_query(family)
  if family_query == "" then
    return false
  end

  local style_query = style ~= nil and normalize_font_query(style) or nil
  for _, font in ipairs(hollow.fonts.list()) do
    if normalize_font_query(font.family) == family_query then
      if style_query == nil or style_query == "" then
        return true
      end
      for _, font_style in ipairs(font.styles or {}) do
        if normalize_font_query(font_style) == style_query then
          return true
        end
      end
      return false
    end
  end
  return false
end

function hollow.fonts.pick(candidates, style)
  if type(candidates) ~= "table" then
    error("hollow.fonts.pick(candidates, style?) expects candidates to be a table")
  end

  for _, family in ipairs(candidates) do
    if hollow.fonts.has(family, style) then
      return family
    end
  end
  return nil
end

function hollow.process.run_child_process(args, opts)
  return host_api.run_child_process(args, opts)
end

function hollow.process.run(cmd, args)
  return host_api.run_process(cmd, args or {})
end

function hollow.process.spawn(opts)
  if type(opts) ~= "table" then
    error("process.spawn expects options")
  end
  local cmd = opts.cmd
  if type(cmd) == "string" then
    cmd = { cmd }
  end
  if type(cmd) ~= "table" or #cmd == 0 then
    error("process.spawn requires cmd argv")
  end
  for _, arg in ipairs(cmd) do
    if type(arg) ~= "string" or arg:find("%z") then
      error("cmd items must be strings without NUL")
    end
  end
  if opts.env ~= nil then
    if type(opts.env) ~= "table" then
      error("env must be a table")
    end
    for key, value in pairs(opts.env) do
      if
        type(key) ~= "string"
        or key == ""
        or key:find("[=%z]")
        or type(value) ~= "string"
        or value:find("%z")
      then
        error("env must contain valid string keys and values")
      end
    end
  end
  if opts.cwd ~= nil and (type(opts.cwd) ~= "string" or opts.cwd:find("%z")) then
    error("cwd must be a string without NUL")
  end
  for _, name in ipairs({ "timeout_ms", "output_limit" }) do
    local value = opts[name]
    if
      value ~= nil
      and (
        type(value) ~= "number"
        or value ~= value
        or value <= 0
        or value == math.huge
        or value % 1 ~= 0
      )
    then
      error(name .. " must be a positive integer")
    end
  end
  if opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
    error("on_complete must be a function")
  end
  local id, err = host_api.process_start({
    cmd = cmd,
    cwd = opts.cwd,
    env = opts.env,
    timeout_ms = opts.timeout_ms,
    output_limit = opts.output_limit,
  })
  if not id then
    error("process.spawn: " .. tostring(err))
  end
  local result
  local resolve_result
  local promise = hollow.async.promise(function(resolve)
    resolve_result = resolve
  end)
  local handle = {}
  function handle:status()
    return result and "finished" or "running"
  end
  function handle:result()
    return result
  end
  function handle:cancel()
    if not result then
      host_api.process_cancel(id)
    end
  end
  handle.kill = handle.cancel
  function handle:wait()
    return promise:await()
  end
  function handle:next(fn)
    return promise:next(fn)
  end
  local function poll()
    result = host_api.process_poll(id)
    if not result then
      host_api.defer(poll, 10)
      return
    end
    resolve_result(result)
    if opts.on_complete then
      opts.on_complete(result)
    end
  end
  host_api.defer(poll, 10)
  return handle
end

function hollow.process.exec(opts)
  return hollow.async.promise(function(resolve, reject)
    local ok, handle = pcall(hollow.process.spawn, opts)
    if not ok then
      reject(handle)
      return
    end
    handle:next(function(result)
      if result.error then
        reject(result)
      else
        resolve(result)
      end
    end)
  end)
end
