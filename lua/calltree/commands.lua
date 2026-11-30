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

---Collapse every expanded node in the live tree. draw() preserves the old
---tree's expansion by node id, which would leak into the fresh nodes; the
---tree object itself is kept so nui renders in place (a replaced tree
---object would leave the buffer's stale tail lines behind).
---@param state neotree.State
local function collapse_expansion(state)
  if not state.tree then
    return
  end
  for _, id in ipairs(renderer.get_expanded_nodes(state.tree)) do
    state.tree:get_node(id):collapse()
  end
end

---Render the merged root with a "…" placeholder child while the root's own
---children resolve through the resolver; the fetched children (or nothing,
---on error) replace the placeholder. Expansion state resets, which is what
---re-root and toggle want. Used by first open, re-root, direction toggle
---and refresh — every path whose root children resolve async.
---@param state neotree.State
---@param callback function? invoked after the real children are rendered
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
  collapse_expansion(state)
  -- Expand the merged root so its callers/callees are visible; the
  -- placeholder below keeps the expander from flashing in empty.
  state.default_expanded_nodes = { root.id }
  renderer.show_nodes({ root }, state)
  renderer.show_nodes({ tree.make_placeholder(root.id, root_item) }, state, root.id)
  -- neo-tree wraps items in fresh NuiTree.Node objects; the wrapped node is
  -- the one whose _tree link the staleness check below can trust
  local live_root = state.tree and state.tree:get_node(root.id) or root

  resolver.children({
    direction = direction,
    item = root_item,
  }, function(children_err, items)
    -- render_focus may have run again (re-root/toggle/refresh) while the
    -- fetch was in flight; only the node-to-tree identity check survives
    -- id reuse.
    if live_root._tree ~= state.tree then
      return
    end
    local children = {}
    for i, child_item in ipairs(not children_err and items or {}) do
      local edge = tree.edge_target(root_item, direction, child_item)
      table.insert(children, tree.make_child_node(root.id, i, child_item, { [root.extra.key] = true }, edge))
    end
    renderer.show_nodes(children, state, root.id)
    if callback then
      callback()
    end
  end)
end

---Resolve and render the focus for a buffer position: a "…" root appears
---immediately and is replaced by the focus's tree (or the error root) once
---the resolver answers.
---@param state neotree.State
---@param position ct.Loc
---@param callback function? invoked after the tree is rendered
local function navigate_to_position(state, position, callback)
  local placeholder = tree.make_node("calltree_root", {
    name = "…",
    uri = "file://" .. (state.path or ""),
    range = { start = { line = 0, character = 0 }, ["end"] = { line = 0, character = 0 } },
  })
  -- root type so toggle/re-root/expand are no-ops on it: its item is a stub
  placeholder.type = "root"
  placeholder.children = nil
  state.default_expanded_nodes = nil
  renderer.show_nodes({ placeholder }, state)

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
  renderer.show_nodes({ tree.make_placeholder(node.id, item) }, state, node.id)

  resolver.children({ direction = direction, item = item }, function(children_err, items)
    -- The tree may have been re-rooted, refreshed or closed while the fetch
    -- was in flight. nui detaches replaced nodes (node._tree = nil), and a
    -- re-render reuses ids, so only node-to-tree identity is a reliable
    -- staleness check.
    if node._tree ~= state.tree then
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

---Strict expand/collapse toggle. On an expanded node: collapse. On a
---collapsed node with children: expand. On a not-yet-loaded node: lazy fetch
---through the resolver (placeholder mechanics as in expand_node). No-ops on
---non-expandable nodes: childless leaves, recursive markers, the root.
---@param state neotree.State
---@param node NuiTree.Node? defaults to the node under the cursor
M.toggle_node = function(state, node)
  node = node or state.tree:get_node()
  if node.extra.recursive or node.type == "root" then
    return
  end
  if node:is_expanded() then
    node:collapse()
    renderer.redraw(state)
    return
  end
  if node.loaded then
    node:expand()
    renderer.redraw(state)
    return
  end
  M.expand_node(state, node)
end

---Re-render the tree from the stored root item: children refetch lazily on
---re-expand. Expansion state resets, as in re-root.
---@param state neotree.State
M.refresh_root = function(state)
  render_focus(state)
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
