-- Unsafe pastes are already blocked natively, which holds the text per pane.
-- This dialog only answers by pane and generation; the text never reaches Lua.
local hollow = _G.hollow
local ui = hollow.ui
local host = require("hollow.state").get().host_api
local confirmation = require("hollow.ui.widgets.terminal_confirmation")
local M = {}
local active, request

local reasons = {
  newline = "It contains line breaks and the program has not enabled bracketed paste, so each line may run as a command.",
  terminator = "It contains a bracketed-paste end sequence that could make the program run the rest as commands.",
}

local function answer_request(req, allow)
  return host.paste_confirm(req.pane_id, req.generation, allow)
end

local function describe(req)
  local size = req.bytes < 1024 and string.format("%d bytes", req.bytes)
    or string.format("%.1f KiB", req.bytes / 1024)
  return string.format(
    "%s\n\nPasting %d line%s (%s). Set paste_protection = false to skip this check.",
    reasons[req.reason] or reasons.newline,
    req.lines,
    req.lines == 1 and "" or "s",
    size
  )
end

local function warn_blocked()
  ui.notify.warn("Unsafe terminal paste rejected.", { title = "Paste blocked" })
end

function M.open(req)
  -- Context-menu pastes may target a visible pane other than the focused one;
  -- native confirmation rechecks visibility and window focus.
  if not host.pane_exists(req.pane_id) or not ui.is_focused() then
    answer_request(req, false)
    return nil
  end
  if active then
    -- Native code replaced the held text; show the newest blocked paste.
    request = req
    return active
  end
  request = req
  local handle = confirmation.open({
    title = "Paste anyway?",
    body = function()
      return describe(request)
    end,
    deny_id = "paste_confirm:cancel",
    deny_text = "Cancel",
    allow_id = "paste_confirm:allow",
    allow_text = "Paste anyway",
    answer = function(allow)
      return answer_request(request, allow)
    end,
    after_answer = function(allow, ok)
      if allow and not ok then
        ui.notify.error("Paste failed: the pane changed or lost focus.")
      end
    end,
    on_unmount = function(answered)
      local req = request
      active, request = nil, nil
      if not answered then
        answer_request(req, false)
      end
    end,
  })
  if not handle then
    -- Do not replace or queue behind an unfinished exclusive dialog.
    request = nil
    answer_request(req, false)
    warn_blocked()
    return nil
  end
  active = handle
  return handle
end

function M.setup()
  hollow.events.on("term:paste_blocked", function(event)
    if type(event.pane_id) == "number" and type(event.generation) == "number" then
      M.open({
        pane_id = event.pane_id,
        generation = event.generation,
        bytes = event.bytes or 0,
        lines = event.lines or 1,
        reason = event.reason,
      })
    end
  end)
  hollow.events.on("term:pane_focused", function(event)
    if active and (not event.pane or event.pane.id ~= request.pane_id) then
      active.close()
    end
  end)
  hollow.events.on("term:pane_closed", function(event)
    if active and event.pane and event.pane.id == request.pane_id then
      active.close()
    end
  end)
  hollow.events.on("window:blurred", function()
    if active then
      active.close()
    end
  end)
end

return M
