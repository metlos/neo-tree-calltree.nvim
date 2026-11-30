---References-based fallback resolver: resolves call-tree edges via
---textDocument/references when the server lacks callHierarchy support.
---
---Callers of X = symbols whose body contains a reference to X (each hit is
---attributed to its innermost enclosing function via documentSymbols).
---Callees of X = symbols defined elsewhere whose definition is referenced
---at a hit inside X's own body (hit position -> definition lookup, then
---the definition's innermost enclosing symbol).

local M = {}

local lsp = require("calltree.resolvers.lsp")

M.UNSUPPORTED_ERROR = "no client supports references"

local CAPABILITY = "referencesProvider"

---Kinds that can hold a call tree edge: only these qualify as root,
---caller or callee when attributing positions to enclosing documentSymbols.
---LuaLS emits symbols for variables, params and blocks nested inside
---functions; without the filter those capture the reference hits instead.
local CALLABLE_KINDS = {
  [6] = true, -- Method
  [12] = true, -- Function
}

---Per-buffer documentSymbol cache, invalidated by changedtick so buffer
---edits trigger a refetch. Keyed by bufnr (buffer lifetime scope).
local symbol_cache = {}

---@param client table vim.lsp.Client
---@param uri string
---@param callback fun(symbols: lsp.DocumentSymbol[]?) nil on error
local function symbols_of(client, uri, callback)
  local bufnr = vim.uri_to_bufnr(uri)
  local cached = symbol_cache[bufnr]
  if cached and cached.tick == vim.api.nvim_buf_get_changedtick(bufnr) then
    callback(cached.symbols)
    return
  end
  lsp.request_document_symbols(client, bufnr, function(symbols)
    symbol_cache[bufnr] = { tick = vim.api.nvim_buf_get_changedtick(bufnr), symbols = symbols }
    callback(symbols)
  end)
end

---Resolve the callable at a buffer position: innermost documentSymbol
---containing the position.
---@param args { bufnr: integer, position: ct.Loc }
---@param callback fun(err: string?, root_item: ct.Item?)
M.item_at = function(args, callback)
  local bufnr, position = args.bufnr, args.position
  local clients = lsp.clients_with_capability(bufnr, "documentSymbolProvider")
  if #clients == 0 then
    callback(M.UNSUPPORTED_ERROR)
    return
  end
  lsp.request_document_symbols(clients[1], bufnr, function(symbols)
    local sym = lsp.innermost_containing(symbols, position, vim.uri_from_bufnr(bufnr), CALLABLE_KINDS)
    if sym then
      callback(nil, sym)
    else
      callback("no callable found")
    end
  end)
end

---Attribute each reference hit to its innermost enclosing function symbol
---in the hit's file, deduped by symbol key; each caller's call site is the
---range of its first attributed hit.
---@param client table vim.lsp.Client
---@param hits table[] lsp.Location[]
---@param callback fun(callers: lsp.CallHierarchyItem[])
local function attribute_hits(client, hits, callback)
  local callers = {}
  local pending = #hits
  local function done()
    callback(lsp.dedupe_items(callers))
  end
  if pending == 0 then
    done()
    return
  end
  for _, loc in ipairs(hits) do
    symbols_of(client, loc.uri, function(symbols)
      local position = { loc.range.start.line, loc.range.start.character }
      local enclosing = lsp.innermost_containing(symbols, position, loc.uri, CALLABLE_KINDS)
      if enclosing then
        enclosing.call_range = loc.range
        table.insert(callers, enclosing)
      end
      pending = pending - 1
      if pending == 0 then
        done()
      end
    end)
  end
end

---Resolve callers of an item: reference hits attributed to enclosing
---functions, with the item's own self-references filtered out.
---@param client table vim.lsp.Client
---@param item lsp.CallHierarchyItem
---@param callback fun(items: lsp.CallHierarchyItem[])
local function resolve_callers(client, item, callback)
  local sel = item.selectionRange or item.range
  lsp.request(
    client,
    "textDocument/references",
    {
      textDocument = { uri = item.uri },
      position = { line = sel.start.line, character = sel.start.character },
      context = { includeDeclaration = false },
    },
    vim.uri_to_bufnr(item.uri),
    function(result, err)
      local hits = err and {} or result or {}
      attribute_hits(client, hits, callback)
    end
  )
end

---Whether a position is strictly inside a range (same uri checked by the
---caller; this is the line/character containment).
---@param position ct.Loc
---@param range lsp.Range
---@return boolean
local function position_inside(position, range)
  if position[1] < range.start.line or position[1] > range["end"].line then
    return false
  end
  if position[1] == range.start.line and position[2] < range.start.character then
    return false
  end
  if position[1] == range["end"].line and position[2] > range["end"].character then
    return false
  end
  return true
end

---Name a callee whose definition file has no documentSymbols: fall back to
---filename:line so the node still renders distinctly.
---@param uri string
---@param range lsp.Range
---@return string
local function fallback_name(uri, range)
  return vim.fn.fnamemodify(vim.uri_to_fname(uri), ":t") .. ":" .. (range.start.line + 1)
end

---Resolve the definition item at a hit position and pass it on; when the
---definition's file has symbols, the innermost enclosing symbol is the
---callee, otherwise a filename:line item stands in.
---@param client table vim.lsp.Client
---@param position ct.Loc
---@param uri string uri of the file containing the hit
---@param callback fun(item: lsp.CallHierarchyItem?)
local function resolve_definition(client, position, uri, callback)
  lsp.request(
    client,
    "textDocument/definition",
    {
      textDocument = { uri = uri },
      position = { line = position[1], character = position[2] },
    },
    vim.uri_to_bufnr(uri),
    function(result, err)
      local first = (not err and type(result) == "table") and result[1] or nil
      if not first then
        callback(nil)
        return
      end
      symbols_of(client, first.uri, function(symbols)
        local def_position = { first.range.start.line, first.range.start.character }
        local enclosing = symbols and lsp.innermost_containing(symbols, def_position, first.uri, CALLABLE_KINDS) or nil
        if enclosing then
          callback(enclosing)
        else
          callback({
            name = fallback_name(first.uri, first.range),
            kind = 12,
            uri = first.uri,
            range = first.range,
            selectionRange = first.range,
          })
        end
      end)
    end
  )
end

---Resolve callees of an item: reference hits of the item that fall inside
---its own body, each mapped to the definition it points at, deduped.
---@param client table vim.lsp.Client
---@param item lsp.CallHierarchyItem
---@param callback fun(items: lsp.CallHierarchyItem[])
local function resolve_callees(client, item, callback)
  local sel = item.selectionRange or item.range
  lsp.request(
    client,
    "textDocument/references",
    {
      textDocument = { uri = item.uri },
      position = { line = sel.start.line, character = sel.start.character },
      context = { includeDeclaration = false },
    },
    vim.uri_to_bufnr(item.uri),
    function(result, err)
      local hits = err and {} or result or {}
      local callees = {}
      local pending = 0
      for _, loc in ipairs(hits) do
        -- Only hits inside the item's own body are calls it performs.
        if loc.uri == item.uri and position_inside({ loc.range.start.line, loc.range.start.character }, item.range) then
          pending = pending + 1
        end
      end
      local function finish()
        callback(lsp.dedupe_items(callees))
      end
      if pending == 0 then
        finish()
        return
      end
      for _, loc in ipairs(hits) do
        if loc.uri == item.uri and position_inside({ loc.range.start.line, loc.range.start.character }, item.range) then
          local position = { loc.range.start.line, loc.range.start.character }
          resolve_definition(client, position, loc.uri, function(def)
            if def then
              -- the call site is where the parent's body invokes the callee
              def.call_range = loc.range
              table.insert(callees, def)
            end
            pending = pending - 1
            if pending == 0 then
              finish()
            end
          end)
        end
      end
    end
  )
end

---Resolve the callers or callees of an item via references + symbol
---attribution.
---@param args { direction: ct.Direction, item: lsp.CallHierarchyItem }
---@param callback fun(err: string?, items: lsp.CallHierarchyItem[]?)
M.children = function(args, callback)
  local direction, item = args.direction, args.item
  local clients = lsp.clients_with_capability(vim.uri_to_bufnr(item.uri), CAPABILITY)
  if #clients == 0 then
    callback(M.UNSUPPORTED_ERROR)
    return
  end
  local client = clients[1]
  if direction == "callers" then
    resolve_callers(client, item, function(items)
      callback(nil, items)
    end)
  else
    resolve_callees(client, item, function(items)
      callback(nil, items)
    end)
  end
end

return M
