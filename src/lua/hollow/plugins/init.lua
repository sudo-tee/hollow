local hollow = assert(rawget(_G, "hollow"), "global hollow is missing")
local util = require("hollow.util")

local M = {
  _specs = {},
}

local bundled_config = {}
local bundled_specs = {}
local finalized = false
local bundled_actions = {
  activity_center = "activity_center",
  notification_history = "activity_center",
}

-- Copied configs may override an action before the bundled plugin registers it.
function M._awaits_action(name)
  local id = bundled_actions[name]
  if not finalized and id then
    for _, entry in ipairs(M._bundled or {}) do
      if entry.id == id then
        return true
      end
    end
  end
  return false
end

local function runtime_dir()
  return util.join_path(hollow.fs.data_dir(), "plugins")
end

local function log(message)
  hollow.log("hollow.plugins: " .. message)
end

local function expand_home(path)
  if type(path) ~= "string" or path:sub(1, 1) ~= "~" then
    return path
  end

  local home = os.getenv("HOME") or os.getenv("USERPROFILE")
  if type(home) ~= "string" or home == "" then
    return path
  end

  if path == "~" then
    return home
  end

  local first = path:sub(2, 2)
  if first == "/" or first == "\\" then
    return util.join_path(home, path:sub(3))
  end

  return path
end

local function is_local_path(value)
  return value:match("^~") ~= nil
    or value:match("^/") ~= nil
    or value:match("^%a:[/\\]") ~= nil
    or value:match("^[\\/][\\/]") ~= nil
end

local function repo_dir_name(value)
  local normalized = tostring(value or ""):gsub("[\\]+", "/"):gsub("/$", "")
  normalized = normalized:gsub("%.git$", "")
  return normalized:match("([^/]+)$")
end

local function normalize(entry)
  local raw = entry
  local opts = {}
  if type(entry) == "table" then
    raw = entry[1]
    opts = entry.opts or {}
  end

  if type(raw) ~= "string" or raw == "" then
    error("plugin spec must be a string or { spec, opts = ... }")
  end

  if is_local_path(raw) then
    local path = util.normalize_path(expand_home(raw))
    return {
      path = path,
      url = nil,
      opts = opts,
      source = "local",
    }
  end

  local url = raw
  if raw:match("^https?://") == nil then
    url = "https://github.com/" .. raw .. ".git"
  end

  local dir_name = repo_dir_name(url)
  if type(dir_name) ~= "string" or dir_name == "" then
    error("could not derive plugin directory name from spec: " .. tostring(raw))
  end

  return {
    path = util.join_path(runtime_dir(), dir_name),
    url = url,
    opts = opts,
    source = "git",
  }
end

local function prepend_package_path(entry)
  if type(package) ~= "table" or type(package.path) ~= "string" then
    return
  end

  for existing in package.path:gmatch("[^;]+") do
    if existing == entry then
      return
    end
  end

  package.path = entry .. ";" .. package.path
end

local function add_to_path(plugin_path)
  prepend_package_path(util.join_path(plugin_path, "lua", "?", "init.lua"))
  prepend_package_path(util.join_path(plugin_path, "lua", "?.lua"))
end

local function autoload(plugin_path)
  local autoload_dir = util.join_path(plugin_path, "hollow_plugin")
  local files = hollow.fs.glob(util.join_path(autoload_dir, "*.lua"))
  table.sort(files)

  local first_error
  for _, file in ipairs(files) do
    local ok, err = pcall(dofile, file)
    if not ok then
      local message = "autoload error in " .. file .. ": " .. tostring(err)
      log(message)
      first_error = first_error or message
    end
  end
  return first_error
end

local function call_setup(spec)
  local ok, mod = pcall(require, spec.id)
  if not ok then
    local message = tostring(mod)
    -- External plugins may consist solely of autoload scripts or library modules.
    if message:find("module '" .. spec.id .. "' not found:", 1, true) == 1 then
      return
    end
    message = "load error in " .. spec.id .. ": " .. message
    log(message)
    return message
  end
  if type(mod) ~= "table" or type(mod.setup) ~= "function" then
    return
  end

  local setup_ok, err = pcall(mod.setup, spec.opts or {})
  if not setup_ok then
    local message = "setup error in " .. spec.id .. ": " .. tostring(err)
    log(message)
    return message
  end
end

local function ensure_plugin(spec)
  if spec.source == "local" then
    if hollow.fs.is_dir(spec.path) then
      return true
    end
    local message = "missing local plugin path: " .. spec.path
    log(message)
    return false, message
  end

  if hollow.fs.is_dir(util.join_path(spec.path, ".git")) then
    return true
  end

  hollow.fs.mkdir_p(runtime_dir())
  local result = hollow.process.run("git", {
    "clone",
    "--depth=1",
    "--recurse-submodules",
    spec.url,
    spec.path,
  })
  if result.code ~= 0 then
    local message = "clone failed for " .. spec.url .. ": " .. tostring(result.stderr)
    log(message)
    return false, message
  end

  return true
end

local function load_external(spec)
  local ready, err = ensure_plugin(spec)
  if not ready then
    spec.status, spec.error = spec.source == "local" and "missing" or "error", err
    return
  end

  add_to_path(spec.path)
  local autoload_error = autoload(spec.path)
  local setup_error = call_setup(spec)
  spec.error = autoload_error or setup_error
  spec.status = spec.error and "error" or "loaded"
end

function M.setup(config)
  config = config or {}
  local plugins = config.plugins or {}
  if type(plugins) ~= "table" then
    error("hollow.plugins.setup(config) expects config.plugins to be a table")
  end

  if config.bundled ~= nil then
    assert(
      type(config.bundled) == "table",
      "hollow.plugins.setup(config) expects config.bundled to be a table"
    )
    bundled_config = config.bundled
    if config.plugins == nil then
      return
    end
  end

  M._specs = {}

  for _, entry in ipairs(plugins) do
    local ok, spec_or_err = pcall(normalize, entry)
    if not ok then
      log("invalid plugin spec: " .. tostring(spec_or_err))
    else
      local spec = spec_or_err
      spec.id = util.basename(spec.path) or spec.path
      spec.enabled = true
      M._specs[#M._specs + 1] = spec
      local loaded, err = pcall(load_external, spec)
      if not loaded then
        spec.status, spec.error = "error", tostring(err)
        log("could not load " .. spec.id .. ": " .. spec.error)
      end
    end
  end
end

function M.list()
  local plugins = {}
  for _, specs in ipairs({ bundled_specs, M._specs }) do
    for _, spec in ipairs(specs) do
      if spec.status then
        plugins[#plugins + 1] = {
          id = spec.id,
          source = spec.source,
          enabled = spec.enabled,
          status = spec.status,
          error = spec.error,
        }
      end
    end
  end
  return plugins
end

local function activate_bundled(entry, config)
  assert(type(config) == "table", "bundled plugin config must be a table")
  assert(config.enabled == nil or type(config.enabled) == "boolean", "enabled must be a boolean")
  assert(config.opts == nil or type(config.opts) == "table", "opts must be a table")

  for _, name in ipairs(entry.autoload or {}) do
    require(name)
  end
  local mod = require(entry.module)
  assert(
    type(mod) == "table" and type(mod.setup) == "function",
    "entrypoint must export setup(opts)"
  )
  mod.setup(config.opts or {})
end

function M._finalize()
  if finalized then
    return
  end
  finalized = true

  for _, entry in ipairs(M._bundled or {}) do
    local config = bundled_config[entry.id]
    if config == nil then
      config = {}
    end
    local enabled = type(config) ~= "table" or config.enabled ~= false
    local spec = { id = entry.id, source = "bundled", enabled = enabled, status = "disabled" }
    if enabled then
      local ok, err = pcall(activate_bundled, entry, config)
      spec.status = ok and "loaded" or "error"
      if not ok then
        spec.error = tostring(err)
        log("could not load bundled plugin " .. entry.id .. ": " .. spec.error)
      end
    end
    bundled_specs[#bundled_specs + 1] = spec
  end

  hollow.keymap.apply_defaults()
end

function M.sync()
  for _, spec in ipairs(M._specs or {}) do
    if spec.source == "git" and hollow.fs.is_dir(util.join_path(spec.path, ".git")) then
      local result = hollow.process.run("git", {
        "-C",
        spec.path,
        "pull",
        "--ff-only",
        "--recurse-submodules",
      })
      if result.code ~= 0 then
        log("update failed for " .. spec.path .. ": " .. tostring(result.stderr))
      else
        log("updated " .. spec.path)
      end
    end
  end
end

return M
