--- Modal — overlay shell.
---
--- Creates an overlay widget, pushes it, returns a handle with close/invalidate.

local props = require("hollow.ui.components.props")
local shared = require("hollow.ui.shared")
local hollow = _G.hollow
local ui = hollow.ui
local overlay_stack = require("hollow.state").get().ui.overlay_stack
local overlay_surface = require("hollow.ui.widgets.overlay_surface")
local host_api = require("hollow.state").get().host_api

local M = {}

--- layout_events invalidates on named events; layout_refresh_after returns a
--- delay in milliseconds (or nil) after each layout render. Both are opt-in.
--- semantic_hover opts custom hover-dependent content into snapshot rebuilds;
--- ordinary hover paint stays native through hover_bg. Consumed events also rebuild.
---@param spec HollowUiModalSpec
---@return HollowUiModalHandle|nil
function M.modal(spec)
  -- Exclusivity protects unfinished dialogs, not every surface using this shell.
  -- Stackable tools may be suspended by another overlay without losing state.
  for _, existing in ipairs(overlay_stack) do
    if existing._exclusive then
      return nil
    end
  end

  require("hollow.ui.widgets.menu").close()
  -- An externally opened dialog supersedes an in-flight leader sequence.
  if hollow.keymap.cancel then
    hollow.keymap.cancel()
  end

  local theme
  if type(spec.theme) == "table" then
    theme = spec.theme
  else
    theme = shared.widget_theme(spec.theme or "default")
  end

  local state = {
    hovered_id = nil,
  }

  local widget
  -- Deferred callbacks cannot be cancelled by the host. The slot is cleared
  -- on unmount so pending callbacks never retain the widget or its closures.
  local timer = { generation = 0 }
  local listeners = {}
  local function invalidate()
    if not timer.widget then
      return
    end
    local surface = timer.widget._layout_surface
    if surface then
      surface:invalidate()
    end
    -- Repaint only; pane geometry is unaffected by overlay content.
    if type(host_api.request_redraw) == "function" then
      host_api.request_redraw()
    elseif type(host_api.request_layout_refresh) == "function" then
      host_api.request_layout_refresh()
    end
  end
  local function schedule(delay)
    if not timer.widget or type(delay) ~= "number" or delay <= 0 then
      return
    end
    local now = hollow.util.host_now_ms(host_api)
    local deadline = now + math.max(1, math.ceil(delay))
    if timer.deadline and timer.deadline <= deadline then
      return
    end
    timer.generation = timer.generation + 1
    timer.deadline = deadline
    local generation = timer.generation
    host_api.defer(function()
      if not timer.widget or timer.generation ~= generation then
        return
      end
      timer.deadline = nil
      invalidate()
    end, math.max(1, math.ceil(delay)))
  end
  widget = ui.overlay.new({
    render = spec.render,
    on_mount = spec.on_mount,
    on_unmount = function()
      timer.widget = nil
      timer.generation = timer.generation + 1
      timer.deadline = nil
      for _, listener in ipairs(listeners) do
        hollow.events.off(listener)
      end
      listeners = {}
      if spec.on_unmount then
        spec.on_unmount()
      end
    end,
    on_key = function(key, mods)
      if spec.keys then
        local consumed = spec.keys(key, mods)
        if widget._layout_surface and consumed then
          widget._layout_surface:invalidate()
        end
        return consumed
      end
      return false
    end,
    on_event = function(name, payload)
      local surface = widget._layout_surface
      if surface and payload and payload.id then
        local local_id = surface:local_id(payload.id)
        payload = hollow.util.clone_value(payload)
        payload.id = local_id
      end
      if name == "overlay:hover" then
        state.hovered_id = payload and payload.id or nil
      elseif name == "overlay:leave" then
        state.hovered_id = nil
      end
      if
        surface
        and spec.semantic_hover
        and (name == "overlay:hover" or name == "overlay:leave")
      then
        surface:invalidate()
      end

      local consumed = spec.on_event and spec.on_event(name, payload)
      if consumed then
        invalidate()
      elseif surface and name == "overlay:click" then
        surface:invalidate()
      end
      local scroll_delta = payload and payload.delta or 0
      if name == "overlay:scroll" and scroll_delta ~= 0 and not consumed and spec.keys then
        spec.keys(scroll_delta < 0 and "arrow_down" or "arrow_up", 0)
      end
    end,
    width = type(spec.width) == "function" and spec.width() or spec.width,
    height = spec.height,
    max_height = spec.max_height,
    chrome = spec.chrome or shared.theme_overlay_chrome(theme),
    align = spec.align or "center",
    backdrop = spec.backdrop,
  })

  widget._palette = theme
  widget._theme_backdrop = spec.theme_backdrop == true
  widget._modal = true
  widget._exclusive = spec.exclusive ~= false
  widget._pass_keys = spec.pass_unhandled_keys == true
  widget._layout_live = spec.layout_live == true
  widget._layout_surface = overlay_surface.create(widget, {
    label = spec.title or "Confirmation",
    inset = spec.center_content and "modal_centered" or "modal",
    render = function(ctx)
      return spec.render(theme, state, ctx)
    end,
    after_panel = function(ctx, panel, preferred_height, surface)
      if spec.layout_refresh_after then
        schedule(spec.layout_refresh_after())
      end
      if type(spec.width) == "function" then
        surface.frame.width = shared.normalize_overlay_size(spec.width())
      end
      if preferred_height and not shared.normalize_overlay_size(spec.height) then
        surface.frame.height = (preferred_height + panel.padding.top + panel.padding.bottom)
          / props.cell_h(ctx)
      end
    end,
  })
  timer.widget = widget
  for _, name in ipairs(spec.layout_events or {}) do
    listeners[#listeners + 1] = hollow.events.on(name, invalidate)
  end
  ui.overlay.push(widget)

  local handle = {
    widget = widget,
    close = function()
      ui.close_overlay_widget(widget)
    end,
    invalidate = invalidate,
    schedule_refresh = schedule,
  }

  return handle
end

return M
