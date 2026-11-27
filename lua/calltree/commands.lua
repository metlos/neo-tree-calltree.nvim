--Commands meant to be used by mappings in the calltree source.
--Skeleton: only the commands the renderer needs to not break; the UX commands
--(expand, re-root, toggle direction, jump) land with the tree-ux ticket.

local cc = require("neo-tree.sources.common.commands")
local utils = require("neo-tree.utils")
local manager = require("neo-tree.sources.manager")

---@class neotree.sources.Calltree.Commands : neotree.sources.Common.Commands
---@field [string] neotree.TreeCommand
local M = {}
local SOURCE_NAME = "calltree"

M.refresh = utils.wrap(manager.refresh, SOURCE_NAME)
M.redraw = utils.wrap(manager.redraw, SOURCE_NAME)

M.show_debug_info = function(state)
  print(vim.inspect(state))
end

return vim.tbl_deep_extend("force", cc, M)
