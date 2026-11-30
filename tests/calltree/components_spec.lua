--Tests for the calltree source's built-in renderer components (location,
--name).

local components = require("calltree.components")

describe("calltree components", function()
  describe("location", function()
    it("renders path relative to cwd plus 1-based line of the edge start", function()
      local node = {
        name = "caller_one",
        extra = {
          edge = {
            uri = "file://" .. vim.fn.getcwd() .. "/b.lua",
            range = { start = { 11, 0 }, ["end"] = { 11, 4 } },
          },
        },
      }
      local segment = components.location({}, node, {})
      assert.equal(" b.lua:12", segment.text)
      assert.equal("NeoTreeFileStats", segment.highlight)
    end)

    it("renders an absolute path outside cwd as-is", function()
      local node = {
        name = "caller_two",
        extra = {
          edge = {
            uri = "file:///elsewhere/c.lua",
            range = { start = { 2, 0 }, ["end"] = { 2, 4 } },
          },
        },
      }
      local segment = components.location({}, node, {})
      assert.equal(" /elsewhere/c.lua:3", segment.text)
    end)

    it("renders nothing for an edge-less node", function()
      local segment = components.location({}, { name = "…", extra = {} }, {})
      assert.same({}, segment)
    end)

    it("renders nothing when extra is nil", function()
      local segment = components.location({}, { name = "…" }, {})
      assert.same({}, segment)
    end)
  end)

  describe("name", function()
    local def_file = "/tmp/calltree_hl_target.lua"

    before_each(function()
      vim.fn.writefile({ "local function my_fn()", "end", "", "local x = my_fn()" }, def_file)
    end)

    -- selection_range points at the definition name in line 1; the node's
    -- jump position points at the call in line 4, so a position-based
    -- lookup would find the call site instead of the definition
    local function symbol_node(uri)
      return {
        name = "my_fn",
        type = "symbol",
        extra = {
          item = { name = "my_fn", uri = uri },
          selection_range = { start = { 0, 15 }, ["end"] = { 0, 20 } },
          position = { 2, 10 },
          kind = { name = "Function", icon = "󰊕", hl = "NeoTreeFunctionIcon" },
        },
      }
    end

    it("renders the name with the source file's treesitter highlight group", function()
      local segment = components.name({}, symbol_node("file://" .. def_file), {})
      assert.equal("my_fn", segment.text)
      assert.equal("@function.lua", segment.highlight)
    end)

    it("falls back to the kind highlight without treesitter support", function()
      local segment = components.name({}, symbol_node("file:///tmp/calltree_hl_missing.zzz"), {})
      assert.equal("NeoTreeFunctionIcon", segment.highlight)
    end)

    it("keeps the root label's highlight instead of the source group", function()
      local node = symbol_node("file://" .. def_file)
      node.type = "root"
      node.extra.kind = { name = "Root", icon = "", hl = "NeoTreeRootName" }
      local segment = components.name({}, node, {})
      assert.equal("NeoTreeRootName", segment.highlight)
    end)

    it("falls back to the file-name highlight without extra data", function()
      local segment = components.name({}, { name = "my_fn" }, {})
      assert.equal("NeoTreeFileName", segment.highlight)
    end)

    it("memoizes the lookup on the node across renders", function()
      local node = symbol_node("file://" .. def_file)
      assert.equal("@function.lua", components.name({}, node, {}).highlight)
      node.extra.item.uri = "file:///tmp/calltree_hl_missing.zzz"
      assert.equal("@function.lua", components.name({}, node, {}).highlight)
    end)
  end)
end)
