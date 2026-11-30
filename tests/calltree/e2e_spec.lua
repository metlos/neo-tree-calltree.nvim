--End-to-end: :Neotree calltree opens a window and renders through the real
--neo-tree renderer (window, mappings, components) with the mock resolver.

local nt = require("neo-tree")
local manager = require("neo-tree.sources.manager")

local function item(name, uri)
  return {
    name = name,
    kind = 12,
    uri = uri,
    range = {
      start = { line = 0, character = 0 },
      ["end"] = { line = 0, character = #name },
    },
  }
end

describe(":Neotree calltree end to end", function()
  it("opens a window with a rendered calltree", function()
    local test_file = "/tmp/calltree_e2e_target.lua"
    vim.fn.writefile({ "local function main()", "end" }, test_file)
    vim.cmd("edit " .. test_file)

    vim.cmd.source("/srcs/neo-tree.nvim/plugin/neo-tree.lua")

    nt.setup({ sources = { "calltree" }, default_source = "calltree" })
    nt.ensure_config()

    -- inject mock resolver into the source state before navigating
    local state = manager.get_state("calltree")
    state.extra = state.extra or {}
    state.extra.direction = "callers"
    state.extra.resolver = require("calltree.resolvers.mock").new({
      root = item("main", "file:///a.lua"),
      edges = {
        ["file:///a.lua#0:0-0:4#main"] = {
          callers = { item("caller_one", "file:///b.lua") },
        },
      },
    })

    vim.cmd("Neotree calltree left")

    -- window opens and tree renders async; poll for the tree
    local found = vim.wait(2000, function()
      return state.tree ~= nil
    end, 50)
    assert.is_truthy(found, "tree rendered")
    local nodes = state.tree:get_nodes()
    assert.equal("calltree_root", nodes[1].id)
    assert.equal("Callers of main", nodes[1].name)
    assert.equal(1, #state.tree:get_nodes("calltree_root"), "one caller rendered directly under the merged root")

    -- clean up so other specs see a pristine window layout
    local ok, err = pcall(function()
      local lines = vim.api.nvim_buf_get_lines(state.bufnr, 0, -1, false)
      local joined = table.concat(lines, "\n")
      assert.truthy(joined:find("main", 1, true), "root callable name in buffer: " .. joined)
      -- the caller's location suffix: path relative to cwd plus 1-based line
      assert.truthy(joined:find("b%.lua:1", 1), "caller location column in buffer: " .. joined)
    end)
    vim.cmd("Neotree close")
    assert.is_truthy(ok, err)
  end)
end)
