local tree = require("calltree.tree")

local function call_item(name, uri, line)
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

describe("tree", function()
  describe("make_node", function()
    it("builds a neo-tree node from a callHierarchy item", function()
      local node = tree.make_node("root.1", call_item("foo", "file:///a.lua"))
      assert.equal("root.1", node.id)
      assert.equal("foo", node.name)
      assert.equal("symbol", node.type)
      assert.equal("file:///a.lua", node.path)
      assert.equal("Function", node.extra.kind.name)
      assert.same({ 0, 0 }, node.extra.position)
      assert.same({ 0, 3 }, node.extra.end_position)
    end)

    it("keys the node by uri, range and name", function()
      local node = tree.make_node("x", call_item("foo", "file:///a.lua"))
      assert.equal("file:///a.lua#0:0-0:3#foo", node.extra.key)
    end)
  end)

  describe("make_root", function()
    it("builds the root node wrapping the resolved callable", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      assert.equal("calltree_root", root.id)
      assert.equal("root", root.type)
      assert.equal("main", root.children[1].name)
      assert.equal("callers", root.extra.direction)
    end)
  end)

  describe("direction_labels", function()
    it("labels callers and callees", function()
      assert.equal("Callers of", tree.direction_label("callers"))
      assert.equal("Callees of", tree.direction_label("callees"))
      assert.equal("Calls", tree.direction_label("bogus"))
    end)
  end)

  describe("append_children", function()
    it("adds resolved children under a node id", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      local items = {
        call_item("bar", "file:///b.lua"),
        call_item("baz", "file:///c.lua"),
      }
      tree.append_children(root, "calltree_root.1", items)
      local main = root.children[1]
      assert.equal(2, #main.children)
      assert.equal("bar", main.children[1].name)
      assert.equal("baz", main.children[2].name)
    end)

    it("marks the parent as loaded", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      tree.append_children(root, "calltree_root.1", {})
      assert.is_truthy(root.children[1].extra.loaded)
    end)
  end)
end)
