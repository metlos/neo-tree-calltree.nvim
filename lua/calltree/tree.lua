---Build and manipulate the calltree's neo-tree node tree from LSP callHierarchy items.
---Pure data manipulation: no vim API beyond pure uri conversion, no windows —
---unit-testable headless.
local kinds = require("calltree.kinds")

local M = {}

---@alias ct.Key string node identity: "<uri>#<range>#<name>"
---@alias ct.Direction "callers"|"callees"

---@class ct.Item : lsp.CallHierarchyItem subset used by the tree
---@field name string
---@field kind integer?
---@field uri string
---@field range lsp.Range
---@field selectionRange lsp.Range?
---@field detail string?

---@class ct.Edge where a node points: uri + range of its jump/preview target
---@field uri string
---@field range ct.LocRange

---@class ct.NodeExtra
---@field kind neotree.LspKindDisplay
---@field key ct.Key identity of the callable (uri + range + name)
---@field position ct.Loc start of the node's jump target (preview reads this)
---@field end_position ct.Loc end of the node's jump target (preview reads this)
---@field selection_range ct.LocRange range of the symbol's name
---@field edge ct.Edge? where this node points: the call site of the edge above
---when the resolver reported one, else the definition (root: the definition)
---@field item ct.Item the underlying callHierarchy item
---@field direction ct.Direction? direction of the tree (root node only)
---@field loaded boolean? whether the node's children were fetched already

---@class ct.Node
---@field id string neo-tree node id
---@field name string
---@field type "root"|"symbol"
---@field path string buffer uri/path
---@field children ct.Node[]?
---@field extra ct.NodeExtra

local function loc_of(position)
  return { position.line, position.character }
end

local function range_of(range)
  return { start = loc_of(range.start), ["end"] = loc_of(range["end"]) }
end

---Stable identity for a callable across resolvers: uri + full range + name.
---@param item ct.Item
---@return ct.Key
M.item_key = function(item)
  local r = item.range or item.selectionRange
  return string.format(
    "%s#%d:%d-%d:%d#%s",
    item.uri,
    r.start.line,
    r.start.character,
    r["end"].line,
    r["end"].character,
    item.name
  )
end

---Build a symbol node from a callHierarchy item.
---@param id string neo-tree node id
---@param item ct.Item
---@return ct.Node
M.make_node = function(id, item)
  ---@type ct.Node
  local node = {
    id = id,
    name = item.name,
    type = "symbol",
    path = vim.uri_to_fname(item.uri),
    children = {},
    extra = {
      kind = kinds.get_kind(item.kind),
      key = M.item_key(item),
      item = item,
    },
  }
  local r = item.range or item.selectionRange
  node.extra.position = loc_of(r.start)
  node.extra.end_position = loc_of(r["end"])
  if item.selectionRange then
    node.extra.selection_range = range_of(item.selectionRange)
  else
    node.extra.selection_range = range_of(r)
  end
  return node
end

---Build the "…" placeholder shown under a node while its children resolve.
---Marked loaded so a toggle on it is a no-op instead of a bogus refetch of
---the parent item.
---@param parent_id string id of the node whose children are loading
---@param item ct.Item the parent's item, giving the placeholder a position
---@return ct.Node
M.make_placeholder = function(parent_id, item)
  local node = M.make_node(parent_id .. ".loading", {
    name = "…",
    uri = item.uri,
    range = item.range,
  })
  node.extra.loaded = true
  return node
end

---Where the edge above a child points: the call site the resolver reported,
---else the child's own definition. A caller's call site lies in the child's
---own file (where the caller invokes the parent); a callee's call site lies
---in the parent's file (where the parent invokes the callee).
---@param parent_item ct.Item the parent of the edge
---@param direction ct.Direction
---@param item ct.Item the child item
---@return ct.Edge
M.edge_target = function(parent_item, direction, item)
  if item.call_range then
    local uri = direction == "callees" and parent_item.uri or item.uri
    return { uri = uri, range = range_of(item.call_range) }
  end
  return { uri = item.uri, range = M.make_node("x", item).extra.selection_range }
end

---Build the tree root: a single merged node that is both the tree's root
---and the focus callable, named "<direction label> <name>". Carrying the
---focus in the root makes the root jumpable and re-root-proof; its children
---are the focus's callers/callees.
---@param item ct.Item the resolved root callable
---@param direction ct.Direction
---@return ct.Node
M.make_root = function(item, direction)
  local root = M.make_node("calltree_root", item)
  root.name = M.direction_label(direction) .. " " .. item.name
  root.type = "root"
  root.extra.direction = direction
  root.extra.edge = { uri = item.uri, range = root.extra.selection_range }
  return root
end

---Direction display label used in the root node's name.
---@param direction ct.Direction
---@return string
M.direction_label = function(direction)
  if direction == "callers" then
    return "Callers of"
  elseif direction == "callees" then
    return "Callees of"
  end
  return "Calls"
end

---Append resolved children under the node with the given id, in place.
---Cycle keys default to the ancestor path down to the parent, so children
---that repeat any ancestor (the merged root included) are marked.
---@param root ct.Node the tree root from make_root
---@param parent_id string id of the node receiving children
---@param children ct.Item[] resolved callHierarchy items
---@param cycle_keys table<string, boolean>? ancestor-path keys
---@return ct.Node[] the appended nodes
M.append_children = function(root, parent_id, children, cycle_keys)
  local parent = M.find_node(root, parent_id)
  if not parent then
    return {}
  end
  if not cycle_keys then
    cycle_keys = {}
    for _, key in ipairs(M.path_keys(root, parent_id) or {}) do
      cycle_keys[key] = true
    end
  end
  parent.extra.loaded = true
  parent.children = parent.children or {}
  local appended = {}
  for i, item in ipairs(children or {}) do
    local edge = M.edge_target(parent.extra.item, root.extra.direction, item)
    local node = M.make_child_node(parent_id, i, item, cycle_keys, edge)
    table.insert(parent.children, node)
    table.insert(appended, node)
  end
  return appended
end

---Build one resolved child node; a child whose key is in `cycle_keys`
---(ancestor-path keys) is rendered as a non-expandable repeat marker.
---The child's position/path point at its edge (call site or definition) so
---jump and preview share one target.
---@param parent_id string id of the node receiving the child
---@param index integer position among the resolved children
---@param item ct.Item resolved callHierarchy item
---@param cycle_keys table<string, boolean>? ancestor-path keys
---@param edge ct.Edge? where the child points (from edge_target)
---@return ct.Node
M.make_child_node = function(parent_id, index, item, cycle_keys, edge)
  local node = M.make_node(parent_id .. "." .. index, item)
  if edge then
    node.extra.edge = edge
    node.extra.position = edge.range.start
    node.extra.end_position = edge.range["end"]
    node.path = vim.uri_to_fname(edge.uri)
  end
  if cycle_keys and cycle_keys[M.item_key(item)] then
    node.name = item.name .. " ↻ recursive"
    node.children = {}
    node.extra.recursive = true
    node.extra.loaded = true
  end
  return node
end

---Find the node with the given id anywhere in the tree.
---@param root ct.Node
---@param id string
---@return ct.Node?
M.find_node = function(root, id)
  if root.id == id then
    return root
  end
  for _, child in ipairs(root.children or {}) do
    local hit = M.find_node(child, id)
    if hit then
      return hit
    end
  end
  return nil
end

---Keys of every node on the path down to the node with the given id —
---the ancestor set for cycle marking (the merged root's key is included).
---@param root ct.Node
---@param id string
---@return string[]
M.path_keys = function(root, id)
  if root.id == id then
    return { root.extra.key }
  end
  for _, child in ipairs(root.children or {}) do
    local sub = M.path_keys(child, id)
    if sub then
      local keys = { root.extra.key }
      for _, key in ipairs(sub) do
        table.insert(keys, key)
      end
      return keys
    end
  end
  return nil
end

return M
