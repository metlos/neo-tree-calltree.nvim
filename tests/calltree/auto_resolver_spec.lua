---Tests for the auto resolver: callHierarchy first, references fallback
---when the server lacks callHierarchy support.

local auto = require("calltree.resolvers.auto")

local function item(name, uri, s, e)
  return {
    name = name,
    kind = 12,
    uri = uri,
    range = { start = { line = s, character = 0 }, ["end"] = { line = e, character = 0 } },
    selectionRange = { start = { line = s, character = 0 }, ["end"] = { line = s, character = #name } },
  }
end

local function fn_sym(name, s, e)
  return {
    name = name,
    kind = 12,
    range = { start = { line = s, character = 0 }, ["end"] = { line = e, character = 0 } },
    selectionRange = { start = { line = s, character = 0 }, ["end"] = { line = s, character = #name } },
    children = {},
  }
end

local function hit(uri, line)
  return {
    uri = uri,
    range = { start = { line = line, character = 1 }, ["end"] = { line = line, character = 4 } },
  }
end

local function make_client(routes, caps)
  local c = {
    name = "fake-ls",
    id = 1,
    server_capabilities = caps
      or { callHierarchyProvider = true, referencesProvider = true, documentSymbolProvider = true },
    requests = {},
  }
  c.request = function(_, method, params, handler)
    table.insert(c.requests, { method = method, params = params })
    local respond = routes[method]
    if respond then
      handler(nil, respond(params))
    else
      handler({ message = "no route: " .. method }, nil)
    end
  end
  return c
end

local function fake_lsp(clients)
  local old = vim.lsp
  vim.lsp = {
    get_clients = function(_)
      return clients
    end,
  }
  return function()
    vim.lsp = old
  end
end

local function resolve(fn, args)
  local out = {}
  fn(args, function(err, result)
    out.err, out.result = err, result
  end)
  return out
end

local function names_of(items)
  local names = vim.tbl_map(function(i)
    return i.name
  end, items)
  table.sort(names)
  return names
end

describe("auto resolver", function()
  it("prefers callHierarchy for item_at when supported", function()
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(bufnr, "/tmp/auto-ch.lua")
    local routes = {
      ["textDocument/prepareCallHierarchy"] = function()
        return { item("foo", "file:///auto-ch.lua", 3, 8) }
      end,
      ["textDocument/references"] = function()
        return { hit("file:///nowhere.lua", 0) }
      end,
    }
    local client = make_client(routes)
    local restore = fake_lsp({ client })
    finally(restore)

    local out = resolve(auto.item_at, { bufnr = bufnr, position = { 4, 1 } })
    assert.is_nil(out.err)
    assert.equal("foo", out.result.name)
    local methods = vim.tbl_map(function(r)
      return r.method
    end, client.requests)
    assert.not_truthy(vim.tbl_contains(methods, "textDocument/references"))
  end)

  it("prefers callHierarchy for children when supported", function()
    local routes = {
      ["callHierarchy/incomingCalls"] = function()
        return { { from = item("bar", "file:///b.lua", 0, 5) } }
      end,
      ["textDocument/references"] = function()
        return { hit("file:///c.lua", 1) }
      end,
    }
    local client = make_client(routes)
    local restore = fake_lsp({ client })
    finally(restore)

    local out = resolve(auto.children, { direction = "callers", item = item("foo", "file:///a.lua", 0, 4) })
    assert.same({ "bar" }, names_of(out.result))
    local methods = vim.tbl_map(function(r)
      return r.method
    end, client.requests)
    assert.not_truthy(vim.tbl_contains(methods, "textDocument/references"))
  end)

  it("falls back to references for item_at when callHierarchy is unsupported", function()
    local bufnr = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(bufnr, "/tmp/auto-refs.lua")
    local routes = {
      ["textDocument/documentSymbol"] = function()
        return { fn_sym("target", 2, 8) }
      end,
    }
    local client = make_client(routes, { referencesProvider = true, documentSymbolProvider = true })
    local restore = fake_lsp({ client })
    finally(restore)

    local out = resolve(auto.item_at, { bufnr = bufnr, position = { 4, 2 } })
    assert.is_nil(out.err)
    assert.equal("target", out.result.name)
  end)

  it("falls back to references for children when callHierarchy is unsupported", function()
    local routes = {
      ["textDocument/references"] = function(p)
        if p.textDocument.uri == "file:///a.lua" then
          return { hit("file:///b.lua", 1) }
        end
        return {}
      end,
      ["textDocument/documentSymbol"] = function(p)
        if p.textDocument.uri == "file:///b.lua" then
          return { fn_sym("bar", 0, 30) }
        end
        return {}
      end,
    }
    local client = make_client(routes, { referencesProvider = true, documentSymbolProvider = true })
    local restore = fake_lsp({ client })
    finally(restore)

    local out = resolve(auto.children, { direction = "callers", item = item("foo", "file:///a.lua", 0, 4) })
    assert.is_nil(out.err)
    assert.same({ "bar" }, names_of(out.result))
  end)
end)
