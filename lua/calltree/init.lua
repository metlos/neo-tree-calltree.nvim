--This file should have all functions that are in the public api and either set
--or read the state of this source.

local utils = require("neo-tree.utils")
local renderer = require("neo-tree.ui.renderer")
local tree = require("calltree.tree")
local mock_resolver = require("calltree.resolvers.mock")

local default_direction = "callers"

---@class neotree.sources.Calltree : neotree.Source
local M = {
  name = "calltree",
  display_name = " 󰬌 Calltree ",
}

local get_state = function()
  return require("neo-tree.sources.manager").get_state(M.name)
end

---Render the tree built for `state` into the neo-tree window.
---@param state neotree.State
---@param root ct.Node?
local function show(state, root)
  if not root then
    renderer.show_nodes({
      {
        id = "calltree_root",
        name = "No callable found at cursor",
        type = "root",
        path = state.path or "",
        children = {},
        extra = { kind = require("calltree.kinds").get_kind(0), key = "root" },
      },
    }, state)
    return
  end
  renderer.show_nodes({ root }, state)
end

---Navigate the calltree source: resolve the callable under the cursor of the
---originating buffer and render root + one level of children.
---@param state neotree.State
---@param path string? ignored; the root comes from the cursor position
---@param path_to_reveal string? unused
---@param callback function? called after the tree is rendered
---@param async boolean? unused; resolution is always async through the resolver
M.navigate = function(state, path, path_to_reveal, callback, async)
  state.lsp_winid, _ = utils.get_appropriate_window(state)
  state.lsp_bufnr = vim.api.nvim_win_get_buf(state.lsp_winid)
  state.path = vim.api.nvim_buf_get_name(state.lsp_bufnr)

  local direction = state.extra and state.extra.direction or default_direction
  local resolver = state.extra and state.extra.resolver or mock_resolver.new({})

  local row, col = unpack(vim.api.nvim_win_get_cursor(state.lsp_winid)) --[[@diagnostic disable-line:deprecated]]
  resolver.item_at({
    bufnr = state.lsp_bufnr,
    position = { row - 1, col },
  }, function(err, root_item)
    if err or not root_item then
      show(state, nil)
      if type(callback) == "function" then
        callback()
      end
      return
    end
    local root = tree.make_root(root_item, direction)
    local root_node = root.children[1]
    resolver.children({
      direction = direction,
      item = root_node.extra.item,
    }, function(children_err, items)
      if not children_err and items then
        tree.append_children(root, root_node.id, items)
      end
      show(state, root)
      if type(callback) == "function" then
        callback()
      end
    end)
  end)
end

---@class (exact) neotree.Config.Calltree : neotree.Config.Source
---@field direction ct.Direction? initial direction: "callers" (default) or "callees"
---@field renderers neotree.Config.DocumentSymbols.Renderers?

---Default config seeded into neo-tree's config for this source.
M.default_config = {
  renderers = {
    root = {
      { "indent" },
      { "icon", default = "C" },
      { "name", zindex = 10 },
    },
    symbol = {
      { "indent", with_expanders = true },
      { "kind_icon", default = "?" },
      {
        "container",
        content = {
          { "name", zindex = 10 },
        },
      },
    },
  },
  window = {
    mappings = {
      ["<cr>"] = "jump_to_symbol",
      ["o"] = "jump_to_symbol",
    },
  },
}

---Configures the source, called by neo-tree's setup.
---@param config neotree.Config.Calltree
---@param global_config neotree.Config.Base
M.setup = function(config, global_config)
  -- Resolver selection lands with the callHierarchy resolver ticket; the mock
  -- resolver stands in until then. state.extra overrides win for tests.
  default_direction = config.direction or "callers"
end

return M
