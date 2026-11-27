---Auto resolver: callHierarchy when the server supports it, references
---fallback otherwise. Detects the fallback by the callHierarchy resolver's
---unsupported signal and retries the same call on the fallback resolver.

local M = {}

local callhierarchy = require("calltree.resolvers.callhierarchy")
local references = require("calltree.resolvers.references")

---Run `fn(args)` on the primary resolver, retrying once on the fallback
---when the primary reports its unsupported signal.
---@param primary fun(args: table, callback: fun(err: string?, result: any))
---@param fallback fun(args: table, callback: fun(err: string?, result: any))
---@param unsupported string error string that triggers the fallback
---@param args table
---@param callback fun(err: string?, result: any)
local function with_fallback(primary, fallback, unsupported, args, callback)
  primary(args, function(err, result)
    if err == unsupported then
      fallback(args, callback)
    else
      callback(err, result)
    end
  end)
end

---@param args { bufnr: integer, position: ct.Loc }
---@param callback fun(err: string?, root_item: ct.Item?)
M.item_at = function(args, callback)
  with_fallback(callhierarchy.item_at, references.item_at, callhierarchy.UNSUPPORTED_ERROR, args, callback)
end

---@param args { direction: ct.Direction, item: lsp.CallHierarchyItem }
---@param callback fun(err: string?, items: lsp.CallHierarchyItem[]?)
M.children = function(args, callback)
  with_fallback(callhierarchy.children, references.children, callhierarchy.UNSUPPORTED_ERROR, args, callback)
end

return M
