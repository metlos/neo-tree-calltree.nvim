---LSP callHierarchy resolver: resolves a callable's callers/callees via the
---callHierarchy protocol (prepareCallHierarchy + incoming/outgoingCalls).
---Falls back to the innermost enclosing documentSymbol when prepare returns
---nothing at the exact position, and signals "no client supports
---callHierarchy" when no attached client advertises the capability.
local M = {}

local tree = require("calltree.tree")

-- Requests are merged across clients and must all settle within this window.
local REQUEST_TIMEOUT_MS = 5000

---@param client table vim.lsp.Client
---@return boolean whether the client advertises callHierarchyProvider
local function supports_callhierarchy(client)
  local caps = client.server_capabilities or {}
  return caps.callHierarchyProvider == true
end

---@param bufnr integer
---@return table[] clients attached to bufnr advertising callHierarchyProvider
local function callhierarchy_clients(bufnr)
  local clients = {}
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
    if supports_callhierarchy(client) then
      table.insert(clients, client)
    end
  end
  return clients
end

---Prepare the callHierarchy item at a position on one client.
---The handler may fire synchronously (in-process servers) or later.
---@param client table vim.lsp.Client
---@param bufnr integer
---@param position ct.Loc
---@param callback fun(result: lsp.CallHierarchyItem[]?)
local function request_prepare(client, bufnr, position, callback)
  client:request("textDocument/prepareCallHierarchy", {
    textDocument = { uri = vim.uri_from_bufnr(bufnr) },
    position = { line = position[1], character = position[2] },
  }, function(err, result)
    callback(err and nil or result)
  end, bufnr)
end

---Resolve incoming/outgoing edges for an item on one client.
---incoming/outgoingCalls return CallHierarchyCall[]; the item sits in .from
---(callers) or .to (callees). Errors resolve to an empty item list.
---@param client table vim.lsp.Client
---@param bufnr integer
---@param direction ct.Direction
---@param item lsp.CallHierarchyItem
---@param callback fun(result: lsp.CallHierarchyItem[]?)
local function request_edges(client, bufnr, direction, item, callback)
  local method = direction == "callers" and "callHierarchy/incomingCalls" or "callHierarchy/outgoingCalls"
  client:request(method, { item = item }, function(err, result)
    local items = {}
    for _, call in ipairs(err and {} or result or {}) do
      local edge = direction == "callers" and call.from or call.to
      if edge then
        table.insert(items, edge)
      end
    end
    callback(items)
  end, bufnr)
end

---Deduplicate callHierarchy items by stable key (uri + range + name).
---@param items lsp.CallHierarchyItem[]
---@return lsp.CallHierarchyItem[]
local function dedupe(items)
  local seen, unique = {}, {}
  for _, item in ipairs(items) do
    local key = tree.item_key(item)
    if not seen[key] then
      seen[key] = true
      table.insert(unique, item)
    end
  end
  return unique
end

---Run per-client request functions, merge their item lists, dedupe by key,
---and call back once — when all complete or after the timeout, whichever
---comes first (late responses after the timeout are dropped).
---@param starts table fun(done: fun(result: lsp.CallHierarchyItem[]?))
---@param callback fun(items: lsp.CallHierarchyItem[])
local function merge_requests(starts, callback)
  local results, remaining, settled = {}, #starts, false
  local finish = function()
    if settled then
      return
    end
    settled = true
    local items = {}
    for _, result in ipairs(results) do
      for _, item in ipairs(result) do
        table.insert(items, item)
      end
    end
    callback(dedupe(items))
  end

  for _, start in ipairs(starts) do
    start(function(result)
      if result then
        table.insert(results, result)
      end
      remaining = remaining - 1
      if remaining == 0 then
        finish()
      end
    end)
  end
  vim.defer_fn(finish, REQUEST_TIMEOUT_MS)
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

---Convert a DocumentSymbol to a callHierarchy item shaped for the tree.
---@param sym table lsp.DocumentSymbol
---@param uri string
---@return lsp.CallHierarchyItem
local function symbol_to_item(sym, uri)
  return {
    name = sym.name,
    kind = sym.kind,
    uri = uri,
    range = sym.range,
    selectionRange = sym.selectionRange or sym.range,
  }
end

---Find the innermost documentSymbol containing position, flattened from the
---hierarchy; deeper symbols win over their ancestors.
---@param symbols table? lsp.DocumentSymbol[]
---@param position ct.Loc
---@param depth integer
---@param uri string uri of the buffer the symbols came from
---@param best { depth: integer, item: lsp.CallHierarchyItem }?
---@return { depth: integer, item: lsp.CallHierarchyItem }?
local function innermost_symbol(symbols, position, depth, uri, best)
  for _, sym in ipairs(symbols or {}) do
    local range = sym.range or (sym.location and sym.location.range)
    local contains = range and range.start.line <= position[1] and position[1] <= range["end"].line
    if contains and (best == nil or depth > best.depth) then
      best = { depth = depth, item = symbol_to_item(sym, uri) }
    end
    best = innermost_symbol(sym.children, position, depth + 1, uri, best)
  end
  return best
end

---Innermost enclosing documentSymbol for a position, via one client.
---@param client table vim.lsp.Client
---@param bufnr integer
---@param position ct.Loc
---@param callback fun(item: lsp.CallHierarchyItem?)
local function enclosing_symbol(client, bufnr, position, callback)
  client:request("textDocument/documentSymbol", {
    textDocument = { uri = vim.uri_from_bufnr(bufnr) },
  }, function(err, result)
    if err or type(result) ~= "table" then
      callback(nil)
      return
    end
    local best = innermost_symbol(result, position, 0, vim.uri_from_bufnr(bufnr), nil)
    callback(best and best.item or nil)
  end, bufnr)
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
    callback("no client supports callHierarchy")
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
  merge_requests(starts, function(items)
    local item = items[1]
    if item then
      callback(nil, item)
      return
    end
    enclosing_symbol(clients[1], bufnr, position, function(sym)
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
    callback("no client supports callHierarchy")
    return
  end
  local starts = vim.tbl_map(function(client)
    return function(done)
      request_edges(client, bufnr, direction, item, done)
    end
  end, clients)
  merge_requests(starts, function(items)
    callback(nil, items)
  end)
end

return M
