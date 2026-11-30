---Resolve the highlight group a position gets in its source file, as the
---file is rendered there. Works on hidden buffers: files not open in a
---window have no active treesitter highlighter, so get_captures_at_pos
---returns nothing — this module parses and queries them itself.
---Buffers are loaded unlisted (like neo-tree's preview) and stay cached
---for the session; a missing or unparseable file simply yields no group.
local M = {}

---Winning capture for a position, mirroring the highlighter's rule:
---highest metadata.priority (default treesitter priority), ties broken by
---iteration order — nvim draws equal-priority marks last-wins.
---@param root TSNode syntax tree root
---@param buf integer buffer the tree was parsed from
---@param lang string treesitter language
---@param pos ct.Loc {row, col} of the symbol's name
---@return string? capture name of the winning capture
local function winning_capture(root, buf, lang, pos)
  local query = vim.treesitter.query.get(lang, "highlights")
  if not query then
    return nil
  end
  local best, best_priority = nil, nil
  for id, node, metadata in query:iter_captures(root, buf, pos[1], pos[1] + 1) do
    if vim.treesitter.is_in_node_range(node, pos[1], pos[2]) then
      local capture = query.captures[id]
      local priority = vim._tointeger(
        metadata.priority or (metadata[capture] and metadata[capture].priority)
      ) or vim.hl.priorities.treesitter
      if not best or priority >= best_priority then
        best, best_priority = capture, priority
      end
    end
  end
  return best
end

---Highlight group a position gets in its source file, nil when unknown.
---Falls back from the language-suffixed group ("@function.lua") to the
---generic one ("@function"); neither existing leaves the choice to the
---caller. Pure lookup: the buffer is only read, never displayed.
---@param uri string source file uri
---@param pos ct.Loc {row, col} of the symbol's name
---@return string? highlight group name
M.hl_at = function(uri, pos)
  local ok, result = pcall(function()
    local buf = vim.uri_to_bufnr(uri)
    if not vim.api.nvim_buf_is_loaded(buf) then
      vim.fn.bufload(buf)
      if vim.bo[buf].filetype == "" then
        local ft = vim.filetype.match({ buf = buf })
        if ft then
          vim.bo[buf].filetype = ft
        end
      end
    end
    local parser = vim.treesitter.get_parser(buf)
    if not parser then
      return nil
    end
    local tree = parser:parse()[1]
    if not tree then
      return nil
    end
    local capture = winning_capture(tree:root(), buf, parser:lang(), pos)
    if not capture then
      return nil
    end
    if vim.fn.hlexists("@" .. capture .. "." .. parser:lang()) == 1 then
      return "@" .. capture .. "." .. parser:lang()
    end
    if vim.fn.hlexists("@" .. capture) == 1 then
      return "@" .. capture
    end
    return nil
  end)
  if not ok then
    return nil
  end
  return result
end

return M
