--Commands meant to be used by mappings in the calltree source: lazy
--expansion, re-root, direction toggle, jump-to-symbol.

local cc = require("neo-tree.sources.common.commands")
local utils = require("neo-tree.utils")
local manager = require("neo-tree.sources.manager")
local renderer = require("neo-tree.ui.renderer")
local tree = require("calltree.tree")

---@class neotree.sources.Calltree.Commands : neotree.sources.Common.Commands
---@field [string] neotree.TreeCommand
local M = {}
local SOURCE_NAME = "calltree"

M.refresh = utils.wrap(manager.refresh, SOURCE_NAME)
M.redraw = utils.wrap(manager.redraw, SOURCE_NAME)

M.show_debug_info = function(state)
  print(vim.inspect(state))
end

local get_state = function()
  return manager.get_state(SOURCE_NAME)
end

local get_resolver = function(state)
  return state.extra and state.extra.resolver or require("calltree.resolvers.auto")
end

local get_direction = function(state)
  return state.extra and state.extra.direction or "callers"
end

---Keys of the container root and every ancestor of the node — the set a new
---child is checked against for cycle marking.
---@param state neotree.State
---@param node NuiTree.Node
---@return table<string, boolean>
local function ancestor_keys(state, node)
  local keys = {}
  local current = node
  while current do
    if current.extra and current.extra.key then
      keys[current.extra.key] = true
    end
    local parent_id = current:get_parent_id()
    current = parent_id and state.tree:get_node(parent_id) or nil
  end
  return keys
end

---Render the current focus item and one level of children under it.
---Rebuilds the whole tree from state.extra.root_item, preserving nothing —
---expansion state resets, which is what re-root and toggle want.
---@param state neotree.State
---@param callback function? invoked after the tree is rendered
local function render_focus(state, callback)
  local root_item = state.extra.root_item
  if not root_item then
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
    if callback then
      callback()
    end
    return
  end
  local direction = get_direction(state)
  local root = tree.make_root(root_item, direction)
  local resolver = get_resolver(state)
  resolver.children({
    direction = direction,
    item = root_item,
  }, function(children_err, items)
    if not children_err and items then
      tree.append_children(root, root.id, items)
    end
    -- Expand the merged root so its callers/callees are visible.
    state.default_expanded_nodes = { root.id }
    renderer.show_nodes({ root }, state)
    if callback then
      callback()
    end
  end)
end

---Resolve and render the focus for a buffer position.
---@param state neotree.State
---@param position ct.Loc
---@param callback function? invoked after the tree is rendered
local function navigate_to_position(state, position, callback)
  get_resolver(state).item_at({
    bufnr = state.lsp_bufnr,
    position = position,
  }, function(err, root_item)
    if err or not root_item then
      state.extra.root_item = nil
      if err then
        vim.notify("calltree: " .. err, vim.log.levels.WARN)
      end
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
      if callback then
        callback()
      end
      return
    end
    state.extra.root_item = root_item
    render_focus(state, callback)
  end)
end

---Lazily expand a node: fetch its children through the resolver, place them
---under it, keep the expander visible. Recursive markers and already-loaded
---nodes are no-ops. In-flight fetches show a placeholder child that is
---replaced by the fetched children (or removed on error).
---@param state neotree.State
---@param node NuiTree.Node? defaults to the node under the cursor
M.expand_node = function(state, node)
  node = node or state.tree:get_node()
  if node.extra.recursive or node.extra.loaded or node.type == "root" then
    return
  end
  local resolver = get_resolver(state)
  local direction = get_direction(state)
  local item = node.extra.item
  local placeholder = tree.make_node(node.id .. ".loading", {
    name = "…",
    uri = item.uri,
    range = item.range,
  })
  placeholder.type = "symbol"
  placeholder.name = "…"
  renderer.show_nodes({ placeholder }, state, node.id)

  resolver.children({ direction = direction, item = item }, function(children_err, items)
    -- The tree may have been re-rooted or closed while the fetch was in
    -- flight; only place children if the node is still alive.
    local still_there = pcall(function()
      state.tree:get_node(node.id)
    end)
    if not still_there then
      return
    end
    local fetched = not children_err and items or {}
    local cycle_keys = ancestor_keys(state, node)
    local children = {}
    for i, child_item in ipairs(fetched) do
      local edge = tree.edge_target(item, direction, child_item)
      table.insert(children, tree.make_child_node(node.id, i, child_item, cycle_keys, edge))
    end
    renderer.show_nodes(children, state, node.id)
  end)
end

---Make the node under the cursor (or the given node) the new tree root,
---keeping the direction.
---@param state neotree.State
---@param node NuiTree.Node? defaults to the node under the cursor
M.re_root = function(state, node)
  node = node or state.tree:get_node()
  if node.type == "root" or node.extra.recursive then
    return
  end
  state.extra.root_item = node.extra.item
  render_focus(state)
end

---Flip callers/callees at the current root; the root item stays put.
---@param state neotree.State
M.toggle_direction = function(state)
  state.extra.direction = get_direction(state) == "callers" and "callees" or "callers"
  render_focus(state)
end

---Jump to the node's edge target in the originating window: the call site
---of the edge above the node when the resolver reported one, else the
---symbol's definition. The merged root jumps to the focus's definition; the
---item-less error root is a no-op. Cross-file: the target uri is opened (the
---tree spans files, unlike document_symbols whose symbols share one buffer).
---@param state neotree.State
---@param node NuiTree.Node? defaults to the node under the cursor
M.jump_to_symbol = function(state, node)
  node = node or state.tree:get_node()
  local edge = node.extra and node.extra.edge
  if not edge then
    return
  end
  local bufnr = vim.uri_to_bufnr(edge.uri)
  if not vim.api.nvim_buf_is_loaded(bufnr) then
    vim.fn.bufload(bufnr)
  end
  vim.api.nvim_set_current_win(state.lsp_winid)
  vim.api.nvim_set_current_buf(bufnr)
  vim.api.nvim_win_set_cursor(state.lsp_winid, { edge.range.start[1] + 1, edge.range.start[2] })
end

M.navigate = navigate_to_position

return vim.tbl_deep_extend("force", cc, M)
