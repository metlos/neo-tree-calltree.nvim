---Integration tests for the calltree UX commands: lazy expansion, re-root,
---direction toggle, jump-to-symbol. Real neo-tree renderer and windows with
---the mock resolver injected into the source state.

local nt = require("neo-tree")
local manager = require("neo-tree.sources.manager")
local mock = require("calltree.resolvers.mock")

nt.setup({ sources = { "calltree" }, default_source = "calltree" })
nt.ensure_config()
vim.cmd.source("/srcs/neo-tree.nvim/plugin/neo-tree.lua")

local TARGET = "/tmp/calltree_cmd_target.lua"
local BAR_FILE = "/tmp/calltree_cmd_b.lua"

local function item(name, uri, line)
  line = line or 0
  return {
    name = name,
    kind = 12,
    uri = uri,
    range = {
      start = { line = line, character = 0 },
      ["end"] = { line = line, character = #name },
    },
    selectionRange = {
      start = { line = line, character = 2 },
      ["end"] = { line = line, character = 2 + #name },
    },
  }
end

local function main_item()
  return item("main", "file://" .. TARGET, 0)
end

local function bar_item()
  return item("bar", "file://" .. BAR_FILE, 5)
end

local function fresh_resolver()
  return mock.new({
    root = main_item(),
    edges = {
      ["file://" .. TARGET .. "#0:0-0:4#main"] = {
        callers = { bar_item(), item("qux", "file:///tmp/calltree_cmd_c.lua", 1) },
        callees = { item("corge", "file:///tmp/calltree_cmd_c.lua", 9) },
      },
      ["file://" .. BAR_FILE .. "#5:0-5:3#bar"] = {
        callers = { main_item(), item("baz", "file:///tmp/calltree_cmd_c.lua", 3) },
        callees = {},
      },
      ["file:///tmp/calltree_cmd_c.lua#1:0-1:3#qux"] = {
        callers = {},
        callees = {},
      },
    },
  })
end

local function wait_for(predicate)
  assert.is_truthy(vim.wait(2000, predicate, 50), "condition not met in time")
end

local function open_calltree()
  local state = manager.get_state("calltree")
  state.extra = { direction = "callers", resolver = fresh_resolver() }
  vim.cmd("Neotree calltree left")
  wait_for(function()
    return state.tree ~= nil
  end)
  return state
end

describe("calltree commands", function()
  setup(function()
    vim.fn.writefile({ "local function main()", "end" }, TARGET)
    vim.fn.writefile({
      "line0",
      "line1",
      "line2",
      "line3",
      "line4",
      "local function bar()",
      "end",
    }, BAR_FILE)
  end)

  before_each(function()
    pcall(vim.cmd, "Neotree close")
    vim.cmd("edit " .. TARGET)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
  end)

  after_each(function()
    pcall(vim.cmd, "Neotree close")
  end)

  it("expands a node lazily through the resolver", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    -- cursor-style invocation, like a mapping would
    local _, linenr = state.tree:get_node("calltree_root.1")
    vim.api.nvim_win_set_cursor(state.winid, { linenr, 0 })
    state.commands.expand_node(state)

    wait_for(function()
      local bar = state.tree:get_node("calltree_root.1")
      return bar ~= nil and bar.loaded
    end)
    local bar = state.tree:get_node("calltree_root.1")
    assert.is_truthy(bar:is_expanded(), "bar expanded after fetch")
    assert.is_nil(state.tree:get_node("calltree_root.1.loading"), "placeholder gone")
    local names = vim.tbl_map(function(id)
      return state.tree:get_node(id).name
    end, bar:get_child_ids())
    assert.same({ "main ↻ recursive", "baz" }, names)
  end)

  it("marks children that repeat an ancestor as non-expandable", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    local bar = state.tree:get_node("calltree_root.1")
    state.commands.expand_node(state, bar)

    wait_for(function()
      return state.tree:get_node("calltree_root.1.1") ~= nil
    end)
    local repeat_node = state.tree:get_node("calltree_root.1.1") -- main again
    assert.is_truthy(repeat_node.extra.recursive)
    assert.equal(0, #repeat_node:get_child_ids())
    -- expanding the marker fetches nothing
    state.commands.expand_node(state, repeat_node)
    assert.equal(0, #repeat_node:get_child_ids())
  end)

  it("renders an edge-less node as a loaded leaf", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.2") ~= nil
    end)

    local qux = state.tree:get_node("calltree_root.2")
    state.commands.expand_node(state, qux)

    wait_for(function()
      return state.tree:get_node("calltree_root.2").loaded
    end)
    assert.equal(0, #state.tree:get_node("calltree_root.2"):get_child_ids())
  end)

  it("re-roots at a node keeping the direction", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    local bar = state.tree:get_node("calltree_root.1")
    state.commands.re_root(state, bar)

    wait_for(function()
      local root = state.tree:get_nodes()[1]
      return root.name == "Callers of bar"
    end)
    wait_for(function()
      return #state.tree:get_node("calltree_root"):get_child_ids() > 0
    end)
    local names = vim.tbl_map(function(id)
      return state.tree:get_node(id).name
    end, state.tree:get_node("calltree_root"):get_child_ids())
    table.sort(names)
    assert.same({ "baz", "main" }, names)
    assert.equal("callers", state.extra.direction)
  end)

  it("re-root on the merged root is a no-op", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    local root = state.tree:get_nodes()[1]
    state.commands.re_root(state, root)

    assert.equal("Callers of main", state.tree:get_nodes()[1].name)
    assert.equal("bar", state.tree:get_node("calltree_root.1").name)
  end)

  it("toggles direction at the current root without moving it", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)
    assert.equal("Callers of main", state.tree:get_nodes()[1].name)

    state.commands.toggle_direction(state)

    wait_for(function()
      local root = state.tree:get_nodes()[1]
      return root.name == "Callees of main"
    end)
    wait_for(function()
      return #state.tree:get_node("calltree_root"):get_child_ids() > 0
    end)
    local names = vim.tbl_map(function(id)
      return state.tree:get_node(id).name
    end, state.tree:get_node("calltree_root"):get_child_ids())
    assert.same({ "corge" }, names)
    assert.equal("callees", state.extra.direction)
  end)

  it("jumps to the symbol's selection range in the lsp window", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    local bar = state.tree:get_node("calltree_root.1")
    state.commands.jump_to_symbol(state, bar)

    assert.equal(state.lsp_winid, vim.api.nvim_get_current_win())
    local buf_name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(state.lsp_winid))
    assert.equal(BAR_FILE, buf_name)
    assert.same({ 6, 2 }, vim.api.nvim_win_get_cursor(state.lsp_winid))
  end)

  it("jumps to the focus definition from the merged root", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    state.commands.jump_to_symbol(state, state.tree:get_nodes()[1])

    assert.equal(state.lsp_winid, vim.api.nvim_get_current_win())
    local buf_name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(state.lsp_winid))
    assert.equal(TARGET, buf_name)
    assert.same({ 1, 2 }, vim.api.nvim_win_get_cursor(state.lsp_winid))
  end)

  it("jump on the error root is a no-op", function()
    local state = manager.get_state("calltree")
    state.extra = { direction = "callers", resolver = mock.new({}) }
    vim.cmd("Neotree calltree left")
    wait_for(function()
      return state.tree ~= nil
    end)

    state.commands.jump_to_symbol(state, state.tree:get_nodes()[1])

    assert.equal("No callable found at cursor", state.tree:get_nodes()[1].name)
  end)
end)
