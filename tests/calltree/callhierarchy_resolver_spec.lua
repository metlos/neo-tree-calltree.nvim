---Tests for the callHierarchy resolver against a fake vim.lsp.
---The fake records requests and invokes handlers synchronously, standing in
---for nvim's real client objects at the seam (method, params, handler, bufnr).

local ch = require("calltree.resolvers.callhierarchy")

local function rng(line)
  return { start = { line = line, character = 1 }, ["end"] = { line = line, character = 4 } }
end

local function item(name, uri, line)
  line = line or 0
  return {
    name = name,
    kind = 12,
    uri = uri,
    range = {
      start = { line = line, character = 0 },
      ["end"] = { line = line, character = #name },
    },
    selectionRange = {
      start = { line = line, character = 0 },
      ["end"] = { line = line, character = #name },
    },
  }
end

local function make_client(overrides)
  local c = {
    name = "fake-ls",
    id = 1,
    server_capabilities = { callHierarchyProvider = true },
    requests = {},
  }
  c.request = function(self, method, params, handler, bufnr)
    table.insert(self.requests, { method = method, params = params, bufnr = bufnr })
    local responder = self.next_response
    if responder then
      self.next_response = nil
      responder(method, params, handler, bufnr)
    end
  end
  for k, v in pairs(overrides or {}) do
    c[k] = v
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

-- Synchronous read of an item_at/children callback's outcome.
local function resolve(fn, args)
  local out = {}
  fn(args, function(err, result)
    out.err, out.result = err, result
  end)
  return out
end

describe("callhierarchy resolver", function()
  describe("item_at", function()
    it("prepares at the cursor position on the supporting client", function()
      local client = make_client()
      client.next_response = function(method, _, handler)
        if method == "textDocument/prepareCallHierarchy" then
          handler(nil, { item("foo", "file:///a.lua", 3) })
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.item_at, { bufnr = 1, position = { 3, 1 } })
      assert.is_nil(out.err)
      assert.equal("foo", out.result.name)
      local req = client.requests[1]
      assert.equal("textDocument/prepareCallHierarchy", req.method)
      assert.same({ line = 3, character = 1 }, req.params.position)
    end)

    it("signals when no attached client supports callHierarchy", function()
      local client = make_client({ server_capabilities = {} })
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.item_at, { bufnr = 1, position = { 0, 0 } })
      assert.equal("no client supports callHierarchy", out.err)
    end)

    it("falls back to the innermost enclosing documentSymbol when prepare yields nothing", function()
      local client = make_client()
      local bufnr = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_buf_set_name(bufnr, "/tmp/calltree-fallback-test.lua")
      local uri = vim.uri_from_bufnr(bufnr)
      client.request = function(_, method, params, handler)
        if method == "textDocument/prepareCallHierarchy" then
          handler(nil, nil)
        elseif method == "textDocument/documentSymbol" then
          handler(nil, {
            {
              name = "outer",
              kind = 12,
              range = { start = { line = 0, character = 0 }, ["end"] = { line = 20, character = 0 } },
              children = {
                {
                  name = "inner",
                  kind = 12,
                  range = { start = { line = 5, character = 0 }, ["end"] = { line = 10, character = 0 } },
                  children = {},
                },
              },
            },
          })
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.item_at, { bufnr = bufnr, position = { 7, 2 } })
      assert.is_nil(out.err)
      assert.equal("inner", out.result.name)
      assert.equal(uri, out.result.uri)
    end)

    it("picks the item containing the position over an unrelated one", function()
      local client = make_client()
      client.next_response = function(method, _, handler)
        if method == "textDocument/prepareCallHierarchy" then
          handler(nil, {
            item("elsewhere", "file:///a.lua", 9),
            item("here", "file:///a.lua", 3),
          })
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.item_at, { bufnr = 1, position = { 3, 1 } })
      assert.equal("here", out.result.name)
    end)

    it("errors when neither prepare nor documentSymbol finds a callable", function()
      local client = make_client()
      client.request = function(_, method, _, handler)
        if method == "textDocument/prepareCallHierarchy" then
          handler(nil, nil)
        else
          handler(nil, {})
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.item_at, { bufnr = 1, position = { 0, 0 } })
      assert.equal("no callable found", out.err)
    end)
  end)

  describe("children", function()
    it("requests incoming calls for callers direction", function()
      local client = make_client()
      client.next_response = function(method, _, handler)
        if method == "callHierarchy/incomingCalls" then
          handler(nil, { { from = item("bar", "file:///b.lua") } })
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.children, { direction = "callers", item = item("foo", "file:///a.lua") })
      assert.is_nil(out.err)
      assert.same(
        { "bar" },
        vim.tbl_map(function(i)
          return i.name
        end, out.result)
      )
    end)

    it("carries the first fromRange of an incoming call as the call site", function()
      local client = make_client()
      client.next_response = function(method, _, handler)
        if method == "callHierarchy/incomingCalls" then
          handler(nil, {
            { from = item("bar", "file:///b.lua"), fromRanges = { rng(2), rng(4) } },
          })
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.children, { direction = "callers", item = item("foo", "file:///a.lua") })
      assert.same(rng(2), out.result[1].call_range)
    end)

    it("carries the first fromRange of an outgoing call as the call site", function()
      local client = make_client()
      client.next_response = function(method, _, handler)
        if method == "callHierarchy/outgoingCalls" then
          handler(nil, {
            { to = item("baz", "file:///c.lua"), fromRanges = { rng(3) } },
          })
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.children, { direction = "callees", item = item("foo", "file:///a.lua") })
      assert.same(rng(3), out.result[1].call_range)
    end)

    it("leaves call_range unset when the server sends no fromRanges", function()
      local client = make_client()
      client.next_response = function(method, _, handler)
        if method == "callHierarchy/incomingCalls" then
          handler(nil, { { from = item("bar", "file:///b.lua"), fromRanges = {} } })
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.children, { direction = "callers", item = item("foo", "file:///a.lua") })
      assert.is_nil(out.result[1].call_range)
    end)

    it("prefers the first non-empty fromRange across clients for the same edge", function()
      local c1 = make_client()
      c1.next_response = function(method, _, handler)
        if method == "callHierarchy/incomingCalls" then
          handler(nil, { { from = item("bar", "file:///b.lua"), fromRanges = {} } })
        end
      end
      local c2 = make_client({ id = 2, name = "fake-ls-2" })
      c2.next_response = function(method, _, handler)
        if method == "callHierarchy/incomingCalls" then
          handler(nil, { { from = item("bar", "file:///b.lua"), fromRanges = { rng(7) } } })
        end
      end
      local restore = fake_lsp({ c1, c2 })
      finally(restore)

      local out = resolve(ch.children, { direction = "callers", item = item("foo", "file:///a.lua") })
      assert.equal(1, #out.result)
      assert.same(rng(7), out.result[1].call_range)
    end)

    it("requests outgoing calls for callees direction", function()
      local client = make_client()
      client.next_response = function(method, _, handler)
        if method == "callHierarchy/outgoingCalls" then
          handler(nil, { { to = item("baz", "file:///c.lua") } })
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.children, { direction = "callees", item = item("foo", "file:///a.lua") })
      assert.is_nil(out.err)
      assert.same(
        { "baz" },
        vim.tbl_map(function(i)
          return i.name
        end, out.result)
      )
    end)

    it("merges and dedupes edges from multiple clients", function()
      local c1 = make_client()
      c1.next_response = function(method, _, handler)
        if method == "callHierarchy/incomingCalls" then
          handler(nil, { { from = item("bar", "file:///b.lua") } })
        end
      end
      local c2 = make_client({ id = 2, name = "fake-ls-2" })
      c2.next_response = function(method, _, handler)
        if method == "callHierarchy/incomingCalls" then
          handler(nil, {
            { from = item("bar", "file:///b.lua") }, -- duplicate of c1's
            { from = item("qux", "file:///d.lua") },
          })
        end
      end
      local restore = fake_lsp({ c1, c2 })
      finally(restore)

      local out = resolve(ch.children, { direction = "callers", item = item("foo", "file:///a.lua") })
      local names = vim.tbl_map(function(i)
        return i.name
      end, out.result)
      table.sort(names)
      assert.same({ "bar", "qux" }, names)
    end)

    it("returns empty list when a server error yields no edges", function()
      local client = make_client()
      client.next_response = function(method, _, handler)
        if method == "callHierarchy/incomingCalls" then
          handler({ message = "boom" }, nil)
        end
      end
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.children, { direction = "callers", item = item("foo", "file:///a.lua") })
      assert.is_nil(out.err)
      assert.same({}, out.result)
    end)

    it("signals when no client supports callHierarchy", function()
      local client = make_client({ server_capabilities = {} })
      local restore = fake_lsp({ client })
      finally(restore)

      local out = resolve(ch.children, { direction = "callers", item = item("foo", "file:///a.lua") })
      assert.equal("no client supports callHierarchy", out.err)
    end)
  end)
end)
