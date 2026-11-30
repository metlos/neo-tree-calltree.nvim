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

local function call_range(line)
  return { start = { line = line, character = 1 }, ["end"] = { line = line, character = 4 } }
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
    it("builds the merged root carrying the focus callable", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      assert.equal("calltree_root", root.id)
      assert.equal("root", root.type)
      assert.equal("Callers of main", root.name)
      assert.equal("main", root.extra.item.name)
      assert.equal("file:///a.lua#0:0-0:4#main", root.extra.key)
      assert.equal("callers", root.extra.direction)
      assert.same({}, root.children, "no intermediate focus child")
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
    it("adds resolved children directly under the merged root", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      local items = {
        call_item("bar", "file:///b.lua"),
        call_item("baz", "file:///c.lua"),
      }
      tree.append_children(root, "calltree_root", items)
      assert.equal(2, #root.children)
      assert.equal("bar", root.children[1].name)
      assert.equal("baz", root.children[2].name)
    end)

    it("stores the item's call-site range on the child node", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      local bar = call_item("bar", "file:///b.lua")
      bar.call_range = call_range(6)
      tree.append_children(root, "calltree_root", { bar })
      assert.same({ start = { 6, 1 }, ["end"] = { 6, 4 } }, root.children[1].extra.call_range)
    end)

    it("omits the node call_range when the item carries none", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      tree.append_children(root, "calltree_root", { call_item("bar", "file:///b.lua") })
      assert.is_nil(root.children[1].extra.call_range)
    end)

    it("marks the merged root as loaded", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      tree.append_children(root, "calltree_root", {})
      assert.is_truthy(root.extra.loaded)
    end)
  end)

  describe("find_node", function()
    it("finds a node by id anywhere in the tree", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      tree.append_children(root, "calltree_root", { call_item("bar", "file:///b.lua") })
      local bar = tree.find_node(root, "calltree_root.1")
      assert.equal("bar", bar.name)
      assert.equal("Callers of main", tree.find_node(root, "calltree_root").name)
    end)

    it("returns nil for unknown ids", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      assert.is_nil(tree.find_node(root, "nope"))
    end)
  end)

  describe("path_keys", function()
    it("collects the keys of every node down to the target", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      tree.append_children(root, "calltree_root", { call_item("bar", "file:///b.lua") })
      local keys = tree.path_keys(root, "calltree_root.1")
      assert.same({ "file:///a.lua#0:0-0:4#main", "file:///b.lua#0:0-0:3#bar" }, keys)
    end)

    it("returns the merged root's own key alone", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      local keys = tree.path_keys(root, "calltree_root")
      assert.same({ "file:///a.lua#0:0-0:4#main" }, keys)
    end)
  end)

  describe("cycle marking", function()
    it("marks a child whose key is on the ancestor path as a repeat", function()
      local main_item = call_item("main", "file:///a.lua")
      local root = tree.make_root(main_item, "callers")
      tree.append_children(root, "calltree_root", { call_item("bar", "file:///b.lua") })

      -- bar calls main: expanding bar yields main again, already on the path
      local cycle_keys = {}
      for _, key in ipairs(tree.path_keys(root, "calltree_root.1")) do
        cycle_keys[key] = true
      end
      tree.append_children(root, "calltree_root.1", { main_item }, cycle_keys)

      local repeat_node = tree.find_node(root, "calltree_root.1.1")
      assert.is_truthy(repeat_node.extra.recursive, "marked recursive")
      assert.matches("recursive", repeat_node.name)
      assert.same({}, repeat_node.children, "non-expandable leaf")
    end)

    it("marks direct self-recursion under the merged root", function()
      local main_item = call_item("main", "file:///a.lua")
      local root = tree.make_root(main_item, "callers")
      tree.append_children(root, "calltree_root", { main_item })

      local repeat_node = tree.find_node(root, "calltree_root.1")
      assert.is_truthy(repeat_node.extra.recursive)
    end)

    it("leaves non-cycling children untouched", function()
      local root = tree.make_root(call_item("main", "file:///a.lua"), "callers")
      tree.append_children(root, "calltree_root", { call_item("bar", "file:///b.lua") })

      local cycle_keys = { ["file:///a.lua#0:0-0:4#main"] = true }
      tree.append_children(root, "calltree_root.1", { call_item("baz", "file:///c.lua") }, cycle_keys)

      local baz = tree.find_node(root, "calltree_root.1.1")
      assert.is_nil(baz.extra.recursive)
      assert.equal("baz", baz.name)
    end)
  end)
end)
