-- Integration: source registration through real neo-tree setup.

local nt = require("neo-tree")
local manager = require("neo-tree.sources.manager")

describe("calltree source registration", function()
  it("registers as a neo-tree source and creates state", function()
    nt.setup({ sources = { "calltree" }, default_source = "calltree" })
    nt.ensure_config()
    assert.same({ "calltree" }, nt.config.sources)
    local state = manager.get_state("calltree")
    assert.equal("calltree", state.name)
    assert.is_table(state.renderers)
  end)

  it("exposes navigate and setup required by neo-tree's source contract", function()
    local module = require("calltree")
    assert.is_function(module.navigate)
    assert.is_function(module.setup)
    assert.equal("calltree", module.name)
  end)

  it("provides components and commands modules resolvable as calltree.*", function()
    assert.is_table(require("calltree.components"))
    assert.is_table(require("calltree.commands"))
    assert.is_function(require("calltree.commands").refresh)
  end)
end)
