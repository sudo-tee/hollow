local snapshots = require("hollow.term.snapshots")
local tags = require("hollow.term.tags")

local M = {}

function M.finish_run(ctx, pane_id, result, err)
  local run = ctx.pending_runs[pane_id]
  if run == nil then
    return
  end
  if err == nil then
    if not ctx.host_api.pane_exists(pane_id) or ctx.host_api.get_pane_pid(pane_id) ~= run.pid then
      err = "pane disappeared or was replaced"
    elseif ctx.now_ms() >= run.deadline then
      err = "command timed out; command was not cancelled"
    end
  end
  ctx.pending_runs[pane_id] = nil
  if err ~= nil then
    run.reject(err)
  else
    run.resolve(result)
  end
end

function M.command_started(ctx, pane_id, command, received_at_ms, received_cwd)
  local host_api = ctx.host_api
  if type(pane_id) ~= "number" or not host_api.pane_exists(pane_id) then
    return
  end

  command = type(command) == "string" and command or ""
  local pid = host_api.get_pane_pid(pane_id)
  local command_state = ctx.command_states[pane_id]
  if command_state ~= nil and command_state.pid ~= pid then
    command_state = nil
  end
  command_state = command_state or { pid = pid }
  command_state.at_prompt = false
  command_state.running = {
    command = command,
    cwd = type(received_cwd) == "string" and received_cwd or host_api.get_pane_cwd(pane_id),
    started_at_ms = type(received_at_ms) == "number" and received_at_ms or ctx.now_ms(),
  }
  ctx.command_states[pane_id] = command_state

  local run = ctx.pending_runs[pane_id]
  if run ~= nil then
    if run.started then
      M.finish_run(ctx, pane_id, nil, "command tracking interrupted by another command")
    else
      run.started = true
    end
  end

  ctx.hollow.term.set_pane_foreground_process(pane_id, command)
  ctx.hollow._emit_builtin_event("term:command_started", {
    pane_id = pane_id,
    command = command,
    cwd = command_state.running.cwd,
  })
end

function M.command_finished(ctx, pane_id, status, received_at_ms)
  local host_api = ctx.host_api
  if type(pane_id) ~= "number" or not host_api.pane_exists(pane_id) then
    return
  end

  local pid = host_api.get_pane_pid(pane_id)
  local command_state = ctx.command_states[pane_id]
  if command_state ~= nil and command_state.pid ~= pid then
    command_state = nil
  end
  command_state = command_state or { pid = pid }
  local running = command_state.running
  local finished_at_ms = type(received_at_ms) == "number" and received_at_ms or ctx.now_ms()
  local took_ms = running and math.max(0, finished_at_ms - running.started_at_ms) or nil
  status = type(status) == "number" and status or nil
  command_state.running = nil
  command_state.last = {
    command = running and running.command or nil,
    status = status,
    took_ms = took_ms,
  }
  ctx.command_states[pane_id] = command_state

  local run = ctx.pending_runs[pane_id]
  if run ~= nil and run.started then
    run.result = {
      pane_id = pane_id,
      command = run.command,
      status = status,
      took_ms = took_ms,
    }
  end

  ctx.hollow.term.set_pane_foreground_process(pane_id, nil)
  ctx.hollow._emit_builtin_event("term:command_finished", {
    pane_id = pane_id,
    command = command_state.last.command,
    status = status,
    took_ms = took_ms,
  })
end

-- Completion is delivered at the following prompt so :next() can run again.
function M.prompt_ready(ctx, pane_id)
  local host_api = ctx.host_api
  if type(pane_id) ~= "number" or not host_api.pane_exists(pane_id) then
    return
  end
  local pid = host_api.get_pane_pid(pane_id)
  local command_state = ctx.command_states[pane_id]
  if command_state == nil or command_state.pid ~= pid then
    command_state = { pid = pid }
    ctx.command_states[pane_id] = command_state
  end
  command_state.at_prompt = command_state.running == nil
  local run = ctx.pending_runs[pane_id]
  if run ~= nil and run.result ~= nil and command_state.at_prompt then
    M.finish_run(ctx, pane_id, run.result)
  end
end

function M.clear_running_command(ctx, pane_id)
  local command_state = ctx.command_states[pane_id]
  if command_state ~= nil then
    command_state.running = nil
    command_state.at_prompt = false
  end
  M.finish_run(ctx, pane_id, nil, "pane exited before command completion")
end

function M.forget_pane(ctx, pane_id)
  ctx.command_states[pane_id] = nil
  M.finish_run(ctx, pane_id, nil, "pane closed before command completion")
  -- The host also drops tags when the pane closes; this covers hosts
  -- without the tag bridge and keeps the Lua view consistent meanwhile.
  tags.write_tags(ctx, pane_id, {})
end

function M.setup(ctx)
  local hollow = ctx.hollow
  local host_api = ctx.host_api
  local term = hollow.term

  -- Array entries retain numeric pane IDs across the native JSON bridge.
  function term._export_command_states()
    local entries = {}
    for pane_id, command_state in pairs(ctx.command_states) do
      if host_api.pane_exists(pane_id) and host_api.get_pane_pid(pane_id) == command_state.pid then
        entries[#entries + 1] = {
          pane_id = pane_id,
          pid = command_state.pid,
          running = command_state.running,
          last = command_state.last,
          at_prompt = command_state.at_prompt,
        }
      end
    end
    return entries
  end

  function term._restore_command_states(entries)
    ctx.command_states = {}
    for _, entry in ipairs(entries) do
      if
        host_api.pane_exists(entry.pane_id) and host_api.get_pane_pid(entry.pane_id) == entry.pid
      then
        ctx.command_states[entry.pane_id] = {
          pid = entry.pid,
          running = entry.running,
          last = entry.last,
          at_prompt = entry.at_prompt,
        }
      end
    end
  end

  function term.run(command, opts)
    if type(command) ~= "string" or not command:match("%S") or command:find("%c") then
      error(
        "hollow.term.run(command, opts?) expects a non-empty single-line command without control characters"
      )
    end
    if opts ~= nil and type(opts) ~= "table" then
      error("hollow.term.run(command, opts?) expects opts to be a table")
    end
    opts = opts or {}
    if
      opts.pane_id ~= nil
      and (
        type(opts.pane_id) ~= "number"
        or opts.pane_id <= 0
        or opts.pane_id >= math.huge
        or opts.pane_id % 1 ~= 0
      )
    then
      error("pane_id must be a positive finite integer")
    end
    local timeout_ms = opts.timeout_ms == nil and 30000 or opts.timeout_ms
    if
      type(timeout_ms) ~= "number"
      or timeout_ms <= 0
      or timeout_ms >= math.huge
      or timeout_ms % 1 ~= 0
    then
      error("timeout_ms must be a positive finite integer")
    end

    return hollow.async.promise(function(resolve, reject)
      local ok, pane_id =
        pcall(tags.resolve_pane_id, ctx, opts.pane_id, "hollow.term.run(command, opts?)")
      if not ok then
        reject(pane_id)
        return
      end
      local pane = snapshots.pane_snapshot(ctx, pane_id)
      if ctx.pending_runs[pane_id] ~= nil then
        reject("a run is already pending for this pane")
        return
      end
      if not pane.at_prompt or pane.busy or pane.active_screen ~= "primary" then
        reject("pane is not at a known shell prompt; shell integration is required")
        return
      end

      local run = { command = command, pid = pane.pid, resolve = resolve, reject = reject }
      local deadline = ctx.now_ms() + timeout_ms
      run.deadline = deadline
      ctx.pending_runs[pane_id] = run
      ctx.command_states[pane_id].at_prompt = false
      local function poll()
        if ctx.pending_runs[pane_id] ~= run then
          return
        end
        if not host_api.pane_exists(pane_id) or host_api.get_pane_pid(pane_id) ~= run.pid then
          M.finish_run(ctx, pane_id, nil, "pane disappeared or was replaced")
        elseif ctx.now_ms() >= deadline then
          M.finish_run(ctx, pane_id, nil, "command timed out; command was not cancelled")
        else
          host_api.defer(poll, math.min(25, deadline - ctx.now_ms()))
        end
      end
      -- Register all tracking before input; native input may trigger callbacks.
      local sent, result = pcall(function()
        host_api.defer(poll, math.min(25, timeout_ms))
        return host_api.send_text_to_pane(pane_id, command .. "\r")
      end)
      if not sent or not result then
        M.finish_run(
          ctx,
          pane_id,
          nil,
          sent and "failed to send command to pane" or tostring(result)
        )
      end
    end)
  end

  function term.run_domain_process(args, domain, opts)
    if type(args) ~= "table" then
      error("hollow.term.run_domain_process(args, domain?, opts?) expects args to be a table")
    end

    if domain == nil then
      local pane = term.current_pane()
      domain = pane and pane.domain or nil
    end

    if type(domain) ~= "string" or domain == "" then
      error("hollow.term.run_domain_process(args, domain?, opts?) could not resolve a domain")
    end

    return host_api.run_domain_process(domain, args, opts)
  end

  return {
    command_started = function(pane_id, command, received_at_ms, received_cwd)
      return M.command_started(ctx, pane_id, command, received_at_ms, received_cwd)
    end,
    command_finished = function(pane_id, status, received_at_ms)
      return M.command_finished(ctx, pane_id, status, received_at_ms)
    end,
    prompt_ready = function(pane_id)
      return M.prompt_ready(ctx, pane_id)
    end,
    clear_running_command = function(pane_id)
      return M.clear_running_command(ctx, pane_id)
    end,
    forget_pane = function(pane_id)
      return M.forget_pane(ctx, pane_id)
    end,
  }
end

return M
