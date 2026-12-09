-- Trust policy only. The owner selects a candidate and independently verifies
-- that the approved argv does not add or reorder words.
local M = {}
local match = {}
M.match = match

-- Functions survive config cloning without turning a matcher into a string
-- that could accidentally be interpreted as a literal command word.
local hex = "[0-9a-fA-F]"
local uuid_pattern = "^"
  .. table.concat({
    hex:rep(8),
    hex:rep(4),
    hex:rep(4),
    hex:rep(4),
    hex:rep(12),
  }, "%-")
  .. "$"

function match.uuid(word)
  return word:match(uuid_pattern) ~= nil
end

function match.id(word)
  return #word <= 128 and word:match("^[a-zA-Z0-9_]+$") ~= nil
end

function match.name(word)
  return #word <= 128 and not word:match("^-") and word:match("^[a-zA-Z0-9_./-]+$") ~= nil
end

function match.any(word)
  return word ~= "" and not word:match("^-")
end

local function absolute(path)
  if type(path) ~= "string" or path:sub(1, 1) ~= "/" or path:find("%c") then
    return
  end
  for part in path:gmatch("[^/]+") do
    if part == "." or part == ".." then
      return
    end
  end
  local normalized = path:gsub("/+", "/"):gsub("/$", "")
  return normalized == "" and "/" or normalized
end

local function expand(path, context)
  if type(path) == "string" and (path == "~" or path:sub(1, 2) == "~/") then
    local home = absolute(context.home)
    if not home then
      return
    end
    path = home .. path:sub(2)
  end
  return absolute(path)
end

local function inside(path, root, allow_equal)
  if path == root then
    return allow_equal
  end
  local prefix = root == "/" and root or root .. "/"
  return path:sub(1, #prefix) == prefix
end

local function under(path, root, context, allow_equal)
  local normalized = absolute(path)
  root = expand(root, context)
  if not normalized or not root or not inside(normalized, root, allow_equal) then
    return false
  end
  -- The owner accepts only paths already canonical, including the rule's
  -- prefix. A symlink (even one pointing within the tree) fails closed.
  return context.canonical ~= nil and context.canonical[path] == true
end

function match.under(dir)
  assert(type(dir) == "string", "hollow.resume.match.under expects a directory")
  return function(word, context)
    return under(word, dir, context or {}, false)
  end
end

local defaults = {
  nvim = { command = { "nvim", "-S", match.under("~/.local/state/nvim/sessions") } },
  opencode = { command = { "opencode", "--session", match.id } },
  ["opencode-native"] = {
    command = { "opencode-native", "--session", match.id },
    flags = { ["--standalone"] = "keep" },
  },
  claude = { command = { "claude", "--resume", match.uuid } },
  codex = {
    command = { "codex", "resume", match.uuid },
    flags = { ["--no-daemon"] = "keep" },
  },
  pi = { command = { "pi", "--session", match.uuid } },
}

local function word_matches(expected, word, context)
  if type(expected) == "string" then
    return expected == word
  end
  if type(expected) == "function" then
    local ok, result = pcall(expected, word, context)
    return ok and result == true
  end
  if type(expected) == "table" then
    for _, literal in ipairs(expected) do
      if literal == word then
        return true
      end
    end
  end
  return false
end

local function dir_matches(restriction, path, context)
  if restriction == nil or restriction == false then
    return true
  end
  if type(restriction) == "string" then
    return under(path, restriction, context, true)
  end
  if type(restriction) == "table" then
    for _, root in ipairs(restriction) do
      if under(path, root, context, true) then
        return true
      end
    end
  end
  return false
end

local function filter(rule, record, context)
  local command, argv = rule.command, record.argv
  if
    type(command) ~= "table"
    or #command == 0
    or #command > #argv
    or (type(command[1]) ~= "string" and type(command[1]) ~= "table")
    or not dir_matches(rule.dir, record.cwd, context)
  then
    return
  end
  local approved = {}
  for i = 1, #command do
    if not word_matches(command[i], argv[i], context) then
      return
    end
    approved[i] = argv[i]
  end
  if rule.flags == nil then
    return #argv == #command and approved or nil
  end
  if type(rule.flags) ~= "table" then
    return
  end
  local i = #command + 1
  while i <= #argv do
    local flag = argv[i]
    if flag == "--" or flag == "-" or flag:sub(1, 1) ~= "-" then
      return
    end
    local key, inline = flag:match("^(%-%-[^=]+)=(.*)$")
    local policy = rule.flags[key or flag]
    local action, values = policy, "none"
    if type(policy) == "table" then
      action, values = policy.action or policy[1], policy.values or "none"
    end
    if action ~= "keep" and action ~= "drop" then
      return
    end
    if values == 0 then
      values = "none"
    end
    if inline ~= nil and (inline == "" or values == "none") then
      return
    end
    local last = i
    if type(values) == "number" and values >= 1 and values <= 64 and values % 1 == 0 then
      last = i + values - (inline ~= nil and 1 or 0)
      if last > #argv then
        return
      end
      for j = i + 1, last do
        if argv[j]:match("^%-") then
          return
        end
      end
    elseif values ~= "none" then
      return
    end
    if action == "keep" then
      for j = i, last do
        approved[#approved + 1] = argv[j]
      end
    end
    i = last + 1
  end
  return approved
end

local function option(global, domain, key)
  if domain[key] ~= nil then
    return domain[key]
  end
  return global[key]
end

--- Evaluate strictly against the owner-provided candidate. No rule means no launch.
function M.approve(record, global, domain, context)
  global = type(global) == "table" and global or {}
  domain = type(domain) == "table" and domain or {}
  if option(global, domain, "enabled") == false or type(record) ~= "table" then
    return
  end
  local argv = record.argv
  if type(argv) ~= "table" or #argv == 0 or #argv > 64 then
    return
  end
  for i = 1, #argv do
    if type(argv[i]) ~= "string" or argv[i] == "" or argv[i]:find("%c") then
      return
    end
  end
  local program = argv[1]:match("([^/]+)$")
  if
    program == nil
    or program ~= record.program
    or argv[1]:find("=", 1, true)
    or argv[1]:match("^-")
    or (argv[1]:find("/", 1, true) and not absolute(argv[1]))
  then
    return
  end
  local rule = option(
    type(global.trust) == "table" and global.trust or {},
    type(domain.trust) == "table" and domain.trust or {},
    program
  )
  if rule == nil and option(global, domain, "defaults") ~= false then
    rule = defaults[program]
  end
  if type(rule) == "table" then
    local ok, approved = pcall(filter, rule, record, context or {})
    if ok then
      return approved
    end
  end
end

local function settings(hollow, domain_name)
  local get = hollow.config.get
  if type(get) ~= "function" then
    return {}, {}
  end
  local global = get("resume")
  local domains = get("domains")
  local domain = type(domains) == "table" and domains[domain_name]
  domain = type(domain) == "table" and domain.resume
  return type(global) == "table" and global or {}, type(domain) == "table" and domain or {}
end

--- Query only when recovering a saved layout, then submit recovery exactly once.
function M.recover(hollow, session_id, opts, expected_host)
  local global, domain = settings(hollow, opts.domain)
  if option(global, domain, "enabled") == false then
    return hollow.term.attach_session(session_id, opts)
  end
  local submitted = false
  local function submit(result)
    if submitted then
      return
    end
    submitted = true
    local approvals = {}
    -- Read policy again after the async lookup in case the user changed it.
    global, domain = settings(hollow, opts.domain)
    if
      result
      and result.success
      and (not expected_host or result.host == expected_host)
      and (not result.root or option(global, domain, "allow_root") == true)
      and type(result.candidates) == "table"
    then
      for _, record in ipairs(result.candidates) do
        if
          type(record) == "table"
          and type(record.pane) == "number"
          and type(record.record) == "string"
          and type(record.argv) == "table"
        then
          local canonical = {}
          if type(record.canonical_cwd) == "string" and record.canonical_cwd == record.cwd then
            canonical[record.cwd] = true
          end
          for _, index in
            ipairs(type(record.canonical_args) == "table" and record.canonical_args or {})
          do
            local path = record.argv[index]
            if type(path) == "string" then
              canonical[path] = true
            end
          end
          local argv =
            M.approve(record, global, domain, { home = result.home, canonical = canonical })
          if argv then
            approvals[#approvals + 1] = { pane = record.pane, record = record.record, argv = argv }
          end
        end
      end
    end
    opts.resume_approvals = #approvals > 0 and approvals or nil
    if not pcall(hollow.term.attach_session, session_id, opts) and opts.on_complete then
      opts.on_complete({ success = false, outcome = "not_sent" })
    end
  end
  local ok, queued = pcall(hollow.term._resume_candidates, session_id, {
    domain = opts.domain,
    on_complete = submit,
  })
  if not ok or not queued then
    submit()
  end
end

return M
