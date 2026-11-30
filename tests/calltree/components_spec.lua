--Tests for the calltree source's built-in renderer components (location).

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
end)
