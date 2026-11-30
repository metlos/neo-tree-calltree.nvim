---Build and manipulate the calltree's neo-tree node tree from LSP callHierarchy items.
---Pure data manipulation: no vim API, no windows — unit-testable headless.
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

---@class ct.NodeExtra
---@field kind neotree.LspKindDisplay
---@field key ct.Key identity of the callable (uri + range + name)
---@field position ct.Loc start of the symbol's definition range
---@field end_position ct.Loc end of the symbol's definition range
---@field selection_range ct.LocRange range of the symbol's name (jump target)
---@field call_range ct.LocRange? range of the call site this node's edge points at (jump target fallback)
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
    path = item.uri,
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
  if item.call_range then
    node.extra.call_range = range_of(item.call_range)
  end
  return node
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
    local node = M.make_child_node(parent_id, i, item, cycle_keys)
    table.insert(parent.children, node)
    table.insert(appended, node)
  end
  return appended
end

---Build one resolved child node; a child whose key is in `cycle_keys`
---(ancestor-path keys) is rendered as a non-expandable repeat marker.
---@param parent_id string id of the node receiving the child
---@param index integer position among the resolved children
---@param item ct.Item resolved callHierarchy item
---@param cycle_keys table<string, boolean>? ancestor-path keys
---@return ct.Node
M.make_child_node = function(parent_id, index, item, cycle_keys)
  local node = M.make_node(parent_id .. "." .. index, item)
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
