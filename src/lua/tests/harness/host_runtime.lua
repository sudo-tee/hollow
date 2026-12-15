local json = require("dkjson")

local M = {}

local function wildcard_to_lua_pattern(pattern)
  return "^" .. pattern:gsub("([%^%$%(%)%%%.%[%]%+%-%?])", "%%%1"):gsub("%*", ".*") .. "$"
end

function M.attach(ctx)
  local host_api = ctx.host_api
  local recorded = ctx.recorded
  local handlers = ctx.handlers

  function host_api.now_ms()
    return recorded.now_ms
  end

  function host_api.on_key(callback)
    handlers.key = callback
  end

  function host_api.on_file_drop(callback)
    handlers.file_drop = callback
  end

  function host_api.on_gui_ready(callback)
    handlers.gui_ready = callback
  end

  function host_api.defer(callback)
    ctx.deferred[#ctx.deferred + 1] = callback
    recorded.deferred_calls = recorded.deferred_calls + 1
  end

  function host_api.read_dir(path)
    if path == "\\\\wsl$\\Ubuntu\\home\\francis\\Projects" then
      return {
        "\\\\wsl$\\Ubuntu\\home\\francis\\Projects\\alpha",
        "\\\\wsl$\\Ubuntu\\home\\francis\\Projects\\_scratch",
      }
    end
    return {}
  end

  function host_api.data_dir()
    return "/tmp/hollow-test-data"
  end

  function host_api.glob(pattern)
    local dir = pattern:match("^(.*)[/\\][^/\\]*$") or "."
    local name_pattern = pattern:match("[^/\\]*$") or pattern
    local matches = {}
    local lua_pattern = wildcard_to_lua_pattern(name_pattern)
    for path in pairs(recorded.files) do
      local path_dir = path:match("^(.*)[/\\][^/\\]*$") or "."
      local name = path:match("[^/\\]+$") or path
      if path_dir == dir and name:match(lua_pattern) then
        matches[#matches + 1] = path
      end
    end
    table.sort(matches)
    return matches
  end

  function host_api.is_dir(path)
    return recorded.dirs[path] == true
  end

  function host_api.mkdir_p(path)
    recorded.dirs[path] = true
  end

  function host_api.read_file(path)
    local value = recorded.files[path]
    if value == nil then
      error("missing file: " .. tostring(path), 0)
    end
    return value
  end

  function host_api.write_file(path, contents)
    recorded.files[path] = contents
    return true
  end

  function host_api.path_exists(path)
    return recorded.files[path] ~= nil
  end

  function host_api.default_config_path()
    return "src/lua/tests/fixtures/config/init.lua"
  end

  function host_api.json_encode(value)
    return assert(json.encode(value))
  end

  function host_api.json_decode(text)
    if text == "__workspace_spec__" then
      return {
        tabs = {
          {
            panes = {
              { cwd = "/tmp/project", domain = "main" },
            },
          },
        },
      }
    end
    local value, _, err = json.decode(text, 1, nil, nil, nil)
    if err then
      error(err, 0)
    end
    return value
  end

  function host_api.list_fonts()
    return {
      { family = "Consolas", styles = { "Regular", "Bold" } },
      { family = "Cascadia Mono", styles = { "Regular", "Italic", "Bold" } },
    }
  end

  function host_api.run_child_process(args, opts)
    recorded.child_process = { args = args, opts = opts }
    return { ok = true, args = args, opts = opts }
  end

  function host_api.run_process(cmd, args)
    recorded.process_run = { cmd = cmd, args = args }
    return { code = 0, stdout = "", stderr = "" }
  end

  function host_api.run_domain_process(domain, args, opts)
    recorded.domain_process = { domain = domain, args = args, opts = opts }
    return recorded.domain_process
  end

  function host_api.set_config(opts)
    recorded.config = opts
  end

  function host_api.reload_config()
    recorded.reload_config = recorded.reload_config + 1
    return true
  end
end

return M
