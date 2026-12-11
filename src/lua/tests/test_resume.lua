local resume = require("hollow.resume")
local match = resume.match

local uuid = "12345678-1234-abcd-9876-1234567890ab"

local function record(program, ...)
  return { program = program, argv = { program, ... }, cwd = "/home/user/code/project" }
end

describe("program resume trust", function()
  it("allows only exact built-in command forms", function()
    assert.same(
      { "opencode", "--session", "ses_123" },
      resume.approve(record("opencode", "--session", "ses_123"))
    )
    assert.same({ "claude", "--resume", uuid }, resume.approve(record("claude", "--resume", uuid)))
    assert.same({ "codex", "resume", uuid }, resume.approve(record("codex", "resume", uuid)))
    assert.same(
      { "codex", "resume", uuid, "--no-daemon" },
      resume.approve(record("codex", "resume", uuid, "--no-daemon"))
    )
    assert.same({ "pi", "--session", uuid }, resume.approve(record("pi", "--session", uuid)))
    assert.is_nil(resume.approve(record("pi", "--session", "/tmp/session.jsonl")))
    assert.is_nil(resume.approve(record("pi", "--session", uuid, "--agent-dir", "/tmp/pi")))
    assert.is_nil(resume.approve(record("codex", "resume", "--last")))
    assert.is_nil(
      resume.approve(record("codex", "resume", uuid, "--dangerously-bypass-hook-trust"))
    )
    assert.is_nil(resume.approve(record("claude", "--resume", uuid, "--extra")))
    assert.is_nil(resume.approve({ program = "claude", argv = { "sh", "--resume", uuid } }))
  end)

  it("allows native OpenCode to reopen only the reported local session", function()
    assert.same(
      { "opencode-native", "--session", "ses_123" },
      resume.approve(record("opencode-native", "--session", "ses_123"))
    )
    assert.same(
      { "opencode-native", "--session", "ses_123", "--standalone" },
      resume.approve(record("opencode-native", "--session", "ses_123", "--standalone"))
    )
    assert.is_nil(resume.approve(record("opencode-native")))
    assert.is_nil(
      resume.approve(
        record("opencode-native", "--session", "ses_123", "--server", "https://example.com")
      )
    )
  end)

  it("requires owner-confirmed canonical paths within the configured directory", function()
    local context = { home = "/home/user", canonical = {} }
    local path = "/home/user/.local/state/nvim/sessions/project.vim"
    assert.is_nil(resume.approve(record("nvim", "-S", path), nil, nil, context))
    context.canonical[path] = true
    assert.same(
      { "nvim", "-S", path },
      resume.approve(record("nvim", "-S", path), nil, nil, context)
    )
    for _, outside in ipairs({
      "/home/user/.local/state/nvim/sessions-other/project.vim",
      "/home/user/.local/state/nvim/sessions/../outside.vim",
      "project.vim",
    }) do
      context.canonical[outside] = true
      assert.is_nil(resume.approve(record("nvim", "-S", outside), nil, nil, context))
    end
    local rule =
      { trust = { claude = { command = { "claude", "--resume", match.uuid }, dir = "~/code" } } }
    local claude = record("claude", "--resume", uuid)
    assert.is_nil(resume.approve(claude, rule, nil, context))
    context.canonical[claude.cwd] = true
    assert.same(claude.argv, resume.approve(claude, rule, nil, context))
  end)

  it("keeps and drops flags without accepting unknown or ambiguous arguments", function()
    local config = {
      trust = {
        claude = {
          command = { "claude", "--resume", match.uuid },
          flags = {
            ["--continue"] = "drop",
            ["--model"] = { "keep", values = 1 },
            ["--verbose"] = false,
          },
        },
      },
    }
    for _, model in ipairs({ { "--model", "sonnet" }, { "--model=sonnet" } }) do
      assert.same(
        { "claude", "--resume", uuid, unpack(model) },
        resume.approve(record("claude", "--resume", uuid, "--continue", unpack(model)), config)
      )
    end
    for _, args in ipairs({
      { "--model" },
      { "--model", "--verbose" },
      { "--model=" },
      { "--continue", "target" },
      { "--unknown" },
      { "--verbose" },
      { "--", "--continue" },
    }) do
      assert.is_nil(resume.approve(record("claude", "--resume", uuid, unpack(args)), config))
    end
  end)

  it("uses per-domain overrides without re-enabling a refused rule", function()
    local claude = record("claude", "--resume", uuid)
    assert.is_nil(resume.approve(claude, nil, { enabled = false }))
    assert.is_nil(resume.approve(claude, nil, { trust = { claude = false } }))
    assert.is_nil(resume.approve(claude, { defaults = false }))
    assert.same(claude.argv, resume.approve(claude, { defaults = false }, { defaults = true }))
    assert.same(claude.argv, resume.approve(claude, { enabled = false }, { enabled = true }))
  end)

  it("ignores candidates from a different host or an elevated owner by default", function()
    for _, reply in ipairs({ { host = "different" }, { host = "expected", root = true } }) do
      local attached
      local hollow = {
        config = {},
        term = {
          _resume_candidates = function(_, opts)
            reply.success = true
            local candidate = record("opencode", "--session", "ses_123")
            candidate.pane, candidate.record = 1, "fingerprint"
            reply.candidates = { candidate }
            opts.on_complete(reply)
            return true
          end,
          attach_session = function(_, opts)
            attached = opts
          end,
        },
      }
      resume.recover(hollow, "saved", { domain = "test" }, "expected")
      assert.is_table(attached)
      assert.is_nil(attached.resume_approvals)
    end
  end)

  it("applies a policy change while the candidate query is pending", function()
    local settings, query, attached
    local hollow = {
      config = {
        get = function(key)
          return key == "resume" and settings or nil
        end,
      },
      term = {
        _resume_candidates = function(_, opts)
          query = opts.on_complete
          return true
        end,
        attach_session = function(_, opts)
          attached = opts
        end,
      },
    }
    resume.recover(hollow, "saved", { domain = "test" }, "host")
    settings = { enabled = false }
    local candidate = record("opencode", "--session", "ses_123")
    candidate.pane, candidate.record = 1, "fingerprint"
    query({ success = true, host = "host", candidates = { candidate } })
    assert.is_table(attached)
    assert.is_nil(attached.resume_approvals)
  end)
end)
