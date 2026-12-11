package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

local function deferred_promise(cancelled)
  local resolve, reject, settled = nil, nil, false
  local promise = {}
  function promise:next(ok, err)
    resolve, reject = ok, err
    return self
  end
  function promise:cancel()
    if cancelled then
      cancelled.count = cancelled.count + 1
    end
  end
  return promise,
    function(value)
      if not settled and resolve then
        settled = true
        resolve(value)
      end
    end,
    function(err)
      if not settled and reject then
        settled = true
        reject(err)
      end
    end
end

describe("workspace host source", function()
  local env, hollow, pending, host, cancel_state, list_calls, stat_calls
  local function list_result(entries, next_offset, eof)
    return { entries = entries, next_offset = next_offset, eof = eof }
  end
  local function setup_host(id, generation)
    cancel_state = { count = 0 }
    host = { id = id or "host", generation = generation or "g1", fs = {} }
    function host.fs.list(path, opts)
      list_calls = list_calls + 1
      local p, resolve, reject = deferred_promise(cancel_state)
      pending[#pending + 1] =
        { kind = "list", path = path, opts = opts, resolve = resolve, reject = reject }
      return p
    end
    function host.fs.stat(path)
      stat_calls = stat_calls + 1
      local p, resolve, reject = deferred_promise(cancel_state)
      pending[#pending + 1] = {
        kind = "stat",
        path = path,
        resolve = function(kind)
          resolve({ kind = kind or "directory" })
        end,
        reject = reject,
      }
      return p
    end
  end
  local function configure(sources)
    hollow.ui.workspace.configure({ cache_ttl_ms = 100000, sources = sources })
  end
  local function call_for(kind, path)
    for i, operation in ipairs(pending) do
      if
        operation.kind == kind
        and (path == nil or operation.path == path)
        and not operation.used
      then
        operation.used = true
        return operation
      end
    end
  end

  before_each(function()
    env = harness.boot_workspace_switcher()
    hollow = env.hollow
    pending, list_calls, stat_calls = {}, 0, 0
    setup_host()
    hollow.read_dir = function()
      error("host source must not use local read_dir")
    end
    hollow.term.run_domain_process = function()
      error("host source must not invoke native/domain process")
    end
  end)

  it("keeps sync APIs immediate and preserves exact host path/name bytes", function()
    local root = "/projects/ "
    local rename, popen = os.rename, io.popen
    os.rename = function()
      error("host source must not path-probe locally")
    end
    io.popen = function()
      error("host source must not start a process")
    end
    configure({ { resolver = "ssh", domain = "remote", host = host, roots = { root } } })
    assert.are.equal(0, #hollow.ui.workspace.known_workspaces(true))
    os.rename, io.popen = rename, popen
    assert.are.equal(root, pending[1].path)
    pending[1].resolve(list_result({
      { name = " alpha " },
      { name = "line\nbreak" },
      { name = "bad/name" },
      { name = "bad\\name" },
      { name = ".." },
      { name = "\255" },
    }, nil, true))
    env.flush_deferred()
    assert.are.equal(4, stat_calls)
    for _, operation in ipairs(pending) do
      if operation.kind == "stat" then
        operation.resolve()
      end
    end
    local items = hollow.ui.workspace.known_workspaces()
    assert.are.equal(4, #items)
    assert.are.equal(" alpha ", items[1].name)
    assert.are.equal(root .. "/ alpha ", items[1].cwd)
    assert.are.equal("line\nbreak", items[2].name)
    assert.are.equal("bad\\name", items[3].name)
    assert.are.equal("\255", items[4].name)
  end)

  it("follows eof and next_offset even when page is short", function()
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    pending[1].resolve(list_result({ { name = "one" } }, 7, false))
    env.flush_deferred()
    assert.are.equal(2, #pending)
    assert.are.equal(7, pending[2].opts.offset)
    pending[2].resolve(list_result({ { name = "two" } }, nil, true))
    env.flush_deferred()
    assert.are.equal(2, stat_calls)
  end)

  it("publishes completed host scans for invalidated picker snapshots", function()
    local revisions = {}
    configure({ { host = host, roots = { "/p" } } })
    hollow.events.on("workspace:items_changed", function(event)
      revisions[#revisions + 1] = event.revision
    end)
    hollow.ui.workspace.known_workspaces(true)
    pending[1].resolve(list_result({ { name = "one" } }, nil, true))
    env.flush_deferred()
    assert.equals(0, #revisions)
    call_for("stat", "/p/one").resolve()
    env.flush_deferred()
    assert.equals(1, #revisions)
    assert.equals(
      harness.workspace_internal("source").switcher_state().host_scan_revision,
      revisions[1]
    )
    assert.equals("one", hollow.ui.workspace.known_workspaces()[1].name)
    assert.equals(1, #revisions)
  end)

  it("publishes host connection changes and refreshes pending sources", function()
    local connection, resolve = deferred_promise()
    local events = {}
    hollow.host.wsl = function()
      return connection
    end
    hollow.events.on("workspace:items_changed", function(event)
      if event.source == "hosts" then
        events[#events + 1] = event
      end
    end)
    configure({ { host = { type = "wsl", distro = "test" }, roots = { "/p" } } })
    assert.are.equal(0, #hollow.ui.workspace.known_workspaces())
    assert.are.equal(0, list_calls)
    resolve(host)
    assert.are.equal(0, #events)
    env.flush_deferred()
    assert.are.equal(1, #events)
    assert.are.equal(hollow.workspace.discovery.hosts.revision(), events[1].revision)
    hollow.ui.workspace.known_workspaces()
    assert.are.equal(1, list_calls)
  end)

  it("publishes failed host connections without retrying on picker refresh", function()
    local connection, _, reject = deferred_promise()
    local calls, events = 0, {}
    hollow.host.wsl = function()
      calls = calls + 1
      return connection
    end
    hollow.events.on("workspace:items_changed", function(event)
      if event.source == "hosts" then
        events[#events + 1] = event
      end
    end)
    configure({ { host = { type = "wsl", distro = "test" }, roots = { "/p" } } })
    reject({ message = "unavailable" })
    env.flush_deferred()
    assert.are.equal(1, #events)
    hollow.ui.workspace.known_workspaces()
    hollow.ui.workspace.known_workspaces()
    assert.are.equal(1, calls)
    assert.are.equal(0, list_calls)
  end)

  it("reuses an installed host when notification reenters discovery", function()
    local hosts = hollow.workspace.discovery.hosts
    local calls, observed = 0
    local spec = { type = "wsl", distro = "test" }
    hollow.host.wsl = function()
      calls = calls + 1
      return hollow.async.promise(function(resolve)
        resolve(host)
      end)
    end
    hollow.events.on("workspace:items_changed", function(event)
      if event.source == "hosts" then
        observed = hosts.prepare({ { host = spec, roots = { "/p" } } })[1].host
      end
    end)
    hosts.prepare({ { host = spec, roots = { "/p" } } })
    env.flush_deferred()
    assert.are.equal(1, calls)
    assert.are.equal(host, observed)
  end)

  it("keeps legacy descriptor conversion and warning deduplication in core", function()
    local descriptors = hollow.workspace.discovery.descriptors
    local warnings = {}
    hollow.ui.notify.warn = function(message)
      warnings[#warnings + 1] = message
    end
    local raw = { roots = { [[\\wsl$\Ubuntu\projects]] } }
    local first = assert(descriptors.source(raw))
    local second = assert(descriptors.source(raw))
    assert.are.same({ type = "wsl", distro = "Ubuntu" }, first.host)
    assert.are.same({ "/projects" }, first.roots)
    assert.are.same(first.roots, second.roots)
    assert.are.same({ [[\\wsl$\Ubuntu\projects]] }, raw.roots)
    assert.are.equal(1, #warnings)
    local invalid = { roots = { [[\\wsl$\Ubuntu\one]], [[\\wsl$\Debian\two]] } }
    local _, reason = descriptors.source(invalid)
    descriptors.warn_invalid(invalid, reason)
    descriptors.warn_invalid(invalid, reason)
    assert.are.equal(2, #warnings)
    assert.matches("mixed WSL distributions", warnings[2], 1, true)
  end)

  it("caps stat concurrency at four", function()
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    local entries = {}
    for i = 1, 20 do
      entries[i] = { name = "p" .. i }
    end
    pending[1].resolve(list_result(entries, nil, true))
    env.flush_deferred()
    assert.are.equal(4, stat_calls)
  end)

  it("isolates multiple sources on same host", function()
    configure({ { host = host, roots = { "/one" } }, { host = host, roots = { "/two" } } })
    hollow.ui.workspace.known_workspaces(true)
    pending[1].resolve(list_result({ { name = "same" } }, nil, true))
    env.flush_deferred()
    local stat = call_for("stat")
    stat.resolve()
    local second_list = call_for("list", "/two")
    second_list.resolve(list_result({ { name = "same" } }, nil, true))
    env.flush_deferred()
    call_for("stat").resolve()
    for _, op in ipairs(pending) do
      if op.kind == "stat" then
        op.resolve()
      end
    end
    local items = hollow.ui.workspace.known_workspaces()
    assert.are.equal(2, #items)
    assert.are_not.equal(items[1].id, items[2].id)
  end)

  it("cancels and ignores pending operations after reconfiguration", function()
    configure({ { host = host, roots = { "/old" } } })
    hollow.ui.workspace.known_workspaces(true)
    local old = pending[1]
    configure({ { host = host, roots = { "/new" } } })
    assert.is_true(cancel_state.count > 0)
    old.resolve(list_result({ { name = "stale" } }, nil, true))
    assert.are.equal(0, #hollow.ui.workspace.known_workspaces())
  end)

  it("invalidates immediately when host generation changes", function()
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    local old = pending[1]
    host.generation = "g2"
    assert.are.equal(0, #hollow.ui.workspace.known_workspaces())
    assert.is_true(cancel_state.count > 0)
    old.resolve(list_result({ { name = "stale" } }, nil, true))
  end)

  it("cancels in-flight requests when cache clears", function()
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    hollow.ui.workspace.clear_cache()
    assert.is_true(cancel_state.count > 0)
    pending[1].resolve(list_result({ { name = "stale" } }, nil, true))
    assert.are.equal(0, #hollow.ui.workspace.known_workspaces())
  end)

  it("caches terminal listing errors for cache ttl", function()
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    pending[1].reject("unavailable")
    assert.are.equal(0, #hollow.ui.workspace.known_workspaces())
    assert.are.equal(1, list_calls)
  end)

  it("does not rescan after immediate fulfillment or cached publication", function()
    host.fs.list = function()
      list_calls = list_calls + 1
      return {
        next = function(_, ok)
          ok(list_result({}, nil, true))
        end,
      }
    end
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    assert.are.equal(1, list_calls)
    hollow.ui.workspace.known_workspaces()
    assert.are.equal(1, list_calls)
  end)

  it("refreshes open picker items after host scan revision changes", function()
    configure({ { host = host, roots = { "/p" } } })
    local options
    local old_open = hollow.ui.select.open
    hollow.ui.select.open = function(opts)
      options = opts
    end
    hollow.ui.workspace.open_switcher()
    hollow.ui.select.open = old_open
    pending[1].resolve(list_result({ { name = "live" } }, nil, true))
    env.flush_deferred()
    local op = call_for("stat")
    op.resolve()
    local items = options.items()
    assert.are.equal("live", items[#items].name)
  end)

  it("treats malformed explicit host as host error, never legacy resolver", function()
    local invoked = false
    hollow.term.run_domain_process = function()
      invoked = true
    end
    configure({ { host = false, resolver = "ssh", domain = "x", roots = { "/p" } } })
    assert.are.equal(0, #hollow.ui.workspace.known_workspaces())
    assert.is_false(invoked)
  end)

  it("force refresh starts a new scan even when completed cache is fresh", function()
    host.fs.list = function()
      list_calls = list_calls + 1
      return {
        next = function(_, ok)
          ok(list_result({}, nil, true))
        end,
      }
    end
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    env.flush_deferred()
    assert.are.equal(1, list_calls)
    hollow.ui.workspace.known_workspaces(true)
    env.flush_deferred()
    assert.are.equal(2, list_calls)
  end)

  it("terminates a malformed non-promise without retrying on every query", function()
    host.fs.list = function()
      list_calls = list_calls + 1
      return nil
    end
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    env.flush_deferred()
    hollow.ui.workspace.known_workspaces()
    env.flush_deferred()
    assert.are.equal(1, list_calls)
  end)

  it("rejects empty nonterminal pages instead of unbounded pagination", function()
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    pending[1].resolve(list_result({}, 1, false))
    env.flush_deferred()
    hollow.ui.workspace.known_workspaces()
    assert.are.equal(1, list_calls)
  end)

  it("hides discovered rows for a directory that is already open", function()
    env.host_api.get_pane_cwd = function()
      return "/p/same/"
    end
    configure({ { host = host, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    pending[1].resolve(list_result({ { name = "same" } }, nil, true))
    env.flush_deferred()
    call_for("stat").resolve()
    local rows = {}
    for _, item in ipairs(hollow.ui.workspace.items()) do
      if item.cwd and item.cwd:match("^/p/same") then
        rows[#rows + 1] = item
      end
    end
    assert.are.equal(1, #rows)
    assert.is_true(rows[1].is_open)
  end)

  it("does not merge same named paths from different hosts", function()
    local other = { id = "different", generation = "g1", fs = host.fs }
    configure({ { host = host, roots = { "/p" } }, { host = other, roots = { "/p" } } })
    hollow.ui.workspace.known_workspaces(true)
    pending[1].resolve(list_result({ { name = "same" } }, nil, true))
    env.flush_deferred()
    call_for("stat").resolve()
    pending[#pending].resolve(list_result({ { name = "same" } }, nil, true))
    env.flush_deferred()
    call_for("stat").resolve()
    local items = {}
    for _, item in ipairs(hollow.ui.workspace.items()) do
      if item.host_id then
        items[#items + 1] = item
      end
    end
    assert.are.equal(2, #items)
    assert.are_not.equal(items[1].id, items[2].id)
  end)

  describe("git branch", function()
    local function install_read()
      function host.fs.read(path, opts)
        local p, resolve, reject = deferred_promise(cancel_state)
        pending[#pending + 1] = {
          kind = "read",
          path = path,
          opts = opts,
          resolve = function(bytes)
            resolve({ bytes = bytes, eof = true })
          end,
          reject = reject,
        }
        return p
      end
    end
    local function with_read()
      hollow.ui.workspace.configure({ git_branch = true })
      install_read()
    end

    it("parses branch refs and detached heads", function()
      local git = harness.workspace_internal("git")
      assert.are.equal("main", git.parse_head("ref: refs/heads/main\n"))
      assert.are.equal("feat/x", git.parse_head("ref: refs/heads/feat/x"))
      assert.are.equal("1234567", git.parse_head(string.rep("1234567890", 4) .. "\n"))
      assert.is_nil(git.parse_head("gitdir: /repo/.git/worktrees/x\n"))
      assert.is_nil(git.parse_head("abc\n"))
    end)

    it("reads .git/HEAD of each discovered directory", function()
      with_read()
      configure({ { host = host, roots = { "/p" } } })
      hollow.ui.workspace.known_workspaces(true)
      pending[1].resolve(list_result({ { name = "repo" }, { name = "plain" } }, nil, true))
      env.flush_deferred()
      call_for("stat", "/p/repo").resolve()
      call_for("stat", "/p/plain").resolve()
      local head = call_for("read", "/p/repo/.git/HEAD")
      assert.are.equal(256, head.opts.limit)
      head.resolve("ref: refs/heads/main\n")
      call_for("read", "/p/plain/.git/HEAD").reject({ code = "not_found" })
      env.flush_deferred()
      local by_name = {}
      for _, item in ipairs(hollow.ui.workspace.known_workspaces()) do
        by_name[item.name] = item
      end
      assert.are.equal("main", by_name.repo.branch)
      assert.is_nil(by_name.plain.branch)
    end)

    it("shows the discovered branch on the open workspace at the same cwd", function()
      with_read()
      env.host_api.get_pane_cwd = function()
        return "/p/repo"
      end
      configure({ { host = host, roots = { "/p" } } })
      hollow.ui.workspace.known_workspaces(true)
      pending[1].resolve(list_result({ { name = "repo" } }, nil, true))
      env.flush_deferred()
      call_for("stat").resolve()
      call_for("read").resolve("ref: refs/heads/dev\n")
      env.flush_deferred()
      local open
      for _, item in ipairs(hollow.ui.workspace.items()) do
        if item.is_open then
          open = item
        end
      end
      assert.are.equal("dev", open.branch)
    end)

    it("skips reads by default", function()
      install_read()
      configure({ { host = host, roots = { "/p" } } })
      hollow.ui.workspace.known_workspaces(true)
      pending[1].resolve(list_result({ { name = "repo" } }, nil, true))
      env.flush_deferred()
      call_for("stat").resolve()
      env.flush_deferred()
      assert.is_nil(call_for("read"))
      assert.are.equal("repo", hollow.ui.workspace.known_workspaces()[1].name)
    end)
  end)
end)
