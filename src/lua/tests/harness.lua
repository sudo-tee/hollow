local harness = {}
local host_runtime = require("tests.harness.host_runtime")
local host_term = require("tests.harness.host_term")
local host_ui = require("tests.harness.host_ui")
local json = require("dkjson")
local luassert = require("luassert")

local BUNDLED_PLUGIN_FALLBACKS = {
  activity_center = { "init", "widget", "styles", "attention", "format", "render", "keymap" },
  workspace_switcher = { "init", "widget", "styles", "source", "projects", "sessions", "actions" },
}

local function reset_modules()
  for name in pairs(package.loaded) do
    if name == "core" or name == "hollow" or name:match("^hollow%.") then
      package.loaded[name] = nil
    end
  end

  _G.hollow = nil
  _G.host_api = nil
end

local function encode_fixture(value, indent, out)
  local kind = type(value)
  if kind == "table" then
    local keys, count = {}, 0
    for key in pairs(value) do
      count = count + 1
      keys[count] = key
    end
    local is_array = count == #value
    if count == 0 then
      out[#out + 1] = "[]"
      return
    end
    local inner = indent .. "  "
    if is_array then
      out[#out + 1] = "[\n"
      for index = 1, count do
        out[#out + 1] = inner
        encode_fixture(value[index], inner, out)
        out[#out + 1] = index < count and ",\n" or "\n"
      end
      out[#out + 1] = indent .. "]"
      return
    end
    table.sort(keys, function(a, b)
      return tostring(a) < tostring(b)
    end)
    out[#out + 1] = "{\n"
    for index, key in ipairs(keys) do
      out[#out + 1] = inner .. json.quotestring(tostring(key)) .. ": "
      encode_fixture(value[key], inner, out)
      out[#out + 1] = index < count and ",\n" or "\n"
    end
    out[#out + 1] = indent .. "}"
  elseif kind == "string" then
    out[#out + 1] = json.quotestring(value)
  elseif kind == "number" then
    out[#out + 1] = value == math.floor(value) and string.format("%d", value)
      or string.format("%.17g", value)
  else
    out[#out + 1] = tostring(value)
  end
end

-- Surfaces cache their snapshots. Normalize a detached copy so IDs and cached
-- nodes remain usable for subsequent renders and event dispatch.
function harness.normalize_snapshot(nodes)
  local snapshot = json.decode(json.encode(nodes))
  for _, node in ipairs(snapshot) do
    for _, field in ipairs({ "id", "reveal", "scrollbar_id" }) do
      if type(node[field]) == "string" then
        node[field] = node[field]:gsub("^layout:%d+:", "test:")
      end
    end
  end
  return snapshot
end

function harness.snapshot_surface(surface, ctx)
  return harness.normalize_snapshot(surface:snapshot(ctx))
end

-- Compares `value` with a JSON fixture; `UPDATE_FIXTURES=1` rewrites it instead.
function harness.fixture(path, value)
  local normalized = json.decode(json.encode(value))
  if os.getenv("UPDATE_FIXTURES") == "1" then
    local out = {}
    encode_fixture(normalized, "", out)
    local file = assert(io.open(path, "w"))
    file:write(table.concat(out), "\n")
    file:close()
    return
  end
  local file = assert(io.open(path, "r"))
  local expected = json.decode(file:read("*a"))
  file:close()
  luassert.same(expected, normalized)
end

local function make_host_api()
  local handlers = {
    key = nil,
    file_drop = nil,
    gui_ready = nil,
  }
  local host_tags = {}
  local recorded = {
    config = nil,
    domain_process = nil,
    close_workspace = nil,
    new_tab_calls = 0,
    move_pane = nil,
    split_pane = nil,
    close_pane = nil,
    respawn_pane = nil,
    focus_pane = nil,
    focus_pane_by_id = nil,
    resize_pane = nil,
    close_tab_by_id = nil,
    switch_tab_by_id = nil,
    set_tab_title_by_id = nil,
    set_tab_title = nil,
    set_pane_foreground_process = nil,
    now_ms = 1234,
    reload_config = 0,
    scroll = nil,
    copy_mode = nil,
    quick_select = nil,
    link_route_handler = nil,
    workspace_default_cwd = nil,
    send_text = {},
    bell = nil,
    files = {},
    dirs = {},
    deferred_calls = 0,
    host_tags = host_tags,
  }

  local ctx = {
    host_api = {
      platform = {
        is_macos = false,
        is_windows = false,
        is_wsl = false,
      },
    },
    recorded = recorded,
    deferred = {},
    handlers = handlers,
    host_tags = host_tags,
    dock_order = {},
    panes = {
      [101] = {
        pid = 4242,
        domain = "main",
        cwd = "/tmp/project",
        text = "line one\nline two",
        tags = {},
        title = "shell",
        is_focused = true,
        is_floating = false,
        is_maximized = false,
        x = 10,
        y = 20,
        width = 120,
        height = 40,
        rows = 40,
        cols = 120,
      },
    },
    tabs = {
      { id = 201, pane_ids = { 101 }, active_pane_id = 101 },
    },
    workspaces = {
      { id = 41, name = "main" },
    },
  }

  host_runtime.attach(ctx)
  host_term.attach(ctx)
  host_ui.attach(ctx)

  return setmetatable(ctx.host_api, {
    __index = function()
      return function()
        return nil
      end
    end,
  }),
    recorded,
    function()
      return handlers.key
    end,
    function()
      return handlers.file_drop
    end,
    function()
      return handlers.gui_ready
    end,
    function()
      while #ctx.deferred > 0 do
        local queued = ctx.deferred
        ctx.deferred = {}
        for _, callback in ipairs(queued) do
          callback()
        end
      end
    end
end

-- Compose a one-button Clay dialog and inspect its paint style.
function harness.dialog_button_style(theme, kind, selected, hovered)
  local dialog = require("hollow.ui.components.dialog")
  local tree = dialog({
    actions = { { text = "B", kind = kind } },
    selected = selected and 1 or nil,
    hovered = hovered and 1 or nil,
    theme = theme,
    ctx = { cell_w = 8, cell_h = 19 },
  })
  local function find(node)
    if type(node) ~= "table" then
      return nil
    end
    if node.label == "B" then
      return node.style
    end
    for _, child in ipairs(node.children or node) do
      local found = find(child)
      if found then
        return found
      end
    end
  end
  local style = {}
  for k, v in pairs(assert(find(tree), "dialog button not found")) do
    if k ~= "id" and k ~= "on_click" and k ~= "hover" then
      style[k] = v
    end
  end
  return style
end

local function bundled_plugin_modules(id)
  local dir = "plugins/" .. id .. "/lua/" .. id
  local ok_lfs, lfs = pcall(require, "lfs")
  if ok_lfs and lfs.attributes(dir, "mode") == "directory" then
    local names = {}
    for entry in lfs.dir(dir) do
      local stem = entry:match("^(.+)%.lua$")
      if stem then
        names[#names + 1] = stem
      end
    end
    table.sort(names)
    return names
  end
  return BUNDLED_PLUGIN_FALLBACKS[id] or {}
end

local function preload_bundled_plugin(id)
  local entrypoint = "hollow.bundled." .. id .. "." .. id
  for _, name in ipairs(bundled_plugin_modules(id)) do
    local module = name == "init" and entrypoint or entrypoint .. "." .. name
    local path = "plugins/" .. id .. "/lua/" .. id .. "/" .. name .. ".lua"
    package.preload[module] = function()
      return assert(loadfile(path))()
    end
  end
  return { id = id, module = entrypoint }
end

function harness.boot(opts)
  reset_modules()

  local host_api, recorded, get_key_handler, get_file_drop_handler, get_gui_ready_handler, flush_deferred =
    make_host_api()
  _G.host_api = host_api

  require("core")

  local hollow = _G.hollow
  local state = require("hollow.state")

  local env = {
    host_api = host_api,
    recorded = recorded,
    hollow = hollow,
    state = state,
    get_key_handler = get_key_handler,
    get_file_drop_handler = get_file_drop_handler,
    get_gui_ready_handler = get_gui_ready_handler,
    flush_deferred = flush_deferred,
  }

  -- Bundled-plugin tests need to reproduce application boot ordering: defaults,
  -- user configuration, then plugin activation and default keymaps. Keep the
  -- plain core boot path above available for tests that intentionally exercise
  -- core without bundled plugins.
  if opts ~= nil and opts.configure ~= nil then
    if opts.load_defaults ~= false then
      dofile("conf/init.lua")
    end
    opts.configure(hollow, env)
    if opts.finalize ~= false then
      hollow.plugins._finalize()
    end
  end

  return env
end

function harness.boot_activity_center(opts)
  opts = opts or {}
  local bundled_config = opts.bundled or {}
  return harness.boot({
    load_defaults = opts.load_defaults == true,
    configure = function(hollow, boot_env)
      hollow.plugins._bundled = { preload_bundled_plugin("activity_center") }
      hollow.plugins.setup({ bundled = bundled_config })
      if opts.configure then
        opts.configure(hollow, boot_env)
      end
    end,
  })
end

function harness.boot_workspace_switcher(opts)
  opts = opts or {}
  local bundled_config = opts.bundled or {}
  return harness.boot({
    load_defaults = opts.load_defaults == true,
    configure = function(hollow, boot_env)
      local bundled = { preload_bundled_plugin("workspace_switcher") }
      if opts.activity_center then
        bundled[#bundled + 1] = preload_bundled_plugin("activity_center")
      end
      hollow.plugins._bundled = bundled
      hollow.plugins.setup({ bundled = bundled_config })
      if opts.configure then
        opts.configure(hollow, boot_env)
      end
    end,
  })
end

function harness.workspace_internal(name)
  if name == "git" then
    return require("hollow.ui.workspace.git")
  end
  local module = "hollow.bundled.workspace_switcher.workspace_switcher." .. name
  return require(module)
end

function harness.workspace_overlay_surface()
  return require("hollow.state").get().ui.overlay_stack[1]._layout_surface
end

return harness
