local color = require("hollow.color")
local state = require("hollow.state").get()
local theme_api = require("hollow.theme")
local util = require("hollow.util")

local M = {}

local palettes = {}
local cached_bar_palette
local palette_generation = 0

-- Open widgets keep palette/chrome references. Refresh their contents on theme
-- changes, without retaining closed widgets or resolving a theme per span.
local live_palettes = setmetatable({}, { __mode = "k" })
local live_chrome = setmetatable({}, { __mode = "k" })

local function replace_contents(target, source)
  for key in pairs(target) do
    if source[key] == nil then
      target[key] = nil
    end
  end
  for key, value in pairs(source) do
    if type(value) == "table" and type(target[key]) == "table" then
      replace_contents(target[key], value)
    else
      target[key] = util.clone_value(value)
    end
  end
end

local function build_widget_palette(spec)
  local palette = theme_api.resolve_widget(spec.kind)
  if spec.decorate then
    spec.decorate(palette)
  end
  util.merge_tables(palette, util.clone_value(spec.overrides))
  if
    spec.overrides.button_emphasis_bg == nil
    and (spec.overrides.selected_bg ~= nil or spec.overrides.panel_bg ~= nil)
  then
    palette.button_emphasis_bg =
      color.brighten_hex_color(palette.selected_bg, 0.25, palette.panel_bg)
  end
  if
    spec.overrides.kbd_fg == nil and (spec.overrides.fg ~= nil or spec.overrides.hover_bg ~= nil)
  then
    palette.kbd_fg = color.blend_hex_color(palette.fg, palette.hover_bg, 0.4, palette.fg)
  end
  return palette
end

function M.register_live_chrome(chrome, build)
  if chrome then
    live_chrome[chrome] = build
  end
end

function M.attach(target)
  function target.widget_theme(kind, overrides, decorate)
    local spec = {
      kind = kind,
      overrides = type(overrides) == "table" and util.clone_value(overrides) or {},
      decorate = decorate,
    }
    local palette = build_widget_palette(spec)
    live_palettes[palette] = spec
    return palette
  end

  function target.invalidate_palettes()
    palette_generation = palette_generation + 1
    palettes = {}
    cached_bar_palette = nil
    for palette, spec in pairs(live_palettes) do
      replace_contents(palette, build_widget_palette(spec))
    end
    for chrome, build in pairs(live_chrome) do
      replace_contents(chrome, build() or {})
    end
  end

  function target.palette_generation()
    return palette_generation
  end

  ---@param kind string|nil
  ---@return HollowUiTheme
  function target.palette(kind)
    kind = kind or "all"
    if not palettes[kind] then
      palettes[kind] = theme_api.resolve_widget(kind)
    end
    return palettes[kind]
  end

  ---@return HollowResolvedTheme
  function target.resolve_theme()
    local values = type(state.config.values) == "table" and state.config.values or {}
    local resolved = type(values.resolved_theme) == "table" and values.resolved_theme or nil
    if resolved ~= nil then
      return resolved
    end

    local theme_value = values.theme
    if type(theme_value) == "string" and theme_value ~= "" then
      local ok, loaded = pcall(theme_api.get, theme_value)
      if ok then
        return loaded
      end
      return theme_api.create()
    end

    if type(theme_value) == "table" then
      return theme_api.create({
        terminal = theme_value.terminal,
        ui = theme_value.ui,
        palette = theme_value.palette,
      })
    end

    return theme_api.create()
  end

  ---@return HollowUiTheme
  function target.bar_palette()
    if not cached_bar_palette then
      local ui = target.resolve_theme().ui
      local tabs = ui.tab_bar
      cached_bar_palette = util.clone_value(target.palette("all"))
      local bar = {
        bar_bg = ui.top_bar.background,
        bar_fg = ui.status.fg,
        status_bg = ui.status.bg,
        status_fg = ui.status.fg,
        tab_bar_bg = tabs.background,
        tab_active_fg = tabs.active_tab.fg,
        tab_active_bg = tabs.active_tab.bg,
        tab_inactive_fg = tabs.inactive_tab.fg,
        tab_inactive_bg = tabs.inactive_tab.bg,
        tab_hover_fg = tabs.hover_tab.fg,
        tab_hover_bg = tabs.hover_tab.bg,
        accent = ui.accent,
        warm = ui.warm,
      }
      for key, value in pairs(bar) do
        cached_bar_palette[key] = value
      end
    end
    return cached_bar_palette
  end

  ---@return { height: integer, background: string|nil }
  function target.resolve_topbar_theme()
    local top_bar = target.resolve_theme().ui.top_bar or {}
    return {
      height = tonumber(top_bar.height) or 22,
      background = color.normalize_hex_color(top_bar.background, nil),
    }
  end

  -- Shared by the workspace selector and activity workspace pills.
  ---@param name string
  ---@param custom_fn? fun(name: string): HollowUiColorPair
  ---@return HollowUiColorPair
  function target.workspace_colors(name, custom_fn)
    if custom_fn then
      return custom_fn(name)
    end
    local theme = target.resolve_theme()
    local hash = 0
    for index = 1, #name do
      hash = (hash * 31 + name:byte(index)) % 2147483647
    end
    -- Golden angle (~222.5deg) for maximal hue distance between workspaces.
    local hue = ((hash / 2147483647) * 360 + 222.5) % 360
    local dark = color.hex_luminance(theme.palette.background) < 128
    local bg = color.hex_from_hsl(hue, 0.3, dark and 0.22 or 0.68)
    return {
      bg = bg,
      fg = color.contrast_hex_color(bg, 0.45, theme.palette.foreground),
      -- Same hue, readable as text on the theme background.
      accent = color.hex_from_hsl(hue, 0.5, dark and 0.68 or 0.38),
    }
  end
end

M.attach(M)

return M
