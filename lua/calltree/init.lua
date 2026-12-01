--This file should have all functions that are in the public api and either set
--or read the state of this source.

local utils = require("neo-tree.utils")
local renderer = require("neo-tree.ui.renderer")
local commands = require("calltree.commands")

local default_direction = "callers"

---@class neotree.sources.Calltree : neotree.Source
local M = {
  name = "calltree",
  display_name = " 󰬌 Calltree ",
}

---Navigate the calltree source: resolve the callable under the cursor of the
---originating buffer and render root + one level of children.
---
---A navigate with no path_to_reveal while the tree is already open is the
---background fan-out from manager.refresh (it ignores its source argument and
---re-navigates every state in the tab: file writes, git events, cwd changes
---from any other source). The tree must not re-resolve at the code window's
---transient cursor then — the focus is the user's last explicit choice. The
---explicit paths keep full navigation: reveal, and close/reopen (window gone).
---The marker lives on state, not state.extra: extra is the user-injectable
---namespace (README resolver swaps replace it wholesale) while the marker is
---internal bookkeeping that must survive those swaps, like lsp_winid/lsp_bufnr.
---@param state neotree.State
---@param path string? ignored; the root comes from the cursor position
---@param path_to_reveal string? unused
---@param callback function? called after the tree is rendered
---@param async boolean? unused; resolution is always async through the resolver
M.navigate = function(state, path, path_to_reveal, callback, async)
  if path_to_reveal == nil and state.calltree_navigated and renderer.window_exists(state) then
    state.dirty = false
    if type(callback) == "function" then
      vim.schedule(callback)
    end
    return
  end
  state.lsp_winid, _ = utils.get_appropriate_window(state)
  state.lsp_bufnr = vim.api.nvim_win_get_buf(state.lsp_winid)
  state.path = vim.api.nvim_buf_get_name(state.lsp_bufnr)
  -- clean render: a later :Neotree calltree focuses the window instead of
  -- re-navigating at the code window's cursor (filesystem pattern)
  state.dirty = false

  local direction = state.extra and state.extra.direction or default_direction
  state.extra = state.extra or {}
  state.extra.direction = direction
  state.extra.root_item = nil
  state.calltree_navigated = true

  local row, col = unpack(vim.api.nvim_win_get_cursor(state.lsp_winid)) --[[@diagnostic disable-line:deprecated]]
  commands.navigate(state, { row - 1, col }, function()
    if type(callback) == "function" then
      callback()
    end
  end)
end

---@class (exact) neotree.Config.Calltree : neotree.Config.Source
---@field direction ct.Direction? initial direction: "callers" (default) or "callees"
---@field renderers neotree.Config.DocumentSymbols.Renderers?

---Default config seeded into neo-tree's config for this source.
M.default_config = {
  renderers = {
    root = {
      { "indent" },
      { "icon", default = "C" },
      { "name", zindex = 10 },
    },
    symbol = {
      { "indent", with_expanders = true },
      { "kind_icon", default = "?" },
      {
        "container",
        content = {
          { "name", zindex = 10 },
          { "location", zindex = 10 },
        },
      },
    },
  },
  window = {
    mappings = {
      ["<cr>"] = "toggle_node",
      ["o"] = "jump_to_symbol",
      ["R"] = "refresh_root",
      ["r"] = "re_root",
      ["d"] = "toggle_direction",
      ["p"] = {
        "toggle_preview",
        config = { use_float = true },
      },
      -- neo-tree's global <tab> = select has no meaning here
      ["<tab>"] = "noop",
    },
  },
}

---Configures the source, called by neo-tree's setup.
---@param config neotree.Config.Calltree
---@param global_config neotree.Config.Base
M.setup = function(config, global_config)
  default_direction = config.direction or "callers"
end

return M
