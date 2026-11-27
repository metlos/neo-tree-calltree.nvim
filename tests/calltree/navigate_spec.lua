local source = require("calltree")
local tree = require("calltree.tree")
local mock = require("calltree.resolvers.mock")

-- Boot real neo-tree config so utils.get_appropriate_window has nt.config.
local nt = require("neo-tree")
nt.setup({ sources = { "calltree" }, default_source = "calltree" })
nt.ensure_config()

-- Renderer stub: capture what navigate renders, no real window.
local renderer = require("neo-tree.ui.renderer")
local shown
renderer.show_nodes = function(nodes, state)
  shown = { nodes = nodes, state = state }
end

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
  }
end

-- A window/buffer standing in for the LSP target: navigate reads cursor and
-- buffer name from state.lsp_winid/lsp_bufnr.
local buf_counter = 0
local function fake_target_buffer()
  buf_counter = buf_counter + 1
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "local function main()", "end" })
  vim.api.nvim_buf_set_name(buf, "/tmp/calltree_nav_target_" .. buf_counter .. ".lua")
  vim.api.nvim_win_set_buf(0, buf)
  return buf
end

describe("calltree source navigate", function()
  before_each(function()
    shown = nil
  end)

  it("renders root and one level of children via the resolver", function()
    local buf = fake_target_buffer()
    local state = {
      lsp_winid = 0,
      lsp_bufnr = buf,
      path = "/tmp/calltree_nav_target.lua",
      extra = {
        resolver = mock.new({
          root = item("main", "file:///a.lua"),
          edges = {
            ["file:///a.lua#0:0-0:4#main"] = {
              callers = { item("bar", "file:///b.lua") },
              callees = {},
            },
          },
        }),
        direction = "callers",
      },
    }
    -- navigate captures win/buf itself: point it at the stand-in window
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    local done = false
    source.navigate(state, nil, nil, function()
      done = true
    end)

    assert.is_truthy(shown, "navigate should render")
    local root = shown.nodes[1]
    assert.equal("root", root.type)
    assert.equal("Callers of main", root.name)
    assert.equal("main", root.children[1].name)
    assert.equal("bar", root.children[1].children[1].name)
    assert.is_truthy(done, "navigate callback invoked")
  end)

  it("shows an error root when the resolver cannot resolve a root item", function()
    local buf = fake_target_buffer()
    local state = {
      lsp_winid = 0,
      lsp_bufnr = buf,
      path = "/tmp/calltree_nav_target.lua",
      extra = {
        resolver = mock.new({}),
        direction = "callers",
      },
    }
    vim.api.nvim_win_set_cursor(0, { 1, 0 })

    source.navigate(state, nil, nil, nil)

    assert.is_truthy(shown)
    assert.equal("No callable found at cursor", shown.nodes[1].name)
    assert.same({}, shown.nodes[1].children)
  end)

  it("captures the target buffer from the current window", function()
    local buf = fake_target_buffer()
    local state = {}
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    source.navigate(state, nil, nil, nil)
    assert.equal(buf, state.lsp_bufnr)
    assert.matches("/tmp/calltree_nav_target_%d+%.lua$", state.path)
  end)
end)
