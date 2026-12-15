local M = {}

function M.normalize_tag(tag, fn_name)
  if type(tag) ~= "string" then
    error(fn_name .. " expects a string tag")
  end
  local trimmed = tag:match("^%s*(.-)%s*$") or ""
  if trimmed == "" then
    error(fn_name .. " expects a non-empty tag")
  end
  return trimmed
end

-- Tags live in the app when the host provides them, so they survive config
-- reloads and are shared with the command API (`hollow-cli --tag`).
function M.read_tags(ctx, pane_id)
  if ctx.host_api.get_pane_tags then
    return ctx.host_api.get_pane_tags(pane_id) or {}
  end
  local tags = {}
  for tag in pairs(ctx.pane_tags[pane_id] or {}) do
    tags[#tags + 1] = tag
  end
  return tags
end

function M.write_tags(ctx, pane_id, tags)
  if ctx.host_api.set_pane_tags then
    ctx.host_api.set_pane_tags(pane_id, tags)
    return
  end
  local set = {}
  for _, tag in ipairs(tags) do
    set[tag] = true
  end
  ctx.pane_tags[pane_id] = next(set) ~= nil and set or nil
end

function M.snapshot_tags(ctx, pane_id)
  local tags = M.read_tags(ctx, pane_id)
  table.sort(tags)
  return tags
end

function M.resolve_pane_id(ctx, pane_id, fn_name)
  if pane_id ~= nil and type(pane_id) ~= "number" then
    error(fn_name .. " expects pane_id to be a number or nil")
  end
  local target = pane_id
  if target == nil then
    target = ctx.host_api.current_pane_id and ctx.host_api.current_pane_id() or nil
  end
  if target == nil or not ctx.host_api.pane_exists(target) then
    error(fn_name .. " could not resolve a pane")
  end
  return target
end

function M.set_pane_tags(ctx, tags, pane_id)
  local target = M.resolve_pane_id(ctx, pane_id, "hollow.term.set_pane_tags(tags, pane_id?)")
  if tags == nil then
    M.write_tags(ctx, target, {})
    return
  end
  if type(tags) ~= "table" then
    error("hollow.term.set_pane_tags(tags, pane_id?) expects tags to be a table or nil")
  end
  local normalized, seen = {}, {}
  for _, tag in ipairs(tags) do
    tag = M.normalize_tag(tag, "hollow.term.set_pane_tags(tags, pane_id?)")
    if not seen[tag] then
      seen[tag] = true
      normalized[#normalized + 1] = tag
    end
  end
  M.write_tags(ctx, target, normalized)
end

function M.setup(ctx)
  local term = ctx.hollow.term

  function term.get_pane_tags(pane_id)
    return M.snapshot_tags(
      ctx,
      M.resolve_pane_id(ctx, pane_id, "hollow.term.get_pane_tags(pane_id?)")
    )
  end

  function term.set_pane_tags(tags, pane_id)
    M.set_pane_tags(ctx, tags, pane_id)
  end

  function term.add_pane_tag(tag, pane_id)
    local target = M.resolve_pane_id(ctx, pane_id, "hollow.term.add_pane_tag(tag, pane_id?)")
    tag = M.normalize_tag(tag, "hollow.term.add_pane_tag(tag, pane_id?)")
    local tags = M.read_tags(ctx, target)
    for _, existing in ipairs(tags) do
      if existing == tag then
        return
      end
    end
    tags[#tags + 1] = tag
    M.write_tags(ctx, target, tags)
  end

  function term.remove_pane_tag(tag, pane_id)
    local target = M.resolve_pane_id(ctx, pane_id, "hollow.term.remove_pane_tag(tag, pane_id?)")
    tag = M.normalize_tag(tag, "hollow.term.remove_pane_tag(tag, pane_id?)")
    local tags, kept = M.read_tags(ctx, target), {}
    for _, existing in ipairs(tags) do
      if existing ~= tag then
        kept[#kept + 1] = existing
      end
    end
    if #kept ~= #tags then
      M.write_tags(ctx, target, kept)
    end
  end
end

return M
