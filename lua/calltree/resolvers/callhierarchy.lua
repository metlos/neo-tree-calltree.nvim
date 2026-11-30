---LSP callHierarchy resolver: resolves a callable's callers/callees via the
---callHierarchy protocol (prepareCallHierarchy + incoming/outgoingCalls).
---Falls back to the innermost enclosing documentSymbol when prepare returns
---nothing at the exact position, and signals "no client supports
---callHierarchy" when no attached client advertises the capability.

local M = {}

local lsp = require("calltree.resolvers.lsp")

---Error handed back when no attached client supports callHierarchy; the
---auto resolver keys off exactly this string to engage the references
---fallback.
M.UNSUPPORTED_ERROR = "no client supports callHierarchy"

local CAPABILITY = "callHierarchyProvider"

---@param bufnr integer
---@return table[] clients attached to bufnr advertising callHierarchyProvider
local function callhierarchy_clients(bufnr)
  return lsp.clients_with_capability(bufnr, CAPABILITY)
end

---Prepare the callHierarchy item at a position on one client.
---@param client table vim.lsp.Client
---@param bufnr integer
---@param position ct.Loc
---@param callback fun(result: lsp.CallHierarchyItem[]?)
local function request_prepare(client, bufnr, position, callback)
  lsp.request(
    client,
    "textDocument/prepareCallHierarchy",
    {
      textDocument = { uri = vim.uri_from_bufnr(bufnr) },
      position = { line = position[1], character = position[2] },
    },
    bufnr,
    function(result, err)
      callback(err and nil or result)
    end
  )
end

---Resolve incoming/outgoing edges for an item on one client.
---incoming/outgoingCalls return CallHierarchyCall[]; the item sits in .from
---(callers) or .to (callees), and fromRanges holds the call sites of the
---edge — the first range is kept as the item's call_range. Errors resolve
---to an empty item list.
---@param client table vim.lsp.Client
---@param bufnr integer
---@param direction ct.Direction
---@param item lsp.CallHierarchyItem
---@param callback fun(result: lsp.CallHierarchyItem[]?)
local function request_edges(client, bufnr, direction, item, callback)
  local method = direction == "callers" and "callHierarchy/incomingCalls" or "callHierarchy/outgoingCalls"
  lsp.request(client, method, { item = item }, bufnr, function(result, err)
    local items = {}
    for _, call in ipairs(err and {} or result or {}) do
      local edge = direction == "callers" and call.from or call.to
      if edge then
        edge.call_range = (call.fromRanges or {})[1]
        table.insert(items, edge)
      end
    end
    callback(items)
  end)
end

---Rank an item for best-match picking: containing the position beats not
---containing it, then the smallest span wins (innermost symbol).
---@param position ct.Loc
---@param item lsp.CallHierarchyItem
---@return integer rank lower is better
local function rank_item(position, item)
  local r = item.selectionRange or item.range
  local span = (r["end"].line - r.start.line) * 4096 + (r["end"].character - r.start.character)
  local contains = r.start.line <= position[1] and position[1] <= r["end"].line
  return (contains and 0 or 1000000) + span
end

---Pick the best prepare result for a position: an item whose range contains
---the position, innermost first; falls back to the smallest range.
---@param position ct.Loc
---@param items lsp.CallHierarchyItem[]
---@return lsp.CallHierarchyItem?
local function pick_best(position, items)
  local best, best_rank
  for _, item in ipairs(items) do
    local rank = rank_item(position, item)
    if not best or rank < best_rank then
      best, best_rank = item, rank
    end
  end
  return best
end

---Resolve the callable at a buffer position into a callHierarchy item:
---prepare at the position first, innermost enclosing documentSymbol as
---fallback when prepare yields nothing usable.
---@param args { bufnr: integer, position: ct.Loc }
---@param callback fun(err: string?, root_item: ct.Item?)
M.item_at = function(args, callback)
  local bufnr, position = args.bufnr, args.position
  local clients = callhierarchy_clients(bufnr)
  if #clients == 0 then
    callback(M.UNSUPPORTED_ERROR)
    return
  end

  local starts = vim.tbl_map(function(client)
    return function(done)
      request_prepare(client, bufnr, position, function(items)
        local best = items and pick_best(position, items) or nil
        done(best and { best } or nil)
      end)
    end
  end, clients)
  lsp.merge_requests(starts, lsp.dedupe_flattened, function(items)
    local item = items[1]
    if item then
      callback(nil, item)
      return
    end
    lsp.request_document_symbols(clients[1], bufnr, function(symbols)
      local sym = lsp.innermost_containing(symbols, position, vim.uri_from_bufnr(bufnr))
      if sym then
        callback(nil, sym)
      else
        callback("no callable found")
      end
    end)
  end)
end

---Resolve the callers or callees of a callHierarchy item, merged and deduped
---across every attached client that supports callHierarchy.
---@param args { direction: ct.Direction, item: lsp.CallHierarchyItem }
---@param callback fun(err: string?, items: lsp.CallHierarchyItem[]?)
M.children = function(args, callback)
  local direction, item = args.direction, args.item
  local bufnr = vim.uri_to_bufnr(item.uri)
  local clients = callhierarchy_clients(bufnr)
  if #clients == 0 then
    callback(M.UNSUPPORTED_ERROR)
    return
  end
  local starts = vim.tbl_map(function(client)
    return function(done)
      request_edges(client, bufnr, direction, item, done)
    end
  end, clients)
  lsp.merge_requests(starts, lsp.dedupe_flattened, function(items)
    callback(nil, items)
  end)
end

return M
