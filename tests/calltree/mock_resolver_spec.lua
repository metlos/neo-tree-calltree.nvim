local mock = require("calltree.resolvers.mock")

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
  }
end

describe("mock resolver", function()
  it("resolves the item at the cursor position", function()
    local mock_resolver = mock.new({
      root = item("foo", "file:///a.lua"),
    })
    local resolved = {}
    mock_resolver.item_at({
      bufnr = 1,
      position = { 0, 0 },
      clients = {},
    }, function(err, root_item)
      assert.is_nil(err)
      resolved.root = root_item
    end)
    assert.equal("foo", resolved.root.name)
  end)

  it("resolves children per direction", function()
    local mock_resolver = mock.new({
      root = item("foo", "file:///a.lua"),
      edges = {
        ["file:///a.lua#0:0-0:3#foo"] = {
          callers = { item("bar", "file:///b.lua") },
          callees = { item("baz", "file:///c.lua") },
        },
      },
    })
    local got = {}
    mock_resolver.children({ direction = "callers", item = item("foo", "file:///a.lua") }, function(err, kids)
      got.callers = kids
    end)
    mock_resolver.children({ direction = "callees", item = item("baz", "file:///c.lua") }, function(err, kids)
      got.callees = kids
    end)
    assert.same(
      { "bar" },
      vim.tbl_map(function(c)
        return c.name
      end, got.callers)
    )
    assert.is_nil(got.callees) -- baz has no recorded edges
  end)

  it("errors when no root can be resolved", function()
    local mock_resolver = mock.new({})
    local err
    mock_resolver.item_at({ bufnr = 1, position = { 0, 0 }, clients = {} }, function(e)
      err = e
    end)
    assert.is_truthy(err)
  end)
end)
