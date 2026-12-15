local M = {}

local function valid_session_id(session_id)
  return type(session_id) == "string"
    and #session_id > 0
    and #session_id <= 128
    and not session_id:find("\0", 1, true)
end

local function session_request(host_api, name, fields, opts, callback)
  if opts.domain ~= nil and (type(opts.domain) ~= "string" or opts.domain == "") then
    error(name .. " expects opts.domain to be a non-empty string")
  end
  fields.domain = opts.domain
  -- Results arrive as a command response; flatten it for Lua callers.
  return host_api.term_session_request(fields, function(response)
    local result = type(response.payload) == "table" and response.payload or {}
    result.success = response.success
    if not response.success then
      result.status = response.status
      result.error = result.error or response.error
    end
    callback(result)
  end)
end

function M.setup(ctx)
  local hollow = ctx.hollow
  local host_api = ctx.host_api
  local term = hollow.term

  function term.attach_session(session_id, opts)
    if not valid_session_id(session_id) then
      error(
        "hollow.term.attach_session(session_id, opts) expects a non-empty session_id of at most 128 bytes without NUL"
      )
    end
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.attach_session(session_id, opts) expects opts to be a table or nil")
    end
    opts = opts or {}
    if opts.domain ~= nil and type(opts.domain) ~= "string" then
      error("hollow.term.attach_session(session_id, opts) expects opts.domain to be a string")
    end
    if opts.name ~= nil and type(opts.name) ~= "string" then
      error("hollow.term.attach_session(session_id, opts) expects opts.name to be a string")
    end
    if opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
      error(
        "hollow.term.attach_session(session_id, opts) expects opts.on_complete to be a function"
      )
    end
    if
      opts.trace_intent ~= nil
      and opts.trace_intent ~= "open"
      and opts.trace_intent ~= "restore"
      and opts.trace_intent ~= "recover"
    then
      error(
        "hollow.term.attach_session(session_id, opts) expects opts.trace_intent to be open, restore, or recover"
      )
    end
    if opts.resume_approvals ~= nil and opts.trace_intent ~= "recover" then
      error("hollow.term.attach_session: resume approvals require recovery")
    end
    local queued = host_api.attach_session({
      session_id = session_id,
      trace_intent = opts.trace_intent,
      domain = opts.domain,
      name = opts.name,
      on_complete = opts.on_complete,
      resume_approvals_json = opts.resume_approvals and hollow.json.encode(opts.resume_approvals),
    })
    if queued == false then
      error("hollow.term.attach_session: could not queue attachment")
    end
  end

  function term.list_sessions(opts)
    local name = "hollow.term.list_sessions(opts)"
    if type(opts) ~= "table" or type(opts.on_complete) ~= "function" then
      error(name .. " expects opts.on_complete to be a function")
    end
    return session_request(host_api, name, { kind = "session_list" }, opts, opts.on_complete)
  end

  -- Explicit internal query: argv can contain secrets and isn't in list_sessions.
  function term._resume_candidates(session_id, opts)
    local name = "hollow.term._resume_candidates(session_id, opts)"
    if
      not valid_session_id(session_id)
      or type(opts) ~= "table"
      or type(opts.on_complete) ~= "function"
    then
      error(name .. " expects a session ID and an on_complete callback")
    end
    return session_request(
      host_api,
      name,
      { kind = "resume_candidates", session = session_id },
      opts,
      opts.on_complete
    )
  end

  function term.kill_session(session_id, opts)
    local name = "hollow.term.kill_session(session_id, opts)"
    if not valid_session_id(session_id) then
      error(name .. " expects a non-empty session_id of at most 128 bytes without NUL")
    end
    if opts ~= nil and type(opts) ~= "table" then
      error(name .. " expects opts to be a table or nil")
    end
    opts = opts or {}
    if opts.on_complete ~= nil and type(opts.on_complete) ~= "function" then
      error(name .. " expects opts.on_complete to be a function")
    end
    return session_request(
      host_api,
      name,
      { kind = "session_kill", session = session_id },
      opts,
      opts.on_complete or function() end
    )
  end
end

return M
