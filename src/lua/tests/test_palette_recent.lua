package.path = "src/lua/?.lua;src/lua/?/init.lua;" .. package.path
local harness = require("tests.harness")

describe("recent palette actions", function()
  local function fixture(saved_files)
    local env = harness.boot()
    local h = env.hollow
    for path, contents in pairs(saved_files or {}) do
      env.recorded.files[path] = contents
    end
    local list
    local actions = {}
    for i = 1, 7 do
      actions[i] = { name = "example_" .. i, category = "tab" }
    end
    h.action.list = function()
      return actions
    end
    h.action.invoke = function(name)
      return { success = name ~= "example_7", error = "example failure" }
    end
    h.ui.notify.error = function() end
    h.ui.selectable_list = function(opts)
      list = opts
      return { nav = { index = 1 } }
    end
    h.ui.modal = function()
      return { close = function() end }
    end
    local function open(opts)
      h.ui.command_palette.open(opts)
      return list.items()
    end
    local function choose(name)
      for i, entry in ipairs(open()) do
        if entry.item and entry.item.name == name then
          list.on_activate(i)
          return
        end
      end
      error("missing action " .. name)
    end
    return open, choose, actions, env.recorded.files
  end

  it("restores the last five successful choices once each after a fresh boot", function()
    local open, choose, _, files = fixture()
    for i = 1, 7 do
      choose("example_" .. i)
    end
    choose("example_4")
    open = fixture(files)
    local flat = open()
    assert.are.equal("Recent", flat[1].label)
    local names = {}
    for _, row in ipairs(flat) do
      if row.item then
        table.insert(names, row.item.name)
      end
    end
    assert.are.same({
      "example_4",
      "example_6",
      "example_5",
      "example_3",
      "example_2",
      "example_1",
      "example_7",
    }, names)
    assert.are.equal("Tab", flat[7].label)
  end)

  it("keeps searches and custom lists independent and drops unavailable actions", function()
    local open, choose, actions = fixture()
    choose("example_3")
    assert.are.equal("Tab", open({ query = "example" })[1].label)
    local custom = open({ entries = { { name = "example_3", category = "workspace" } } })
    assert.are.equal("Workspace", custom[1].label)
    actions[3].available = function()
      return false
    end
    assert.are.equal("Tab", open()[1].label)
  end)
end)
