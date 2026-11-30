---Mock resolver for tests and as the seam contract reference implementation.
---The seam a resolver must satisfy:
---  resolver.item_at({ bufnr, position, clients }, callback(err, root_item))
---  resolver.children({ direction, item }, callback(err, items))
---where items are lsp.CallHierarchyItem tables and errors are strings.
---Children items may carry call_range (an lsp.Range): the range of the
---call site the edge points at. Callers' ranges lie in the child's own
---file; callees' ranges lie in the parent's file (where the parent invokes
---the callee).
local M = {}

---@class ct.mock.ResolverSpec
---@field root ct.Item? item returned by item_at
---@field edges table<ct.Key, {callers: ct.Item[], callees: ct.Item[]}>? children by node key and direction

---@param spec ct.mock.ResolverSpec
---@return table resolver
M.new = function(spec)
  spec = spec or {}

  return {
    ---@param args { bufnr: integer, position: ct.Loc, clients: table[] }
    ---@param callback fun(err: string?, root_item: ct.Item?)
    item_at = function(args, callback)
      if spec.root == nil then
        callback("no callable found at cursor")
        return
      end
      callback(nil, spec.root)
    end,

    ---@param args { direction: ct.Direction, item: ct.Item }
    ---@param callback fun(err: string?, items: ct.Item[])
    children = function(args, callback)
      local key = require("calltree.tree").item_key(args.item)
      local edges = (spec.edges or {})[key]
      local items = edges and edges[args.direction] or nil
      if items == nil then
        callback("no edges for " .. key)
        return
      end
      callback(nil, items)
    end,
  }
end

return M
