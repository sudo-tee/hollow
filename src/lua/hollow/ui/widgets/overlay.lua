local overlay_surface = require("hollow.ui.widgets.overlay_surface")
local shared = require("hollow.ui.shared")
local theme_api = require("hollow.theme")
local util = require("hollow.util")
local widget_core = require("hollow.ui.widgets.core")

---@type Hollow
local hollow = _G.hollow
local state = require("hollow.state").get()
---@type HollowUi
local ui = hollow.ui
local overlay_stack = state.ui.overlay_stack

ui.overlay = ui.overlay or {}

local function backdrop_for(widget)
  local palette = widget._palette or shared.palette(widget._kind or "all")
  if widget._theme_backdrop then
    return shared.normalize_overlay_backdrop(palette.backdrop)
  end
  return shared.normalize_overlay_backdrop(widget.backdrop)
end

---@param widget HollowUiWidget
---@return HollowUiOverlaySerializedWidget
local function serialize_overlay_widget(widget)
  return {
    clay = true,
    layout = widget._layout_snapshot,
    stack_context = widget._notify and "notification" or (widget._modal and "modal" or "overlay"),
    backdrop = backdrop_for(widget),
  }
end

function ui._dismiss_overlay_backdrop(surface_id)
  for _, widget in ipairs(overlay_stack) do
    local surface = widget._layout_surface
    if surface and surface.id == surface_id then
      local backdrop = backdrop_for(widget)
      if backdrop and backdrop.dismiss_on_click ~= false then
        -- Use the built-in cancellation path so callbacks and notification
        -- state are updated just as they are on Escape.
        if (widget._modal or widget._notify) and widget.on_key then
          widget.on_key("escape", "")
        end
        ui.close_overlay_widget(widget)
        if type(state.host_api.request_redraw) == "function" then
          state.host_api.request_redraw()
        end
      end
      return
    end
  end
end

function ui._expire_overlays()
  local now = util.host_now_ms(state.host_api)

  local menu = overlay_stack[#overlay_stack]
  if
    menu
    and menu._layout_surface
    and (menu._layout_surface.id == ui._menu_surface_id or menu._layout_surface.id == ui._submenu_surface_id)
    and menu._layout_visible
    and not menu._layout_visible()
  then
    require("hollow.ui.widgets.menu").close()
  end
  for index = #overlay_stack, 1, -1 do
    local widget = overlay_stack[index]
    if type(widget and widget._expires_at) == "number" and widget._expires_at <= now then
      ui.close_overlay_widget(widget)
    end
  end
end

---@param opts HollowUiWidgetOptions
function ui.overlay.new(opts)
  local on_event = opts.on_event
  local widget
  opts.on_event = function(name, payload)
    if name == "overlay:click" and payload and payload.id and widget._layout_surface then
      widget._layout_surface:dispatch(payload.id)
    end
    if on_event then
      return on_event(name, payload)
    end
  end
  widget = ui.new_widget("overlay", opts)
  return widget
end

---@param widget HollowUiWidget
function ui.overlay.push(widget)
  if not widget._layout_surface then
    widget._layout_surface = overlay_surface.create(widget)
  end
  -- Passive overlays (toasts, previews) slide under an open menu so it keeps
  -- keys and stays on top; modals close the menu before pushing.
  local position = #overlay_stack + 1
  if ui._menu_surface_id then
    local id = widget._layout_surface.id
    if id ~= ui._menu_surface_id and id ~= ui._submenu_surface_id then
      for index, existing in ipairs(overlay_stack) do
        local surface = existing._layout_surface
        if surface and surface.id == ui._menu_surface_id then
          position = index
          break
        end
      end
    end
  end
  table.insert(overlay_stack, position, widget)
  widget_core.mount_widget(widget)
end

---@return HollowUiWidget|nil
function ui.overlay.pop()
  local widget = table.remove(overlay_stack)
  widget_core.unmount_widget(widget)
  return widget
end

function ui.overlay.clear()
  while #overlay_stack > 0 do
    ui.overlay.pop()
  end
end

function ui.overlay.depth()
  return #overlay_stack
end

---@param widget HollowUiWidget
---@return HollowUiWidget|nil
function ui.overlay.remove(widget)
  return ui.close_overlay_widget(widget)
end

function ui.resolve_theme(kind)
  return theme_api.resolve_widget(kind)
end

function ui._overlay_state()
  if #overlay_stack == 0 then
    return nil
  end

  return hollow
    .tbl(overlay_stack)
    :map(function(w)
      return serialize_overlay_widget(w)
    end)
    :get()
end
