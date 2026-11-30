--Built-in components for the calltree source. Each component is a function
--that takes config, node and state and returns render segments.

local highlights = require("neo-tree.ui.highlights")
local common = require("neo-tree.sources.common.components")
local syntax = require("calltree.syntax")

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
    highlight = node.extra and node.extra.hl or M.name_highlight(node),
  }
end

---Highlight group for a symbol's name: the group it gets in its source
---file when treesitter can resolve it there, else the kind highlight. The
---root's composite label ("Callers of my_fn") keeps its own group — source
---highlighting would color the direction prefix too. The result is memoized
---on the node: neo-tree pre-renders each node, so the lookup runs once.
---@param node NuiTree.Node
---@return string
M.name_highlight = function(node)
  local extra = node.extra
  if not extra then
    return highlights.FILE_NAME
  end
  if node.type == "root" or extra.hl then
    return extra.hl or extra.kind.hl
  end
  local selection = extra.selection_range or (extra.item and extra.item.selectionRange)
  local uri = extra.item and extra.item.uri
  if selection and uri then
    extra.hl = syntax.hl_at(uri, selection.start)
  end
  return extra.hl or extra.kind.hl or highlights.FILE_NAME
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
