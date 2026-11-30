---Tests for the references-based fallback resolver against a fake vim.lsp.
---Routes are keyed by LSP method; the fake invokes handlers synchronously.

local refs = require("calltree.resolvers.references")

local function fn_sym(name, s, e, children)
  return {
    name = name,
    kind = 12,
    range = { start = { line = s, character = 0 }, ["end"] = { line = e, character = 0 } },
    selectionRange = { start = { line = s, character = 0 }, ["end"] = { line = s, character = #name } },
    children = children or {},
  }
end

local function hit(uri, line)
  return {
    uri = uri,
    range = { start = { line = line, character = 1 }, ["end"] = { line = line, character = 4 } },
  }
end

local function item(name, uri, s, e)
  return {
    name = name,
    kind = 12,
    uri = uri,
    range = { start = { line = s, character = 0 }, ["end"] = { line = e, character = 0 } },
    selectionRange = { start = { line = s, character = 0 }, ["end"] = { line = s, character = #name } },
  }
end

local function make_client(routes, caps)
  local c = {
    name = "fake-ls",
    id = 1,
    server_capabilities = caps or { referencesProvider = true, documentSymbolProvider = true },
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

describe("references resolver", function()
  describe("children callers", function()
    it("attributes hits to enclosing functions and dedupes call sites", function()
      local routes = {
        ["textDocument/references"] = function(p)
          if p.textDocument.uri == "file:///a1.lua" then
            return { hit("file:///b1.lua", 10), hit("file:///b1.lua", 12), hit("file:///c1.lua", 1) }
          end
          return {}
        end,
        ["textDocument/documentSymbol"] = function(p)
          if p.textDocument.uri == "file:///b1.lua" then
            return { fn_sym("bar", 5, 20) }
          elseif p.textDocument.uri == "file:///c1.lua" then
            return { fn_sym("baz", 0, 5) }
          end
          return {}
        end,
      }
      local client = make_client(routes)
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(refs.children, { direction = "callers", item = item("foo", "file:///a1.lua", 0, 4) })
      assert.is_nil(out.err)
      assert.same({ "bar", "baz" }, names_of(out.result))
      -- each caller's call site is the first attributed hit's range
      local bar = vim.tbl_filter(function(i)
        return i.name == "bar"
      end, out.result)[1]
      assert.same({ start = { line = 10, character = 1 }, ["end"] = { line = 10, character = 4 } }, bar.call_range)
      local baz = vim.tbl_filter(function(i)
        return i.name == "baz"
      end, out.result)[1]
      assert.same({ start = { line = 1, character = 1 }, ["end"] = { line = 1, character = 4 } }, baz.call_range)

      local req = vim.tbl_filter(function(r)
        return r.method == "textDocument/references"
      end, client.requests)[1]
      assert.same({ line = 0, character = 0 }, req.params.position)
      assert.is_false(req.params.context.includeDeclaration)
    end)

    it("picks the innermost enclosing function for nested symbols", function()
      local routes = {
        ["textDocument/references"] = function()
          return { hit("file:///b2.lua", 7) }
        end,
        ["textDocument/documentSymbol"] = function(p)
          if p.textDocument.uri == "file:///b2.lua" then
            return { fn_sym("outer", 0, 30, { fn_sym("inner", 5, 10) }) }
          end
          return {}
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.children, { direction = "callers", item = item("foo", "file:///a2.lua", 0, 4) })
      assert.same({ "inner" }, names_of(out.result))
    end)

    it("skips hits in files whose symbols yield no enclosing function", function()
      local routes = {
        ["textDocument/references"] = function()
          return { hit("file:///b3.lua", 3), hit("file:///d3.lua", 3) }
        end,
        ["textDocument/documentSymbol"] = function(p)
          if p.textDocument.uri == "file:///b3.lua" then
            return { fn_sym("bar", 0, 30) }
          end
          return {} -- d3.lua: no symbols
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.children, { direction = "callers", item = item("foo", "file:///a3.lua", 0, 4) })
      assert.same({ "bar" }, names_of(out.result))
    end)

    it("attributes to the enclosing function, not a Variable child symbol (LuaLS)", function()
      -- LuaLS emits a Variable symbol for `local x = target()` whose range
      -- spans the whole assignment line and nests inside the caller function
      local routes = {
        ["textDocument/references"] = function()
          return { hit("file:///b6.lua", 6) }
        end,
        ["textDocument/documentSymbol"] = function(p)
          if p.textDocument.uri == "file:///b6.lua" then
            return {
              fn_sym("caller", 0, 20, {
                {
                  name = "x",
                  kind = 13, -- Variable
                  range = { start = { line = 6, character = 6 }, ["end"] = { line = 6, character = 24 } },
                  selectionRange = { start = { line = 6, character = 6 }, ["end"] = { line = 6, character = 7 } },
                  children = {},
                },
              }),
            }
          end
          return {}
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.children, { direction = "callers", item = item("foo", "file:///a6.lua", 0, 4) })
      assert.same({ "caller" }, names_of(out.result))
    end)

    it("attributes to the enclosing function, not a param symbol (LuaLS)", function()
      -- single-line caller `local function caller(fn) fn() end`: the param
      -- `fn` is a Constant-kind symbol nested deeper than `caller`, and the
      -- fn() hit shares its line, so line-only containment captures it
      local routes = {
        ["textDocument/references"] = function()
          return { hit("file:///b10.lua", 0) }
        end,
        ["textDocument/documentSymbol"] = function(p)
          if p.textDocument.uri == "file:///b10.lua" then
            return {
              fn_sym("caller", 0, 20, {
                {
                  name = "fn",
                  kind = 14, -- Constant (funcargs in LuaLS)
                  range = { start = { line = 0, character = 28 }, ["end"] = { line = 0, character = 30 } },
                  selectionRange = { start = { line = 0, character = 28 }, ["end"] = { line = 0, character = 30 } },
                  children = {},
                },
              }),
            }
          end
          return {}
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.children, { direction = "callers", item = item("foo", "file:///a10.lua", 0, 4) })
      assert.same({ "caller" }, names_of(out.result))
    end)

    it("errors when no client supports references", function()
      local restore = fake_lsp({ make_client({}, { documentSymbolProvider = true }) })
      finally(restore)

      local out = resolve(refs.children, { direction = "callers", item = item("foo", "file:///a4.lua", 0, 4) })
      assert.equal("no client supports references", out.err)
    end)
  end)

  describe("children callees", function()
    it("resolves definitions referenced inside the root body, deduped", function()
      local routes = {
        ["textDocument/references"] = function(p)
          if p.textDocument.uri == "file:///a5.lua" then
            -- two call sites of qux inside foo (lines 2, 4), one hit outside
            -- foo's file at a line that falls inside foo's line span
            return { hit("file:///a5.lua", 2), hit("file:///a5.lua", 4), hit("file:///b5.lua", 5) }
          end
          return {}
        end,
        ["textDocument/definition"] = function(p)
          if p.textDocument.uri == "file:///a5.lua" and p.position.line == 2 then
            return {
              {
                uri = "file:///c5.lua",
                range = { start = { line = 0, character = 0 }, ["end"] = { line = 5, character = 0 } },
              },
            }
          elseif p.textDocument.uri == "file:///a5.lua" and p.position.line == 4 then
            return {
              {
                uri = "file:///c5.lua",
                range = { start = { line = 0, character = 0 }, ["end"] = { line = 5, character = 0 } },
              },
            }
          elseif p.textDocument.uri == "file:///b5.lua" then
            return {
              {
                uri = "file:///e5.lua",
                range = { start = { line = 0, character = 0 }, ["end"] = { line = 3, character = 0 } },
              },
            }
          end
          return nil
        end,
        ["textDocument/documentSymbol"] = function(p)
          if p.textDocument.uri == "file:///c5.lua" then
            return { fn_sym("qux", 0, 5) }
          elseif p.textDocument.uri == "file:///e5.lua" then
            return { fn_sym("zap", 0, 3) }
          end
          return {}
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.children, { direction = "callees", item = item("foo", "file:///a5.lua", 0, 10) })
      assert.is_nil(out.err)
      -- qux twice deduped; zap's hit is in b5.lua, not inside foo's body
      assert.same({ "qux" }, names_of(out.result))
      -- the callee's call site is the first in-body hit's range
      local qux = out.result[1]
      assert.same({ start = { line = 2, character = 1 }, ["end"] = { line = 2, character = 4 } }, qux.call_range)
    end)

    it("keeps the first hit's range when one caller calls the child multiple times", function()
      local routes = {
        ["textDocument/references"] = function(p)
          if p.textDocument.uri == "file:///a9.lua" then
            return { hit("file:///b9.lua", 5), hit("file:///b9.lua", 8) }
          end
          return {}
        end,
        ["textDocument/documentSymbol"] = function(p)
          if p.textDocument.uri == "file:///b9.lua" then
            return { fn_sym("bar", 0, 30) }
          end
          return {}
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.children, { direction = "callers", item = item("foo", "file:///a9.lua", 0, 4) })
      assert.same({ "bar" }, names_of(out.result))
      assert.same(
        { start = { line = 5, character = 1 }, ["end"] = { line = 5, character = 4 } },
        out.result[1].call_range
      )
    end)

    it("derives a name from the file when the definition file has no symbols", function()
      local routes = {
        ["textDocument/references"] = function()
          return { hit("file:///a7.lua", 3) }
        end,
        ["textDocument/definition"] = function()
          return {
            {
              uri = "file:///z7.lua",
              range = { start = { line = 9, character = 0 }, ["end"] = { line = 11, character = 0 } },
            },
          }
        end,
        ["textDocument/documentSymbol"] = function()
          return {} -- z7.lua: no symbols
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.children, { direction = "callees", item = item("foo", "file:///a7.lua", 0, 10) })
      assert.is_nil(out.err)
      assert.equal(1, #out.result)
      assert.equal("z7.lua:10", out.result[1].name)
      assert.equal("file:///z7.lua", out.result[1].uri)
    end)
  end)

  describe("item_at", function()
    it("resolves the cursor position via documentSymbols", function()
      local bufnr = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_name(bufnr, "/tmp/refs-item-at.lua")
      local uri = vim.uri_from_bufnr(bufnr)
      local routes = {
        ["textDocument/documentSymbol"] = function()
          return { fn_sym("target", 2, 8) }
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.item_at, { bufnr = bufnr, position = { 4, 2 } })
      assert.is_nil(out.err)
      assert.equal("target", out.result.name)
      assert.equal(uri, out.result.uri)
    end)

    it("errors when nothing encloses the cursor", function()
      local bufnr = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_name(bufnr, "/tmp/refs-item-at-empty.lua")
      local routes = {
        ["textDocument/documentSymbol"] = function()
          return { fn_sym("target", 2, 8) }
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.item_at, { bufnr = bufnr, position = { 20, 0 } })
      assert.equal("no callable found", out.err)
    end)

    it("errors when the cursor sits on a non-callable symbol (LuaLS)", function()
      -- cursor on `local x = 5`: innermost symbol is a Variable, not a
      -- callable — a call tree rooted there is meaningless
      local bufnr = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_name(bufnr, "/tmp/refs-item-at-var.lua")
      local routes = {
        ["textDocument/documentSymbol"] = function()
          return {
            {
              name = "x",
              kind = 13, -- Variable
              range = { start = { line = 2, character = 6 }, ["end"] = { line = 2, character = 15 } },
              selectionRange = { start = { line = 2, character = 6 }, ["end"] = { line = 2, character = 7 } },
              children = {},
            },
          }
        end,
      }
      local restore = fake_lsp({ make_client(routes) })
      finally(restore)

      local out = resolve(refs.item_at, { bufnr = bufnr, position = { 2, 6 } })
      assert.equal("no callable found", out.err)
    end)
  end)

  describe("symbol cache", function()
    it("fetches documentSymbols once per buffer across resolutions", function()
      local routes = {
        ["textDocument/references"] = function(p)
          if p.textDocument.uri == "file:///a8.lua" then
            return { hit("file:///b8.lua", 1) }
          elseif p.textDocument.uri == "file:///a8b.lua" then
            return { hit("file:///b8.lua", 2) }
          end
          return {}
        end,
        ["textDocument/documentSymbol"] = function(p)
          if p.textDocument.uri == "file:///b8.lua" then
            return { fn_sym("bar", 0, 30) }
          end
          return {}
        end,
      }
      local client = make_client(routes)
      local restore = fake_lsp({ client })
      finally(restore)

      local out1 = resolve(refs.children, { direction = "callers", item = item("foo", "file:///a8.lua", 0, 4) })
      local out2 = resolve(refs.children, { direction = "callers", item = item("foo2", "file:///a8b.lua", 0, 4) })
      assert.same({ "bar" }, names_of(out1.result))
      assert.same({ "bar" }, names_of(out2.result))

      local symbol_requests = vim.tbl_filter(function(r)
        return r.method == "textDocument/documentSymbol"
      end, client.requests)
      assert.equal(1, #symbol_requests)
    end)
  end)
end)
