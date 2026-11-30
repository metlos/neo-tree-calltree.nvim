local source = require("calltree")
local tree = require("calltree.tree")
local mock = require("calltree.resolvers.mock")

-- Boot real neo-tree config so utils.get_appropriate_window has nt.config.
local nt = require("neo-tree")
nt.setup({ sources = { "calltree" }, default_source = "calltree" })
nt.ensure_config()

-- Renderer stub: capture what navigate renders, no real window. Models the
-- real renderer's parent_id semantics: a nil parent replaces the whole tree
-- (as NuiTree:set_nodes does), a parent id places the nodes as children.
local renderer = require("neo-tree.ui.renderer")
local shown
local stored_tree
renderer.show_nodes = function(nodes, state, parent_id)
  if parent_id == nil then
    stored_tree = { nodes = nodes }
    shown = { nodes = nodes, state = state }
    return
  end
  local parent = stored_tree and stored_tree.nodes[1]
  for _, candidate in ipairs(stored_tree and stored_tree.nodes or {}) do
    if candidate.id == parent_id then
      parent = candidate
      break
    end
  end
  parent.children = nodes
  shown = shown or { nodes = stored_tree.nodes, state = state }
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
    assert.equal("bar", root.children[1].name)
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

  describe("loading placeholders", function()
    it("shows a loading root while the focus item resolves", function()
      local buf = fake_target_buffer()
      local resolve
      local state = {
        lsp_winid = 0,
        lsp_bufnr = buf,
        path = "/tmp/calltree_nav_target.lua",
        extra = {
          resolver = {
            item_at = function(_, cb)
              resolve = cb
            end,
            children = function(_, cb)
              cb(nil, {})
            end,
          },
          direction = "callers",
        },
      }
      vim.api.nvim_win_set_cursor(0, { 1, 0 })

      source.navigate(state, nil, nil, nil)

      assert.is_truthy(shown, "placeholder rendered before the resolver answers")
      assert.equal("…", shown.nodes[1].name)
      assert.equal("calltree_root", shown.nodes[1].id)

      -- the resolved focus replaces the placeholder root
      shown = nil
      resolve(nil, item("main", "file:///a.lua"))
      assert.equal("Callers of main", shown.nodes[1].name)
    end)

    it("shows a placeholder child while the root's children resolve", function()
      local buf = fake_target_buffer()
      local resolve_children
      local state = {
        lsp_winid = 0,
        lsp_bufnr = buf,
        path = "/tmp/calltree_nav_target.lua",
        extra = {
          resolver = {
            item_at = function(_, cb)
              cb(nil, item("main", "file:///a.lua"))
            end,
            children = function(_, cb)
              resolve_children = cb
            end,
          },
          direction = "callers",
        },
      }
      vim.api.nvim_win_set_cursor(0, { 1, 0 })

      source.navigate(state, nil, nil, nil)

      assert.is_truthy(shown, "root rendered before the children resolve")
      assert.equal("Callers of main", shown.nodes[1].name)
      assert.equal(1, #shown.nodes[1].children, "placeholder child under the root")
      assert.equal("…", shown.nodes[1].children[1].name)
      assert.equal("calltree_root.loading", shown.nodes[1].children[1].id)

      -- the fetched children replace the placeholder
      shown = nil
      resolve_children(nil, { item("bar", "file:///b.lua") })
      assert.equal("bar", shown.nodes[1].children[1].name)
    end)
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
