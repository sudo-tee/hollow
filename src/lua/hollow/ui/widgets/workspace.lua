local actions = require("hollow.ui.workspace.actions")
local color = require("hollow.color")
local git = require("hollow.ui.workspace.git")
local icons = require("hollow.ui.icons")
local program_status = require("hollow.program_status")
local projects = require("hollow.ui.workspace.projects")
local props = require("hollow.ui.components.props")
local sessions = require("hollow.ui.workspace.sessions")
local shared = require("hollow.ui.shared")
local source = require("hollow.ui.workspace.source")
local styles = require("hollow.ui.recipes.workspace")
local theme_api = require("hollow.theme")
local util = require("hollow.util")

---@type Hollow
local hollow = _G.hollow
---@type HollowUi
local ui = hollow.ui

ui.workspace = ui.workspace or {}

local DEFAULT_PROMPT = "Workspaces"
local DEFAULT_SELECT_WIDTH = 96
local MAX_BRANCH_SELECT_WIDTH = 160
-- Dialog padding plus the row inset around the columns.
local SELECT_CHROME_WIDTH = 8
local DEFAULT_SELECT_MAX_HEIGHT = 24
local DEFAULT_STATUS_COLUMN_WIDTH = 2
local DEFAULT_NAME_COLUMN_WIDTH = 32
local DEFAULT_COLUMN_GAP = 1
local DEFAULT_RENAME_KEY = "<C-r>"
local DEFAULT_CLOSE_KEY = "<C-x>"
local DEFAULT_CREATE_KEY = "<C-n>"
local DEFAULT_REFRESH_KEY = "<C-l>"
local CWD_FALLBACK = {
  active = "Current workspace",
  open = "Open workspace",
  known = "Known workspace",
}

---@class (exact) HollowWorkspaceItemPalette
---@field fg? HollowColor
---@field muted? HollowColor
---@field subtle? HollowColor
---@field open? HollowColor
---@field user? HollowColor
---@field bell? HollowColor
---@field bell_error? HollowColor
---@field styles? HollowUiThemeStyles

---@return HollowUiWorkspaceSwitcherState
local function switcher_state()
  return source.switcher_state()
end

---@param name string
---@return HollowUiColorPair
local function workspace_name_color(name)
  return shared.workspace_colors(name, switcher_state().workspace_color_fn)
end

---@return HollowWorkspaceItemPalette
local function derived_palette()
  local theme = shared.resolve_theme()
  local palette = theme.palette
  local select = theme_api.resolve_widget("select")
  return {
    fg = palette.foreground,
    muted = color.darken_hex_color(palette.foreground, 0.35, palette.foreground),
    subtle = color.brighten_hex_color(palette.background, 0.35, palette.foreground),
    open = palette.bright_green,
    user = palette.bright_blue,
    bell = select.notify_levels.warn,
    bell_error = select.notify_levels.error,
    styles = select.styles,
  }
end

local function session_badge(workspace)
  local badge = source.trim_string(workspace.session_badge)
  return badge ~= "" and (badge .. " ") or ""
end

-- Display only: launch and search keep the real path.
local function display_cwd(cwd)
  local path = source.trim_string(cwd):gsub("(.)[/\\]+$", "%1")
  for _, pattern in ipairs({ "^/home/[^/]+", "^/Users/[^/]+", "^/root", "^%a:\\Users\\[^\\]+" }) do
    local home = path:match(pattern)
    if home then
      return "~" .. path:sub(#home + 1)
    end
  end
  return path
end

local function branch_label(workspace)
  local branch = source.trim_string(workspace.branch)
  if branch == "" or not git.enabled() then
    return ""
  end
  return icons.git_branch .. " " .. branch
end

local function workspace_marker(workspace)
  if workspace.has_bell or workspace.program_status_attention then
    return icons.bell
  end
  return workspace.is_active and icons.workspace_active or " "
end

local function leading_status(workspace)
  return workspace_marker(workspace) .. source.trim_string(workspace.program_status_badge)
end

local function status_column_width(items)
  local width = tonumber(switcher_state().status_column_width) or DEFAULT_STATUS_COLUMN_WIDTH
  for _, item in ipairs(items) do
    width = math.max(width, util.display_width(leading_status(item)))
  end
  return width
end

-- Retain the original padded accessibility labels independently of layout.
local function default_item_columns(workspace, domain_width, leading_width)
  local attention = workspace.has_bell or workspace.program_status_attention
  local switcher = switcher_state()
  local variant = workspace.is_active and "active" or (workspace.is_open and "open" or "known")
  local total_width = tonumber(switcher.width) or DEFAULT_SELECT_WIDTH
  local status_width = leading_width
    or math.max(2, tonumber(switcher.status_column_width) or DEFAULT_STATUS_COLUMN_WIDTH)
  local name_width = math.max(12, tonumber(switcher.name_column_width) or DEFAULT_NAME_COLUMN_WIDTH)
  local gap_width = math.max(1, tonumber(switcher.column_gap) or DEFAULT_COLUMN_GAP)
  local badge = session_badge(workspace)
  local badge_width = util.display_width(badge)
  domain_width = workspace.is_open and (domain_width or 0) or 0
  local branch = branch_label(workspace)
  local branch_width = branch ~= "" and (util.display_width(branch) + 1) or 0
  local cwd_width = math.max(
    12,
    total_width
      - status_width
      - name_width
      - badge_width
      - branch_width
      - domain_width
      - (gap_width * 2)
      - 10
  )

  local cwd_text = display_cwd(workspace.cwd)
  if cwd_text == "" then
    cwd_text = CWD_FALLBACK[variant]
  end

  local domain = source.normalize_domain(workspace.domain)
  return {
    variant = variant,
    attention = attention,
    domain = domain,
    status = leading_status(workspace),
    status_width = status_width,
    name_width = name_width,
    gap_width = gap_width,
    badge = badge,
    badge_width = badge_width,
    cwd = cwd_text,
    cwd_width = cwd_width,
    branch = branch,
    domain_text = domain and domain_width > 0 and (" " .. util.truncate_end(
      domain,
      domain_width - 3
    ) .. " ") or nil,
  }
end

local function default_plain_item(workspace, domain_width, leading_width)
  local c = default_item_columns(workspace, domain_width, leading_width)
  local function pad(text, width)
    return util.pad_right(util.truncate_end(tostring(text or ""), width), width)
  end
  return pad(c.status, c.status_width)
    .. pad("", c.gap_width)
    .. pad(workspace.name, c.name_width)
    .. pad("", c.gap_width)
    .. pad(c.badge, c.badge_width)
    .. pad(c.cwd, c.cwd_width)
    .. (c.branch ~= "" and (" " .. c.branch) or "")
    .. (c.domain_text or "")
end

-- Native counterpart of the default formatter: retain column settings/paint,
-- but let Clay allocate the remaining cwd width instead of padding strings.
local function layout_format_item(workspace, domain_width, leading_width, cwd_column, ctx, view)
  local c = ui.components
  local switcher = switcher_state()
  ctx._workspace_palette = ctx._workspace_palette or derived_palette()
  local palette = ctx._workspace_palette
  local variant = workspace.is_active and "active" or (workspace.is_open and "open" or "known")
  local s = styles(palette, { variant = variant })
  local match = require("hollow.ui.recipes.select")(view.theme).match
  local cell_h = props.cell_h(ctx)
  local cell_w = props.cell_w(ctx)
  local viewport = ctx.metrics and ctx.metrics["select:viewport"]
  local available = math.max(
    1,
    math.floor(
      (
        viewport and viewport.width
        or math.min(
          ctx.width or math.huge,
          (tonumber(view.width) or tonumber(switcher.width) or DEFAULT_SELECT_WIDTH) * cell_w
        )
      ) / cell_w
    ) - 4
  )
  domain_width = workspace.is_open and math.min(domain_width, math.floor(available / 3)) or 0
  if domain_width < 3 then
    domain_width = 0
  end
  local status_width = math.min(available, leading_width)
  local name_width = math.max(
    1,
    math.min(
      tonumber(switcher.name_column_width) or DEFAULT_NAME_COLUMN_WIDTH,
      math.floor(available / 3)
    )
  )
  local gap_width = math.min(
    math.max(1, tonumber(switcher.column_gap) or DEFAULT_COLUMN_GAP),
    math.floor(available / 12)
  )
  local gap = tostring(gap_width) .. "ch"
  local attention = workspace.has_bell or workspace.program_status_attention
  local bell = workspace.program_status_attention_level == "error" and palette.bell_error
    or palette.bell
  local cwd = display_cwd(workspace.cwd)
  if cwd == "" then
    cwd = CWD_FALLBACK[variant]
  end
  local function column(text, style, width, suffix)
    return c.rich({
      id = view.id .. ":" .. suffix,
      width = width,
      height = cell_h,
      scroll_x = true,
      align_y = "center",
      shared.highlight_inline_nodes({ ui.text(text, style) }, view.query, match),
    })
  end
  local badge = session_badge(workspace)
  local badge_width = math.min(util.display_width(badge), math.floor(available / 3))
  badge = util.truncate_end(badge, badge_width)
  name_width = math.max(
    0,
    math.min(name_width, available - status_width - 2 * gap_width - badge_width - domain_width)
  )
  local rest =
    math.max(0, available - status_width - name_width - 2 * gap_width - badge_width - domain_width)
  -- Branches start right after the widest path and take the remaining space.
  local branch = branch_label(workspace)
  local cwd_width, branch_width = rest, 0
  if branch ~= "" then
    local min_branch = math.min(util.display_width(branch) + 1, math.floor(available / 4))
    cwd_width = math.max(0, math.min(cwd_column or rest, rest - min_branch))
    branch_width = rest - cwd_width
  end
  local badge_fg = palette.muted
  local domain = source.normalize_domain(workspace.domain)
  return c.row({
    c.row({
      c.text(
        workspace_marker(workspace),
        ui.style(s.status, attention and { fg = bell, bold = true }),
        { wrap = "none" }
      ),
      c.when(workspace.program_status_badge, function()
        local text = util.truncate_end(
          source.trim_string(workspace.program_status_badge),
          math.max(0, status_width - 1)
        )
        return c.text(
          text,
          { fg = program_status.color(workspace.program_status_state), bold = true },
          { wrap = "none" }
        )
      end),
    }, { id = view.id .. ":status", width = tostring(status_width) .. "ch", align_y = "center" }),
    c.gap(gap),
    column(
      util.truncate_end(workspace.name, name_width),
      s.name,
      tostring(name_width) .. "ch",
      "name"
    ),
    c.gap(gap),
    c.when(badge ~= "", function()
      return c.column(
        { c.text(badge, ui.style(s.badge, { fg = badge_fg }), { wrap = "none" }) },
        { width = tostring(badge_width) .. "ch" }
      )
    end),
    column(util.truncate_end(cwd, cwd_width), s.cwd, tostring(cwd_width) .. "ch", "cwd"),
    c.when(branch_width > 1, function()
      return column(
        " " .. util.truncate_end(branch, branch_width - 1),
        s.branch,
        tostring(branch_width) .. "ch",
        "branch"
      )
    end),
    c.when(domain and domain_width > 0, function()
      local colors = workspace_name_color(domain)
      return c.column({
        c.text(
          " " .. util.truncate_end(domain, domain_width - 3) .. " ",
          { fg = colors.fg },
          { wrap = "none" }
        ),
      }, {
        width = tostring(domain_width) .. "ch",
        style = ui.style(s.domain_pill, { fg = colors.fg, bg = colors.bg }),
      })
    end),
  }, { width = "grow", height = cell_h, align_y = "center" })
end

---@param items HollowUiWorkspaceItem[]
---@return integer
local function cwd_column_width(items)
  local width = 0
  for _, workspace in ipairs(items) do
    local variant = workspace.is_active and "active" or (workspace.is_open and "open" or "known")
    local cwd = display_cwd(workspace.cwd)
    width = math.max(width, util.display_width(cwd ~= "" and cwd or CWD_FALLBACK[variant]))
  end
  return width + 1
end

-- Grows past the default just enough to fit the widest path and branch.
---@param items HollowUiWorkspaceItem[]
---@param leading_width integer
---@param cwd_width integer
---@param domain_width integer
---@return integer
local function select_width(items, leading_width, cwd_width, domain_width)
  local switcher = switcher_state()
  if tonumber(switcher.width) then
    return tonumber(switcher.width)
  end
  local branch_width, badge_width = 0, 0
  for _, workspace in ipairs(items) do
    local branch = branch_label(workspace)
    if branch ~= "" then
      branch_width = math.max(branch_width, util.display_width(branch) + 1)
    end
    badge_width = math.max(badge_width, util.display_width(session_badge(workspace)))
  end
  if branch_width == 0 then
    return DEFAULT_SELECT_WIDTH
  end
  local name_width = tonumber(switcher.name_column_width) or DEFAULT_NAME_COLUMN_WIDTH
  local gap_width = math.max(1, tonumber(switcher.column_gap) or DEFAULT_COLUMN_GAP)
  local content = leading_width
    + name_width
    + 2 * gap_width
    + badge_width
    + cwd_width
    + branch_width
    + domain_width
    + SELECT_CHROME_WIDTH
  return math.max(DEFAULT_SELECT_WIDTH, math.min(MAX_BRANCH_SELECT_WIDTH, content))
end

---@param items HollowUiWorkspaceItem[]
---@return integer
local function domain_column_width(items)
  local width = 0
  local domains = {}
  local count = 0
  -- Other rows sit under their domain header; only OPENED can mix domains.
  for _, workspace in ipairs(items) do
    local domain = workspace.is_open and source.normalize_domain(workspace.domain)
    if domain then
      if not domains[domain] then
        domains[domain] = true
        count = count + 1
      end
      width = math.max(width, math.min(23, #domain + 3))
    end
  end
  return count > 1 and width or 0
end

---@param prefix? string
---@param suffix? string
---@return {prefix: string, name: string, suffix: string}
local function workspace_parts(prefix, suffix)
  local current = hollow.term.current_workspace()
  local name = current and current.name or "workspace"
  local p = prefix or "  "
  local s = suffix
  if s == nil then
    local index = current and current.index or 1
    local count = current and #hollow.term.workspaces() or 1
    s = " " .. index .. "/" .. count
  end
  return { prefix = p, name = name, suffix = s }
end

---@param workspace HollowUiWorkspaceItem
---@return string
local function search_text_for_item(workspace)
  local cwd = source.trim_string(workspace.cwd)
  local basename = source.trim_string(cwd ~= "" and util.basename(cwd) or nil)
  local domain = source.normalize_domain(workspace.domain)
  return hollow
    .tbl({ workspace.name })
    :concat(
      basename ~= "" and basename ~= workspace.name and { basename } or {},
      domain ~= nil and { domain } or {},
      branch_label(workspace) ~= "" and { workspace.branch } or {},
      workspace.session_id ~= nil and { workspace.session_id } or {}
    )
    :join("\n")
end

local function is_load_row(item)
  return type(item) == "table" and (item.source == "session_load" or item.source == "project_load")
end

local function can_rename(item)
  return type(item) == "table" and item.is_open == true
end

local function can_close(item)
  if type(item) ~= "table" or is_load_row(item) or item.source == "domain_header" then
    return false
  end
  return item.is_open == true
    or (
      item.source == "session"
      and type(item.session_id) == "string"
      and not item.session_restore_all
    )
end

local function load_domain(domain)
  if sessions.supports(domain) then
    sessions.refresh(domain)
  end
  projects.load(domain)
end

---@return HollowUiSelectAction[]
local function switcher_actions()
  local switcher = switcher_state()
  local list = {
    {
      name = "select",
      scope = "row",
      desc = function(item)
        if type(item) ~= "table" then
          return "switch"
        elseif item.source == "domain_header" then
          return "toggle"
        elseif is_load_row(item) then
          return "load"
        elseif item.source == "session" then
          if item.session_restore_all then
            return "restore all"
          elseif item.session_remembered then
            return "reconnect"
          elseif item.session_attached then
            return "take over"
          end
          return "attach"
        end
        return item.is_open and "switch" or "open"
      end,
      fn = function(item)
        if item and item.source == "domain_header" then
          return
        end
        if is_load_row(item) then
          load_domain(item.domain)
          return
        end
        ui.select.close()
        if item and item.source == "session" then
          sessions.activate(item)
          return
        end
        actions.switch_to_workspace(item)
      end,
    },
    {
      name = "rename",
      scope = "row",
      key = switcher.rename_key or DEFAULT_RENAME_KEY,
      desc = switcher.rename_desc or "rename",
      when = can_rename,
      fn = function(item)
        ui.select.close()
        actions.open_rename_input(item)
      end,
    },
    {
      name = "close",
      scope = "row",
      key = switcher.close_key or DEFAULT_CLOSE_KEY,
      desc = function(item)
        return switcher.close_desc or (item and item.source == "session" and "kill" or "close")
      end,
      when = can_close,
      fn = function(item)
        if item.source == "session" then
          ui.select.close()
          sessions.kill(item)
          return
        end
        actions.close_workspace(item)
      end,
    },
    {
      name = "new",
      key = switcher.create_key or DEFAULT_CREATE_KEY,
      desc = switcher.create_desc or "new",
      fn = function(item)
        ui.select.close()
        if item and item.domain then
          actions.open_create_input({
            prompt = "New workspace on " .. item.domain,
            domain = item.domain,
          })
          return
        end
        actions.open_create_input()
      end,
    },
  }
  if sessions.enabled() or #source.remote_sources() > 0 then
    list[#list + 1] = {
      name = "refresh",
      key = switcher.refresh_key or DEFAULT_REFRESH_KEY,
      desc = switcher.refresh_desc or "refresh",
      fn = function()
        source.clear_cache()
        sessions.refresh_all()
        projects.refresh_all()
      end,
    }
  end
  return list
end

---@param opts? HollowUiWorkspaceSwitcherOptions
function ui.workspace.configure(opts)
  source.configure(opts)
end

function ui.workspace.clear_cache()
  source.clear_cache()
end

---@param force_refresh? boolean
---@return HollowUiWorkspaceItem[]
function ui.workspace.known_workspaces(force_refresh)
  return source.known_workspaces(force_refresh)
end

---@param force_refresh? boolean
---@return HollowUiWorkspaceItem[]
function ui.workspace.items(force_refresh)
  return source.items(force_refresh)
end

function ui.workspace.create(opts)
  actions.open_create_input(opts)
end

function ui.workspace.rename(workspace, opts)
  actions.open_rename_input(workspace, opts)
end

function ui.workspace.close(workspace)
  actions.close_workspace(workspace)
end

function ui.workspace.open(opts)
  actions.open_workspace(opts)
end

---@param opts? HollowUiWorkspaceSwitcherOptions
function ui.workspace.open_switcher(opts)
  opts = opts or {}
  local force_refresh = opts.force_refresh == true
  local config = hollow.tbl(opts):omit("force_refresh")
  if next(config) ~= nil then
    source.configure(config)
  end

  sessions.refresh_on_open()
  local items = source.items(force_refresh)
  local domain_width = domain_column_width(items)
  local cwd_width = cwd_column_width(items)
  local leading_width = status_column_width(items)
  local switcher = switcher_state()
  local host_revision = switcher.host_scan_revision or 0
  local dirty = false
  local deadline
  local events = {
    "term:program_status_changed",
    "term:bell",
    "term:pane_focused",
    "term:pane_created",
    "term:pane_exited",
    "term:pane_respawned",
    "term:pane_closed",
    "term:pane_layout_changed",
    "term:title_changed",
    "term:cwd_changed",
    "term:foreground_process_changed",
    "term:tab_activated",
    "term:tab_reordered",
    "term:tab_closed",
    "workspace:new",
    "workspace:changed",
    "workspace:closed",
    "workspace:items_changed",
    "config:reloaded",
    "config:changed",
    "theme:changed",
    "term:command_started",
    "term:command_finished",
  }
  local listeners = {}
  ui.select.open({
    layout_live = type(switcher.format_item) == "function",
    semantic_hover = false,
    layout_events = events,
    layout_refresh_after = function()
      return deadline
        and math.max(1, deadline - util.host_now_ms(require("hollow.state").get().host_api))
    end,
    on_mount = function()
      for _, name in ipairs(events) do
        if name ~= "term:program_status_changed" and name ~= "term:bell" then
          listeners[#listeners + 1] = hollow.events.on(name, function()
            dirty = true
          end)
        end
      end
    end,
    on_unmount = function()
      for _, listener in ipairs(listeners) do
        hollow.events.off(listener)
      end
    end,
    prompt = switcher.prompt or DEFAULT_PROMPT,
    items = function()
      sessions.tick()
      projects.tick()
      if sessions.loading() or projects.loading() then
        dirty = true
      end
      local current_revision = switcher_state().host_scan_revision or 0
      if dirty or current_revision ~= host_revision then
        items = source.items()
        domain_width = domain_column_width(items)
        cwd_width = cwd_column_width(items)
        host_revision = current_revision
        dirty = false
      end
      -- Read live status without rescanning local/remote discovery sources.
      local badges = {}
      local states = {}
      local attention = {}
      local attention_levels = {}
      deadline = nil
      if sessions.loading() or projects.loading() then
        deadline = util.host_now_ms(require("hollow.state").get().host_api) + 1000
      end
      for _, workspace in ipairs(hollow.term.mux_tree()) do
        local next_frame
        badges[workspace.id], states[workspace.id], next_frame =
          program_status.workspace_badge(workspace)
        if next_frame then
          deadline = math.min(deadline or next_frame, next_frame)
        end
        attention[workspace.id] = program_status.workspace_needs_attention(workspace)
        attention_levels[workspace.id] = program_status.workspace_attention_level(workspace)
      end
      for _, item in ipairs(items) do
        item.program_status_badge = badges[item.workspace_id]
        item.program_status_state = states[item.workspace_id]
        item.program_status_attention = attention[item.workspace_id]
        item.program_status_attention_level = attention_levels[item.workspace_id]
      end
      leading_width = status_column_width(items)
      return items
    end,
    fuzzy = false,
    item_indent = 0,
    group_by = function(item)
      -- Sessions remembered from the last run follow OPENED until restored.
      if item.session_remembered or item.session_restore_all then
        return "0:RESTORE"
      end
      if item.is_open then
        return "0:OPENED"
      end
      local domain = source.normalize_domain(item.domain)
        or source.current_domain_name()
        or "default"
      return "1:" .. domain
    end,
    group_label = function(group)
      return group:sub(3)
    end,
    group_colors = function(group)
      if group:sub(1, 2) == "1:" then
        local colors = workspace_name_color(group:sub(3))
        return { fg = colors.accent or colors.bg }
      end
      local palette = shared.resolve_theme().palette
      if group == "0:RESTORE" then
        return { fg = palette.yellow or palette.bright_magenta }
      end
      -- Keep OPENED distinct from the blue open rows beneath it.
      return { fg = palette.bright_magenta }
    end,
    group_meta = function(group)
      local domain = group:sub(1, 2) == "1:" and group:sub(3)
      if
        domain and (sessions.status(domain) == "loading" or projects.status(domain) == "loading")
      then
        return "loading… "
      end
    end,
    group_item = function(group)
      return {
        id = "group:" .. group,
        source = "domain_header",
        name = group:sub(3),
        domain = group:sub(1, 2) == "1:" and group:sub(3) or nil,
      }
    end,
    group_create = function(group)
      local domain = group:sub(1, 2) == "1:" and group:sub(3) or nil
      if not domain then
        return
      end
      ui.select.close()
      actions.open_create_input({ domain = domain, prompt = "New workspace on " .. domain })
    end,
    width = function()
      return select_width(items, leading_width, cwd_width, domain_width)
    end,
    height = switcher.height,
    max_height = switcher.max_height or DEFAULT_SELECT_MAX_HEIGHT,
    backdrop = switcher.backdrop,
    chrome = switcher.chrome,
    theme = switcher.theme,
    label = function(item)
      local formatter = switcher_state().format_item
      if formatter then
        return formatter(item)
      end
      return default_plain_item(item, domain_width, leading_width)
    end,
    layout_label = function(item, ctx, view)
      if switcher_state().format_item then
        return nil
      end
      return layout_format_item(item, domain_width, leading_width, cwd_width, ctx, view)
    end,
    search_text = search_text_for_item,
    actions = switcher_actions(),
  })
end

---@param opts? HollowUiWorkspaceTopbarOptions
---@return HollowUiSpanNode|HollowUiSpanNode[]
function ui.workspace.topbar_button(opts)
  opts = opts or {}
  local style = hollow.tbl(type(opts.style) == "table" and opts.style or {}):entries()
  if opts.colorize ~= false then
    local current = hollow.term.current_workspace()
    local colors = workspace_name_color(current and current.name or "workspace")
    style = util.merge_tables({ bg = colors.bg, fg = colors.fg }, style)
  end
  local id = opts.id or "workspace-switcher-button"
  local palette = shared.bar_palette()
  style.hover = shared.merge_styles({
    fg = color.brighten_hex_color(style.fg, 0.25, palette.tab_hover_fg),
  }, style.hover)
  style.id = id
  style = shared.apply_hover(style, require("hollow.state").get().ui.topbar_hovered_id)

  local function button(text, button_style)
    local topbar = require("hollow.ui.widgets.bars.topbar")
    local spec = {
      id = id,
      text = text,
      style = button_style,
      on_click = function()
        ui.workspace.open_switcher(opts.switcher or {})
      end,
    }
    local node =
      ui.button(topbar.with_tooltip(spec, opts, "Switch workspace", "workspace_switcher"))
    node.style._on_context_menu = function(event)
      topbar.open_workspace_menu(event, spec.on_click)
    end
    return node
  end

  if opts.text ~= nil then
    return button(opts.text, style)
  end

  local parts = workspace_parts(opts.prefix, opts.suffix)
  local edge = { bg = style.bg, fg = color.brighten_hex_color(style.bg, 0.3, style.fg) }
  return {
    ui.span(parts.prefix, ui.style(edge)),
    button(parts.name, ui.style({ bold = true, bg = style.bg, fg = style.fg })),
    ui.span(parts.suffix, ui.style(edge)),
  }
end

ui.workspace.switcher = ui.workspace.open_switcher
