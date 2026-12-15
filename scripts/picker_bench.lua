-- Shared benchmark harness for scripts/bench-pickers.lua and scripts/bench-picker-memory.lua.
local M = {}

M.PICKERS = { "palette", "workspace" }
M.SCENARIOS = { "idle", "selection", "filter", "resize" }

function M.parse_iterations(raw)
  local iterations = tonumber(raw or "10")
  assert(
    iterations and iterations >= 2 and iterations % 2 == 0,
    "iterations must be a positive even number"
  )
  return iterations
end

function M.make_fixtures(count)
  local entries, workspaces = {}, {}
  for i = 1, count or 100 do
    entries[i] = {
      name = "command_" .. i,
      desc = "Command " .. i,
      category = "general",
      chords = {},
    }
    workspaces[i] = {
      name = "workspace " .. i,
      cwd = "/srv/project/" .. i,
      domain = "remote",
      workspace_id = i,
    }
  end
  return { entries = entries, workspaces = workspaces }
end

function M.median(values)
  table.sort(values)
  return values[math.floor(#values / 2) + 1]
end

function M.open_session(harness, picker, fixtures)
  local booted = picker == "workspace" and harness.boot_workspace_switcher() or harness.boot()
  local ui = booted.hollow.ui
  if picker == "workspace" then
    -- Callable source intentionally mirrors workspace's live provider behavior.
    harness.workspace_internal("source").items = function()
      return fixtures.workspaces
    end
  end

  local function open()
    if picker == "palette" then
      ui.command_palette.open({ entries = fixtures.entries })
    else
      ui.workspace.open_switcher()
    end
  end

  local function frame(width)
    local overlay = ui._overlay_state()
    assert(overlay[1] and overlay[1].clay == true)
    ui._layout_prepare(width, 900, 8, 19)
  end

  local function make_step(scenario)
    return function(i)
      if scenario == "selection" then
        ui.dispatch_overlay_key(i % 2 == 1 and "page_down" or "page_up", 0)
      elseif scenario == "filter" then
        ui.dispatch_overlay_key(i % 2 == 1 and "1" or "backspace", 0)
      end
      frame(scenario == "resize" and (i % 2 == 1 and 1000 or 1200) or 1200)
    end
  end

  return {
    ui = ui,
    open = open,
    frame = frame,
    make_step = make_step,
  }
end

return M
