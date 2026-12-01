-- Branch lookup reads <dir>/.git/HEAD through the discovery host: one small
-- read per project, never a git process.
local M = {}

local HEAD_LIMIT = 256

---@param bytes any
---@return string|nil
function M.parse_head(bytes)
  if type(bytes) ~= "string" then
    return nil
  end
  local line = bytes:match("^[^\r\n]*")
  local ref = line:match("^ref:%s*(%S+)%s*$")
  if ref then
    local branch = ref:gsub("^refs/heads/", "")
    return branch ~= "" and branch or nil
  end
  local sha = line:match("^(%x+)%s*$")
  if sha and (#sha == 40 or #sha == 64) then
    return sha:sub(1, 7)
  end
  return nil
end

---@return boolean
function M.enabled()
  return require("hollow.ui.workspace.source").switcher_state().git_branch == true
end

---@param host table
---@return boolean
function M.supported(host)
  return M.enabled()
    and type(host) == "table"
    and type(host.fs) == "table"
    and type(host.fs.read) == "function"
end

---@param dir string
---@return string
function M.head_path(dir)
  return dir .. (dir:sub(-1) == "/" and "" or "/") .. ".git/HEAD"
end

-- Starts the HEAD read; nil when the host cannot read. Callers own
-- cancellation and treat any failure as "no branch".
---@param host table
---@param dir string
---@return HollowPromise|nil
function M.read(host, dir)
  if not M.supported(host) then
    return nil
  end
  local ok, promise = pcall(host.fs.read, M.head_path(dir), { limit = HEAD_LIMIT })
  if not ok or type(promise) ~= "table" or type(promise.next) ~= "function" then
    return nil
  end
  return promise
end

---@param page any
---@return string|nil
function M.from_page(page)
  return type(page) == "table" and M.parse_head(page.bytes) or nil
end

return M
