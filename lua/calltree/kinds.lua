---Render LSP symbol kinds for tree nodes.
---Adapted from neo-tree's document_symbols kinds helper (MIT licensed).
local M = {}

local kinds_id_to_name = {
  [0] = "Root",
  [1] = "File",
  [2] = "Module",
  [3] = "Namespace",
  [4] = "Package",
  [5] = "Class",
  [6] = "Method",
  [7] = "Property",
  [8] = "Field",
  [9] = "Constructor",
  [10] = "Enum",
  [11] = "Interface",
  [12] = "Function",
  [13] = "Variable",
  [14] = "Constant",
  [15] = "String",
  [16] = "Number",
  [17] = "Boolean",
  [18] = "Array",
  [19] = "Object",
  [20] = "Key",
  [21] = "Null",
  [22] = "EnumMember",
  [23] = "Struct",
  [24] = "Event",
  [25] = "Operator",
  [26] = "TypeParameter",
}

local default_kinds = {
  Root = { icon = "", hl = "NeoTreeRootName" },
  File = { icon = "󰈔", hl = "NeoTreeSymbolicLinkTarget" },
  Module = { icon = "", hl = "NeoTreeTitleBar" },
  Namespace = { icon = "󰌗", hl = "NeoTreeTitleBar" },
  Package = { icon = "󰆦", hl = "NeoTreeTitleBar" },
  Class = { icon = "󰌫", hl = "NeoTreeGitModified" },
  Method = { icon = "󰊕", hl = "NeoTreeFunctionIcon" },
  Property = { icon = "󰆧", hl = "NeoTreeSymbolicLinkTarget" },
  Field = { icon = "󰀫", hl = "NeoTreeSymbolicLinkTarget" },
  Constructor = { icon = "", hl = "NeoTreeGitModified" },
  Enum = { icon = "󰉺", hl = "NeoTreeGitModified" },
  Interface = { icon = "󰕕", hl = "NeoTreeGitModified" },
  Function = { icon = "󰊕", hl = "NeoTreeFunctionIcon" },
  Variable = { icon = "󰀫", hl = "NeoTreeSymbolicLinkTarget" },
  Constant = { icon = "󰏿", hl = "NeoTreeGitModified" },
  String = { icon = "󰉫", hl = "NeoTreeStringIcon" },
  Number = { icon = "󰎠", hl = "NeoTreeNumberIcon" },
  Boolean = { icon = "󰨙", hl = "NeoTreeBooleanIcon" },
  Array = { icon = "󰅪", hl = "NeoTreeSymbolicLinkTarget" },
  Object = { icon = "󰅩", hl = "NeoTreeSymbolicLinkTarget" },
  Key = { icon = "󰌆", hl = "NeoTreeSymbolicLinkTarget" },
  Null = { icon = "󰟢", hl = "NeoTreeSymbolicLinkTarget" },
  EnumMember = { icon = "󰀬", hl = "NeoTreeGitModified" },
  Struct = { icon = "󰌗", hl = "NeoTreeGitModified" },
  Event = { icon = "󱑉", hl = "NeoTreeGitModified" },
  Operator = { icon = "󰆕", hl = "NeoTreeGitModified" },
  TypeParameter = { icon = "󰗗", hl = "NeoTreeGitModified" },
}

local kinds_map = {}

---Initialize kind display, optionally overriding names and display entries.
---@param custom_kinds table<integer, string>? map of kind id to display name
---@param kinds table<string, {icon: string, hl: string}>? display entries by name
M.setup = function(custom_kinds, kinds)
  kinds_map = {}
  for id, name in pairs(kinds_id_to_name) do
    local display_name = name
    if custom_kinds and custom_kinds[id] then
      display_name = custom_kinds[id]
    end
    local display = (kinds and kinds[display_name]) or default_kinds[display_name] or {}
    kinds_map[id] = {
      name = display_name,
      icon = display.icon or default_kinds[display_name] and default_kinds[display_name].icon or "?",
      hl = display.hl or default_kinds[display_name] and default_kinds[display_name].hl or "",
    }
  end
end

---@param kind integer? LSP SymbolKind id
---@return neotree.LspKindDisplay
M.get_kind = function(kind)
  if type(kind) ~= "number" then
    return { name = "Root", icon = "", hl = "NeoTreeRootName" }
  end
  return kinds_map[kind] or { name = "Unknown", icon = "?", hl = "" }
end

M.setup()

return M
