local chrome = require("hollow.ui.chrome")
local color = require("hollow.color")
local palettes = require("hollow.ui.palettes")
local tokens = require("hollow.ui.style.tokens")
local util = require("hollow.util")

local hollow = _G.hollow
local resolve_color = tokens.resolve_color

local M = {}

local SPAN_NODE_TYPES = {
  span = true,
  spacer = true,
  icon = true,
  group = true,
}

---@param value any
---@return HollowUiNodeStyle|nil
local function optional_table(value)
  return type(value) == "table" and value or nil
end

---@param base HollowUiNodeStyle|nil
---@param overlay HollowUiNodeStyle|nil
---@return HollowUiNodeStyle
local function merged_clone(base, overlay)
  local result = util.clone_value(base or {})
  if type(overlay) == "table" then
    util.merge_tables(result, overlay)
  end
  return result
end

---@param text string
---@param style HollowUiNodeStyle
---@param out HollowUiFlatNode[]
local function push_flat_text(text, style, out)
  out[#out + 1] = { text = text, style = style }
end

---@param node HollowUiRenderableNode
---@param inherited_style HollowUiNodeStyle
---@param out HollowUiFlatNode[]
local function flatten_node(node, inherited_style, out)
  local node_type = node._type

  if node_type == "group" then
    local merged_style = merged_clone(inherited_style, optional_table(node.style))
    M.flatten_span_nodes(node.children or {}, merged_style, out)
    return
  end

  if node_type == "spacer" then
    out[#out + 1] = { text = " ", spacer = true, style = util.clone_value(inherited_style or {}) }
    return
  end

  if node_type == "icon" then
    push_flat_text(node.name or "", merged_clone(inherited_style, optional_table(node.style)), out)
    return
  end

  if node_type == "span" then
    push_flat_text(node.text or "", merged_clone(inherited_style, optional_table(node.style)), out)
  end
end

---@param value any
---@return HollowUiNodeStyle|HollowHexColor|nil
local function resolve_segment_style(value)
  if type(value) == "table" and type(value.style) == "table" then
    return value.style
  end

  return value
end

---@param rendered any
---@return HollowUiRows
function M.normalize_widget_rows(rendered)
  if rendered == nil then
    return {}
  end

  if type(rendered) ~= "table" then
    error("widget render() must return ui.row() or ui.column()")
  end

  if rendered._type == "row" then
    return { rendered }
  end

  if rendered._type == "column" then
    return rendered.children
  end

  error("widget render() must return ui.row() or ui.column()")
end

---@param value any
---@return boolean
function M.is_span_node(value)
  return type(value) == "table" and SPAN_NODE_TYPES[value._type] == true
end

---@param value any
---@return boolean
function M.is_text_shorthand(value)
  if type(value) ~= "table" or value._type ~= nil then
    return false
  end

  return type(value[1]) == "string" and table.maxn(value) == 1
end

---@param value any
---@return HollowUiSpanNode
function M.normalize_text_shorthand(value)
  if type(value) ~= "table" then
    return { _type = "span", text = tostring(value or "") }
  end

  local style = optional_table(value.style) and util.clone_value(value.style) or nil
  for key, entry in pairs(value) do
    if type(key) ~= "number" and key ~= "_type" and key ~= "text" and key ~= "style" then
      style = style or {}
      style[key] = entry
    end
  end

  return { _type = "span", text = value[1] or value.text or "", style = style }
end

---@param value any
---@return boolean
function M.is_inline_node(value)
  return M.is_span_node(value) or M.is_text_shorthand(value)
end

local function unexpected(child, label, index)
  local kind = type(child) == "table" and child._type or type(child)
  error(string.format("%s: unexpected %q node at child %d", label, tostring(kind), index))
end

local function collect(list, accept, label, out, strict)
  for i = 1, table.maxn(list) do
    local child = list[i]
    local kind = type(child)
    if child == nil or kind == "boolean" then
      -- Skip conditional children.
    elseif kind == "table" and child._type == nil and not M.is_text_shorthand(child) then
      collect(child, accept, label, out, strict)
    else
      accept(child, out, label, i, strict)
    end
  end
  return out
end

local function accept_inline(child, out, label, index, strict)
  local kind = type(child)
  if kind == "string" or kind == "number" then
    out[#out + 1] = { _type = "span", text = tostring(child) }
  elseif M.is_span_node(child) then
    out[#out + 1] = child
  elseif M.is_text_shorthand(child) then
    out[#out + 1] = M.normalize_text_shorthand(child)
  elseif strict then
    unexpected(child, label, index)
  else
    out[#out + 1] = { _type = "span", text = tostring(child) }
  end
end

local function accept_row(child, out, label, index)
  if type(child) == "table" and child._type == "row" then
    out[#out + 1] = child
  elseif type(child) == "table" and child._type == "column" then
    collect(child.children or {}, accept_row, label, out, true)
  else
    unexpected(child, label, index)
  end
end

---@param list table
---@param label string
---@param strict boolean|nil
---@return HollowUiRenderableNode[]
function M.collect_inline(list, label, strict)
  return collect(list, accept_inline, label, {}, strict)
end

---@param list table
---@param label string
---@return HollowUiRowNode[]
function M.collect_rows(list, label)
  return collect(list, accept_row, label, {}, true)
end

---@param value any
---@return HollowUiRenderableNode[]
function M.normalize_inline_nodes(value)
  return M.collect_inline({ value }, "hollow.ui", false)
end

---@param nodes HollowUiRenderableNode[]|nil
---@param inherited_style HollowUiNodeStyle|nil
---@param out HollowUiFlatNode[]|nil
---@return HollowUiFlatNode[]
function M.flatten_span_nodes(nodes, inherited_style, out)
  out = out or {}
  inherited_style = inherited_style or {}

  for _, node in ipairs(nodes or {}) do
    if type(node) == "table" then
      flatten_node(node, inherited_style, out)
    end
  end

  return out
end

---@param nodes any
---@return string
function M.nodes_plain_text(nodes)
  local flattened = M.flatten_span_nodes(M.normalize_inline_nodes(nodes))
  local parts = {}

  for _, node in ipairs(flattened) do
    if not node.spacer and node.text and node.text ~= "" then
      parts[#parts + 1] = node.text
    end
  end

  return table.concat(parts)
end

---@param nodes HollowUiRenderableNode[]|nil
---@param query any
---@param match_style HollowUiNodeStyle
---@return HollowUiRenderableNode[]
function M.highlight_inline_nodes(nodes, query, match_style)
  query = tostring(query or ""):lower()
  if query == "" then
    return nodes or {}
  end

  local normalized = M.normalize_inline_nodes(nodes or {})
  local text = M.nodes_plain_text(normalized)
  local lower_text = text:lower()
  local matched_positions = {}
  local start_idx, end_idx = lower_text:find(query, 1, true)

  if start_idx ~= nil then
    for index = start_idx, end_idx do
      matched_positions[index] = true
    end
  else
    local offset = 1
    for index = 1, #query do
      local found = lower_text:find(query:sub(index, index), offset, true)
      if found == nil then
        return normalized
      end
      matched_positions[found] = true
      offset = found + 1
    end
  end

  local highlighted = {}
  local text_offset = 0
  for _, node in ipairs(normalized) do
    if node._type == "spacer" then
      -- Layout nodes have no searchable text and must survive highlighting.
      highlighted[#highlighted + 1] = node
    else
      local node_text = node.text or ""
      local chunk_start = 1
      local chunk_highlighted = matched_positions[text_offset + 1] == true

      local function append_chunk(end_index)
        if end_index < chunk_start then
          return
        end

        local chunk_style = node.style
        if chunk_highlighted then
          chunk_style =
            chrome.merge_styles(type(node.style) == "table" and node.style or {}, match_style)
        end
        highlighted[#highlighted + 1] = {
          _type = "span",
          text = node_text:sub(chunk_start, end_index),
          style = chunk_style,
        }
      end

      for index = 1, #node_text do
        local is_highlighted = matched_positions[text_offset + index] == true
        if is_highlighted ~= chunk_highlighted then
          append_chunk(index - 1)
          chunk_start = index
          chunk_highlighted = is_highlighted
        end
      end
      append_chunk(#node_text)
      text_offset = text_offset + #node_text
    end
  end

  return highlighted
end

-- One flat visual normalization path. The caller owns `target`; writing into
-- the final segment avoids allocating a second computed object per span.
local function write_computed_style(style, palette, target)
  local function segment_color(key)
    local value = style[key]
    if type(value) == "string" and value:sub(1, 1) ~= "#" then
      value = resolve_color(value, key, palette or palettes.palette("all"))
    end
    return color.is_hex_color(value) and value or nil
  end
  target.bold = style.bold == true
  target.fg = segment_color("fg")
  target.bg = segment_color("bg")
  target.border = segment_color("border")
  target.radius = style.radius
  target.background_extend = style.background_extend
  target.border_size = style.border_size
  if style.padding ~= nil then
    target.padding = chrome.normalize_segment_padding(style.padding)
  end
  return target
end

---@param text string
---@param style HollowUiNodeStyle|HollowUiStyleWrapper|HollowHexColor|nil
---@param palette table|nil
---@return HollowUiSegment
function M.style_to_segment(text, style, palette)
  local segment = { text = text }
  if color.is_hex_color(style) then
    segment.fg = style
    return segment
  end
  style = resolve_segment_style(style)
  if type(style) == "table" then
    write_computed_style(style, palette, segment)
    if type(style.id) == "string" and style.id ~= "" then
      segment.id = style.id
    end
  end
  return segment
end

---@param segments HollowUiSegment[]
---@return string
function M.segments_plain_text(segments)
  return table.concat(hollow
    .tbl(segments or {})
    :filter_map(function(segment)
      if type(segment.text) == "string" and segment.text ~= "" then
        return segment.text
      end
    end)
    :get())
end

---@param value any
---@param fallback_text string
---@param style HollowUiNodeStyle|nil
---@param palette table|nil
---@return HollowUiSegment[]
function M.bar_value_to_segments(value, fallback_text, style, palette)
  if type(value) == "string" then
    return { M.style_to_segment(value, style, palette) }
  end

  if type(value) == "table" then
    if value._type == "span" then
      return {
        M.style_to_segment(
          value.text or fallback_text,
          chrome.merge_styles(style, value.style),
          palette
        ),
      }
    end

    if M.is_span_node(value) or value[1] ~= nil then
      local flattened = M.flatten_span_nodes(M.normalize_inline_nodes(value), style)
      local segments = hollow
        .tbl(flattened)
        :filter_map(function(node)
          if type(node.text) == "string" and node.text ~= "" then
            return M.style_to_segment(node.text, node.style, palette)
          end
        end)
        :get()

      if #segments > 0 then
        return segments
      end
    end

    if value.text ~= nil or value.fg ~= nil or value.bg ~= nil or value.bold ~= nil then
      local merged_style = chrome.merge_styles(style, {
        fg = value.fg,
        bg = value.bg,
        bold = value.bold,
      })
      local text = type(value.text) == "string" and value.text or fallback_text
      return { M.style_to_segment(text, merged_style, palette) }
    end
  end

  return { M.style_to_segment(fallback_text, style, palette) }
end

---@param rendered any
---@return any[]
function M.normalize_bar_items(rendered)
  if type(rendered) ~= "table" then
    return {}
  end

  if rendered._type ~= nil then
    return { rendered }
  end

  return rendered
end

return M
