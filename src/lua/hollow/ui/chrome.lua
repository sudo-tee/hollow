local box = require("hollow.ui.style.box")
local color = require("hollow.color")
local list_row_styles = require("hollow.ui.recipes.list_row")
local palettes = require("hollow.ui.palettes")
local panel_styles = require("hollow.ui.recipes.panel")
local sheet = require("hollow.ui.style.sheet")
local tokens = require("hollow.ui.style.tokens")

local M = {}

local resolve_color = tokens.resolve_color
local merge_into = sheet.merge_into

local OVERLAY_ALIGN_ALIASES = {
  right = "top_right",
  left = "top_left",
  bottom = "bottom_center",
  top = "top_center",
  centre = "center",
  middle = "center",
}

local ALLOWED_OVERLAY_ALIGN = {
  center = true,
  top_left = true,
  top_center = true,
  top_right = true,
  left_center = true,
  right_center = true,
  bottom_left = true,
  bottom_center = true,
  bottom_right = true,
}

local DEFAULT_BACKDROP = { color = "#000000", alpha = 170 }

--- Normalize row paint while retaining legacy aliases as final overrides.
--- Rows have their own boxes; only text properties are inherited by children.
local ROW_STYLE_FIELDS = { fg = true, bg = true, bold = true, radius = true, hover = true }

local function validate_row_style(style)
  for key, value in pairs(style or {}) do
    if not ROW_STYLE_FIELDS[key] then
      error("hollow.ui: unsupported row style field " .. tostring(key))
    elseif key == "hover" and type(value) == "table" then
      validate_row_style(value)
    end
  end
end

function M.attach(target)
  ---@generic T: table
  ---@overload fun(style: nil, palette: HollowUiTheme): HollowUiNodeStyle
  ---@param style T
  ---@param palette HollowUiTheme
  ---@return T
  target.resolve_tokens = tokens.resolve

  ---@vararg HollowStyleLayer
  ---@return HollowUiNodeStyle
  target.merge_styles = sheet.merge

  target.normalize_hex_color = color.normalize_hex_color

  -- Span padding keeps fractional pixels; surfaces floor (see normalize_surface_style).
  ---@param value any
  ---@return { top: number, right: number, bottom: number, left: number }
  function target.normalize_segment_padding(value)
    return box.normalize(value)
  end

  --- Existing event owners supply selection; hover is looked up in one place.
  ---@param hover_state? {hovered_id?: string}
  ---@param id? string
  ---@param selected? boolean
  ---@return HollowUiNodeState
  function target.node_state(hover_state, id, selected)
    return {
      selected = selected == true,
      hovered = type(id) == "string"
        and id ~= ""
        and hover_state ~= nil
        and hover_state.hovered_id == id,
    }
  end

  ---@param row HollowUiRow
  ---@param palette HollowUiTheme
  ---@param hovered_id? string
  ---@return HollowUiNodeStyle|nil
  function target.resolve_row_style(row, palette, hovered_id)
    if row.style == nil and row.variant == nil then
      return nil
    end
    validate_row_style(row.style)
    palette = row.theme or palette
    local visual_state = target.node_state({ hovered_id = hovered_id }, row.id, row.selected)
    visual_state.hovered = row.hoverable ~= false and visual_state.hovered
    local style = row.variant
        and list_row_styles(palette, {
          variant = row.variant,
          hovered = visual_state.hovered,
          selected = visual_state.selected,
        }).root
      or {}
    style = target.merge_styles(style, row.style)
    if visual_state.hovered and type(row.style) == "table" and type(row.style.hover) == "table" then
      merge_into(style, row.style.hover)
    end
    if row.fill_bg ~= nil then
      style.bg = row.fill_bg
    end
    if row.fill_radius ~= nil then
      style.radius = row.fill_radius
    end
    return target.resolve_tokens(style, palette)
  end

  ---@param style any
  ---@param hovered_id any
  ---@return any
  function target.apply_hover(style, hovered_id)
    if type(style) ~= "table" or type(style.id) ~= "string" or style.id == "" then
      return style
    end
    if style.id ~= hovered_id or type(style.hover) ~= "table" then
      return style
    end
    return target.merge_styles(style, style.hover)
  end

  ---@param value any
  ---@return string
  function target.normalize_overlay_align(value)
    if type(value) ~= "string" then
      return "center"
    end

    local normalized = value:lower():gsub("[%s%-]", "_")
    normalized = OVERLAY_ALIGN_ALIASES[normalized] or normalized
    return ALLOWED_OVERLAY_ALIGN[normalized] and normalized or "center"
  end

  ---@param value any
  ---@return HollowUiThemeBackdrop|nil
  function target.normalize_overlay_backdrop(value)
    if value == nil or value == false then
      return nil
    end

    if value == true then
      return { color = DEFAULT_BACKDROP.color, alpha = DEFAULT_BACKDROP.alpha }
    end

    if color.is_hex_color(value) then
      return { color = value, alpha = DEFAULT_BACKDROP.alpha }
    end

    if type(value) == "table" then
      local c = color.normalize_hex_color(value.color or value.bg, "#000000")
      local alpha = tonumber(value.alpha)
      if alpha == nil then
        alpha = DEFAULT_BACKDROP.alpha
      end
      alpha = math.max(0, math.min(255, math.floor(alpha)))
      local backdrop = { color = c, alpha = alpha }
      if value.dismiss_on_click == false then
        backdrop.dismiss_on_click = false
      end
      return backdrop
    end

    return nil
  end

  ---@param value any
  ---@return integer|nil
  function target.normalize_overlay_size(value)
    local number_value = tonumber(value)
    if number_value == nil then
      return nil
    end

    number_value = math.floor(number_value)
    return number_value >= 1 and number_value or nil
  end

  ---@param value HollowUiSurfacePaint|HollowUiNodeStyle|nil
  ---@param palette? HollowUiTheme
  ---@return HollowUiSurfacePaint|nil
  function target.normalize_surface_style(value, palette)
    if type(value) ~= "table" then
      return nil
    end
    local source = palette and target.resolve_tokens(value, palette) or value
    local result = {}
    for _, key in ipairs(tokens.COLOR_FIELDS) do
      result[key] = color.normalize_hex_color(source[key], nil)
    end
    for _, key in ipairs({ "radius", "close_radius" }) do
      local px = box.px(source[key], 0, true)
      if px > 0 then
        result[key] = px
      end
    end
    for _, key in ipairs({ "padding", "margin" }) do
      local normalized = box.normalize(source[key], true)
      if not box.is_empty(normalized) then
        result[key] = normalized
      end
    end
    if source.border_size ~= nil then
      result.border_size = box.px(source.border_size, 1, true)
    end
    local alpha = tonumber(source.alpha)
    if alpha and alpha == alpha and alpha ~= math.huge and alpha ~= -math.huge then
      result.alpha = math.max(0, math.min(255, math.floor(alpha)))
    end
    if source.bold == true then
      result.bold = true
    end
    if type(source.id) == "string" and source.id ~= "" then
      result.id = source.id
    end
    return next(result) and result or nil
  end

  ---@param value any
  ---@return HollowUiChrome|nil
  function target.normalize_overlay_chrome(value, palette)
    local surface = target.normalize_surface_style(value, palette)
    if not surface then
      return nil
    end
    local chrome = {
      bg = surface.bg,
      border = surface.border,
      alpha = surface.alpha,
      radius = surface.radius,
      padding = surface.padding,
      margin = surface.margin,
    }
    if surface.border_size ~= nil or surface.border ~= nil then
      chrome.border_size = surface.border_size or 1
    end
    return next(chrome) and chrome or nil
  end

  --- The same row paint contract is consumed by overlay and sidebar adapters.
  function target.serialize_row_paint(row, palette, hovered_id)
    palette = row.theme or palette
    local paint = target.resolve_row_style(row, palette, hovered_id)
    local result = {
      fill_bg = paint and paint.bg or row.fill_bg,
      fill_radius = paint and paint.radius or row.fill_radius,
      divider = row.divider,
      hover_bg = palette.hover_bg,
      scrollbar_track = row.scrollbar_track == true,
      scrollbar_thumb = row.scrollbar_thumb == true,
      scrollbar_id = row.scrollbar_id,
      scrollbar_thumb_ratio = row.scrollbar_thumb_ratio,
      scrollbar_thumb_size = row.scrollbar_thumb_size,
      scrollbar_track_color = row.scrollbar_track_color,
      scrollbar_thumb_color = row.scrollbar_thumb_color,
    }
    local defaults = list_row_styles(palette, {
      variant = row.variant,
      selected = row.selected,
    }).raw_paint
    if row.accent_bar ~= nil then
      result.accent_bar = row.accent_bar
    else
      result.accent_bar = defaults.accent_bar
    end
    if result.scrollbar_track and result.scrollbar_track_color == nil then
      result.scrollbar_track_color = defaults.scrollbar_track_color
    end
    if result.scrollbar_track and result.scrollbar_thumb_color == nil then
      result.scrollbar_thumb_color =
        tokens.resolve_color("parts.scrollbar.thumb", "scrollbar.thumb", palette, true)
    end
    -- Legacy color aliases remain literal-or-token inputs at this boundary.
    for _, key in ipairs({
      "fill_bg",
      "accent_bar",
      "divider",
      "scrollbar_track_color",
      "scrollbar_thumb_color",
    }) do
      local value = result[key]
      if type(value) == "string" then
        result[key] = resolve_color(value, key, palette)
      end
    end
    return result, paint
  end

  function target.sidebar_surface_style(style, palette)
    for key in pairs(style or {}) do
      if key ~= "fg" and key ~= "bg" and key ~= "border" and key ~= "alpha" then
        error("hollow.ui: unsupported sidebar surface field " .. tostring(key))
      end
    end
    local base = palette.parts and palette.parts.sidebar or {}
    return target.normalize_surface_style(target.merge_styles(base, style), palette)
  end

  function target.tab_fallback_style(active, palette)
    local part = palette.parts and palette.parts.tab or {}
    local style = target.merge_styles(active and part.active or part.inactive)
    style.selection_accent = part.selection_accent
    return target.normalize_surface_style(style, palette)
  end

  ---@param theme HollowUiTheme
  ---@param border HollowColor|nil
  ---@param border_size integer|nil
  ---@return HollowUiChrome|nil
  function target.theme_overlay_chrome(theme, border, border_size)
    local function build()
      local style = target.merge_styles(panel_styles(theme).root, {
        radius = theme.radius,
        padding = theme.padding,
        margin = theme.margin,
      })
      style.border = border or style.border
      style.border_size = border_size
      style.alpha = 255
      return target.normalize_overlay_chrome(style, theme)
    end
    local chrome = build()
    palettes.register_live_chrome(chrome, build)
    return chrome
  end
end

M.attach(M)

return M
