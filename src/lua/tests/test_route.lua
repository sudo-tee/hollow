local harness = require("tests.harness")

describe("link routing", function()
  local hollow
  local recorded

  before_each(function()
    local env = harness.boot()
    hollow = env.hollow
    recorded = env.recorded
  end)

  it("passes link context and lets handlers perform arbitrary actions", function()
    local seen_request
    local unsubscribe = hollow.route.link(function(request)
      seen_request = request
      hollow.term.send_text("open " .. request.text .. "\r", request.pane.id)
      return { handled = true }
    end)

    local result = recorded.link_route_handler({
      url = "file:///tmp/project/main.zig:42",
      text = "src/main.zig:42",
      pane_id = 101,
      mods = 1,
      source = "quick_select",
      kind = "filename",
    })

    assert.is_true(result.handled, "route handler should suppress default opener")
    assert.equals("file:///tmp/project/main.zig:42", seen_request.url)
    assert.equals("src/main.zig:42", seen_request.text)
    assert.equals(101, seen_request.pane_id)
    assert.equals(101, seen_request.pane.id)
    assert.equals("/tmp/project", seen_request.pane.cwd)
    assert.equals("<S>", seen_request.mods)
    assert.equals("quick_select", seen_request.source)
    assert.equals("filename", seen_request.kind)
    assert.equals("open src/main.zig:42\r", recorded.send_text[1])
    assert.is_true(unsubscribe(), "unsubscribe should remove registered handler")
    assert.equals(false, unsubscribe(), "unsubscribe should be idempotent")
  end)

  it("tries handlers in order until one rewrites target", function()
    local order = {}
    local remove_first = hollow.route.link(function()
      order[#order + 1] = "first"
      return nil
    end)
    local remove_second = hollow.route.link(function(request)
      order[#order + 1] = "second"
      if request.url:match("^jira://") then
        return { url = "https://jira.example/browse/ISSUE-42" }
      end
      return nil
    end)
    local remove_third = hollow.route.link(function()
      order[#order + 1] = "third"
      return { handled = true }
    end)

    local result = recorded.link_route_handler({
      url = "jira://ISSUE-42",
      pane_id = 101,
      mods = 0,
      source = "click",
      kind = "url",
    })

    assert.equals("first,second", (table.concat(order, ",")))
    assert.equals("https://jira.example/browse/ISSUE-42", result.url)

    remove_first()
    remove_second()
    order = {}
    local handled = recorded.link_route_handler({
      url = "https://example.com",
      pane_id = 101,
      mods = 0,
      source = "click",
      kind = "url",
    })
    assert.equals("third", (table.concat(order, ",")))
    assert.is_true(handled.handled)
    remove_third()
  end)

  it("falls through when every handler declines", function()
    local unsubscribe = hollow.route.link(function()
      return false
    end)

    local result = recorded.link_route_handler({
      url = "https://example.com",
      pane_id = 101,
      mods = 0,
      source = "click",
      kind = "url",
    })

    assert.equals(nil, result)
    unsubscribe()
  end)
end)
