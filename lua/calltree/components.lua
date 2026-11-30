--Built-in components for the calltree source. Each component is a function
--that takes config, node and state and returns render segments.

local highlights = require("neo-tree.ui.highlights")
local common = require("neo-tree.sources.common.components")

---@type table<string, neotree.Renderer>
local M = {}

M.kind_icon = function(config, node, state)
  local icon = {
    text = node:get_depth() == 1 and "" or node.extra.kind.icon,
    highlight = node.extra.kind.hl,
  }

  if config.provider then
    icon = config.provider(icon, node, state) or icon
  end

  if state.selected[node.id] then
    return {
      {
        text = require("neo-tree").config.default_component_configs.icon.selected or "[x]",
        highlight = highlights.SELECTED,
      },
      icon,
    }
  end

  return icon
end

M.kind_name = function(config, node, state)
  return {
    text = node:get_depth() == 1 and "" or node.extra.kind.name,
    highlight = node.extra and node.extra.kind.hl or highlights.FILE_NAME,
  }
end

M.name = function(config, node, state)
  return {
    text = node.name,
    highlight = node.extra and node.extra.kind.hl or highlights.FILE_NAME,
  }
end

---@param config neotree.Component
---@param node NuiTree.Node
---@param state neotree.State
---@return neotree.Render.Node|neotree.Render.Node[]
M.location = function(config, node, state)
  local edge = node.extra and node.extra.edge
  if not edge then
    return {}
  end
  -- path relative to cwd (falls back to ~ or absolute), like :fnamemodify :.
  local path = vim.fn.fnamemodify(vim.uri_to_fname(edge.uri), ":~:.")
  return {
    text = string.format(" %s:%d", path, edge.range.start[1] + 1),
    highlight = config.highlight or highlights.FILE_STATS,
  }
end

return vim.tbl_deep_extend("force", common, M)
