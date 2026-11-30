---Shared plumbing for LSP-backed resolvers: client filtering, request
---fan-out with merge/timeout, documentSymbol handling, and item dedupe.
---No resolver policy lives here.

local M = {}

-- Merged multi-client requests must all settle within this window.
M.REQUEST_TIMEOUT_MS = 5000

---@param client table vim.lsp.Client
---@param capability string server_capabilities key, e.g. "callHierarchyProvider"
---@return boolean whether the client advertises the capability
function M.supports(client, capability)
  local caps = client.server_capabilities or {}
  return caps[capability] == true
end

---@param bufnr integer
---@param capability string
---@return table[] clients attached to bufnr advertising the capability
function M.clients_with_capability(bufnr, capability)
  local clients = {}
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
    if M.supports(client, capability) then
      table.insert(clients, client)
    end
  end
  return clients
end

---Fire a request on a client and call back with (result, err); the handler
---may fire synchronously (in-process servers) or later.
---@param client table vim.lsp.Client
---@param method string LSP method
---@param params table
---@param bufnr integer
---@param callback fun(result: any, err: table|string?)
function M.request(client, method, params, bufnr, callback)
  client:request(method, params, function(err, result)
    callback(result, err)
  end, bufnr)
end

---Run per-client request functions, merge their results, and call back once
---when all complete or after M.REQUEST_TIMEOUT_MS, whichever comes first
---(late responses after the timeout are dropped).
---@param starts table fun(done: fun(result: any)) per-request work; nil results are skipped
---@param merge fun(results: any[]): any combine collected results
---@param callback fun(merged: any)
function M.merge_requests(starts, merge, callback)
  local results, remaining, settled = {}, #starts, false
  local finish = function()
    if settled then
      return
    end
    settled = true
    callback(merge(results))
  end

  for _, start in ipairs(starts) do
    start(function(result)
      if result ~= nil then
        table.insert(results, result)
      end
      remaining = remaining - 1
      if remaining == 0 then
        finish()
      end
    end)
  end
  if #starts == 0 then
    finish()
    return
  end
  vim.defer_fn(finish, M.REQUEST_TIMEOUT_MS)
end

---Deduplicate callHierarchy-shaped items by stable key (uri + range + name).
---When duplicates of one key disagree on the call site, the first item
---carrying a call_range wins (multi-client merge: a client that reports
---no fromRanges does not clobber one that does).
---@param items lsp.CallHierarchyItem[]
---@return lsp.CallHierarchyItem[]
function M.dedupe_items(items)
  local tree = require("calltree.tree")
  local slot_of, unique = {}, {}
  for _, item in ipairs(items) do
    local key = tree.item_key(item)
    local slot = slot_of[key]
    if not slot then
      slot_of[key] = #unique + 1
      table.insert(unique, item)
    elseif not unique[slot].call_range and item.call_range then
      unique[slot] = item
    end
  end
  return unique
end

---merge_requests combinator: results are per-request item lists; flatten
---them into one deduped item list.
---@param results lsp.CallHierarchyItem[][]
---@return lsp.CallHierarchyItem[]
function M.dedupe_flattened(results)
  local items = {}
  for _, result in ipairs(results) do
    for _, item in ipairs(result) do
      table.insert(items, item)
    end
  end
  return M.dedupe_items(items)
end

---Convert a DocumentSymbol to a callHierarchy-shaped item.
---@param sym table lsp.DocumentSymbol
---@param uri string uri of the buffer the symbols came from
---@return lsp.CallHierarchyItem
function M.symbol_to_item(sym, uri)
  return {
    name = sym.name,
    kind = sym.kind,
    uri = uri,
    range = sym.range,
    selectionRange = sym.selectionRange or sym.range,
  }
end

---Find the innermost documentSymbol whose range contains position, deeper
---symbols winning over their ancestors.
---@param symbols table? lsp.DocumentSymbol[]
---@param position ct.Loc
---@param uri string uri of the buffer the symbols came from
---@return lsp.CallHierarchyItem? nil when nothing contains position
function M.innermost_containing(symbols, position, uri)
  local best, best_depth

  local function walk(syms, depth)
    for _, sym in ipairs(syms or {}) do
      local range = sym.range or (sym.location and sym.location.range)
      local contains = range and range.start.line <= position[1] and position[1] <= range["end"].line
      if contains and (best == nil or depth > best_depth) then
        best = M.symbol_to_item(sym, uri)
        best_depth = depth
      end
      walk(sym.children, depth + 1)
    end
  end

  walk(symbols, 0)
  return best
end

---Flatten a documentSymbol hierarchy into a plain item list.
---@param symbols table? lsp.DocumentSymbol[]
---@param uri string uri of the buffer the symbols came from
---@return lsp.CallHierarchyItem[]
function M.flatten_symbols(symbols, uri)
  local items = {}
  local function walk(syms)
    for _, sym in ipairs(syms or {}) do
      table.insert(items, M.symbol_to_item(sym, uri))
      walk(sym.children)
    end
  end
  walk(symbols)
  return items
end

---Fetch the documentSymbol hierarchy for a buffer (raw tree, children
---intact — use flatten_symbols/innermost_containing to consume it).
---@param client table vim.lsp.Client
---@param bufnr integer
---@param callback fun(symbols: lsp.DocumentSymbol[]?) nil on error
function M.request_document_symbols(client, bufnr, callback)
  M.request(
    client,
    "textDocument/documentSymbol",
    {
      textDocument = { uri = vim.uri_from_bufnr(bufnr) },
    },
    bufnr,
    function(result, err)
      callback(err and nil or result)
    end
  )
end

return M
