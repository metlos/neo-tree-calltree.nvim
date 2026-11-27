local kinds = require("calltree.kinds")

describe("kinds", function()
  describe("get_kind", function()
    it("returns method kind for kind id 6", function()
      local kind = kinds.get_kind(6)
      assert.equal("Method", kind.name)
    end)

    it("returns function kind for kind id 12", function()
      local kind = kinds.get_kind(12)
      assert.equal("Function", kind.name)
    end)

    it("returns root kind for kind id 0", function()
      local kind = kinds.get_kind(0)
      assert.equal("Root", kind.name)
    end)

    it("returns a display entry with icon and highlight", function()
      local kind = kinds.get_kind(12)
      assert.is_string(kind.icon)
      assert.is_string(kind.hl)
    end)

    it("always returns a table even for unknown ids", function()
      assert.is_table(kinds.get_kind(nil))
    end)
  end)

  describe("setup", function()
    it("allows overriding a kind display via custom_kinds", function()
      kinds.setup({ [12] = "Func" }, {})
      assert.equal("Func", kinds.get_kind(12).name)
      -- restore default for other tests
      kinds.setup(nil, nil)
    end)
  end)
end)
