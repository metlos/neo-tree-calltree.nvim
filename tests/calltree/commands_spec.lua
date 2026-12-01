---Integration tests for the calltree UX commands: lazy expansion, re-root,
---direction toggle, jump-to-symbol. Real neo-tree renderer and windows with
---the mock resolver injected into the source state.

local nt = require("neo-tree")
local manager = require("neo-tree.sources.manager")
local mock = require("calltree.resolvers.mock")

nt.setup({ sources = { "calltree" }, default_source = "calltree" })
nt.ensure_config()
vim.cmd.source("/srcs/neo-tree.nvim/plugin/neo-tree.lua")

local TARGET = "/tmp/calltree_cmd_target.lua"
local BAR_FILE = "/tmp/calltree_cmd_b.lua"
local C_FILE = "/tmp/calltree_cmd_c.lua"

local function cr(l, c1, c2)
  return { start = { line = l, character = c1 }, ["end"] = { line = l, character = c2 } }
end

local function item(name, uri, line)
  line = line or 0
  return {
    name = name,
    kind = 12,
    uri = uri,
    range = {
      start = { line = line, character = 0 },
      ["end"] = { line = line, character = #name },
    },
    selectionRange = {
      start = { line = line, character = 2 },
      ["end"] = { line = line, character = 2 + #name },
    },
  }
end

local function main_item()
  return item("main", "file://" .. TARGET, 0)
end

local function bar_item()
  return item("bar", "file://" .. BAR_FILE, 5)
end

local function fresh_resolver()
  local qux = item("qux", "file://" .. C_FILE, 1)
  qux.call_range = cr(2, 0, 3)
  local corge = item("corge", "file://" .. C_FILE, 9)
  corge.call_range = cr(0, 15, 20)
  local baz = item("baz", "file://" .. C_FILE, 3)
  baz.call_range = cr(4, 1, 4)
  return mock.new({
    root = main_item(),
    edges = {
      ["file://" .. TARGET .. "#0:0-0:4#main"] = {
        callers = { bar_item(), qux },
        callees = { corge },
      },
      ["file://" .. BAR_FILE .. "#5:0-5:3#bar"] = {
        callers = { main_item(), baz },
        callees = {},
      },
      ["file://" .. C_FILE .. "#1:0-1:3#qux"] = {
        callers = {},
        callees = {},
      },
    },
  })
end

local function preview_winid()
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.w[w].neo_tree_preview == 1 then
      return w
    end
  end
  return nil
end

local function wait_for(predicate)
  assert.is_truthy(vim.wait(2000, predicate, 50), "condition not met in time")
end

local function get_resolver(state)
  return state.extra and state.extra.resolver or require("calltree.resolvers.auto")
end

local function open_calltree()
  local state = manager.get_state("calltree")
  state.extra = { direction = "callers", resolver = fresh_resolver() }
  vim.cmd("Neotree calltree left")
  wait_for(function()
    return state.tree ~= nil
  end)
  return state
end

describe("calltree commands", function()
  setup(function()
    vim.fn.writefile({ "local function main()", "end" }, TARGET)
    vim.fn.writefile({
      "line0",
      "line1",
      "line2",
      "line3",
      "line4",
      "local function bar()",
      "end",
    }, BAR_FILE)
    vim.fn.writefile({ "c line0", "c line1", "c line2", "c line3", "c line4" }, C_FILE)
  end)

  before_each(function()
    pcall(vim.cmd, "Neotree close")
    vim.cmd("edit " .. TARGET)
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
  end)

  after_each(function()
    pcall(vim.cmd, "Neotree close")
    require("neo-tree.sources.common.preview").hide()
  end)

  it("expands a node lazily through the resolver", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    -- cursor-style invocation, like a mapping would
    local _, linenr = state.tree:get_node("calltree_root.1")
    vim.api.nvim_win_set_cursor(state.winid, { linenr, 0 })
    state.commands.expand_node(state)

    wait_for(function()
      local bar = state.tree:get_node("calltree_root.1")
      return bar ~= nil and bar.loaded
    end)
    local bar = state.tree:get_node("calltree_root.1")
    assert.is_truthy(bar:is_expanded(), "bar expanded after fetch")
    assert.is_nil(state.tree:get_node("calltree_root.1.loading"), "placeholder gone")
    local names = vim.tbl_map(function(id)
      return state.tree:get_node(id).name
    end, bar:get_child_ids())
    assert.same({ "main ↻ recursive", "baz" }, names)
  end)

  describe("toggle_node", function()
    it("collapses an expanded node", function()
      local state = open_calltree()
      wait_for(function()
        return state.tree:get_node("calltree_root.1") ~= nil
      end)
      local bar = state.tree:get_node("calltree_root.1")
      state.commands.expand_node(state, bar)
      wait_for(function()
        return state.tree:get_node("calltree_root.1.1") ~= nil
      end)
      assert.is_truthy(bar:is_expanded(), "precondition: expanded")

      state.commands.toggle_node(state, bar)

      assert.is_falsy(bar:is_expanded(), "collapsed after toggle")
    end)

    it("re-expands an already loaded collapsed node without refetching", function()
      local state = open_calltree()
      wait_for(function()
        return state.tree:get_node("calltree_root.1") ~= nil
      end)
      local bar = state.tree:get_node("calltree_root.1")
      state.commands.expand_node(state, bar)
      wait_for(function()
        return state.tree:get_node("calltree_root.1.1") ~= nil
      end)
      state.commands.toggle_node(state, bar)
      assert.is_falsy(bar:is_expanded(), "precondition: collapsed")

      local calls = 0
      local resolver = get_resolver(state)
      local orig_children = resolver.children
      resolver.children = function(args, cb)
        calls = calls + 1
        return orig_children(args, cb)
      end

      state.commands.toggle_node(state, bar)

      assert.is_truthy(bar:is_expanded(), "expanded again")
      assert.equal(0, calls, "no refetch for a loaded node")
      assert.is_truthy(state.tree:get_node("calltree_root.1.1"), "children kept")
    end)

    it("lazily fetches a not-yet-loaded node", function()
      local state = open_calltree()
      wait_for(function()
        return state.tree:get_node("calltree_root.1") ~= nil
      end)
      local bar = state.tree:get_node("calltree_root.1")

      state.commands.toggle_node(state, bar)

      wait_for(function()
        return state.tree:get_node("calltree_root.1") ~= nil and state.tree:get_node("calltree_root.1").loaded
      end)
      assert.is_truthy(state.tree:get_node("calltree_root.1"):is_expanded(), "expanded after lazy fetch")
      assert.is_truthy(state.tree:get_node("calltree_root.1.1"), "children placed")
    end)

    it("is a no-op on a childless leaf", function()
      local state = open_calltree()
      wait_for(function()
        return state.tree:get_node("calltree_root.2") ~= nil
      end)
      local qux = state.tree:get_node("calltree_root.2")
      state.commands.expand_node(state, qux)
      wait_for(function()
        return state.tree:get_node("calltree_root.2").loaded
      end)

      local calls = 0
      local resolver = get_resolver(state)
      local orig_children = resolver.children
      resolver.children = function(args, cb)
        calls = calls + 1
        return orig_children(args, cb)
      end
      state.commands.toggle_node(state, state.tree:get_node("calltree_root.2"))

      assert.equal(0, calls, "no fetch for a childless node")
    end)
  end)

  describe("refresh_root", function()
    it("re-renders from the stored root item with expansion collapsed", function()
      local state = open_calltree()
      wait_for(function()
        return state.tree:get_node("calltree_root.1") ~= nil
      end)
      local bar = state.tree:get_node("calltree_root.1")
      state.commands.expand_node(state, bar)
      wait_for(function()
        return state.tree:get_node("calltree_root.1.1") ~= nil
      end)

      state.commands.refresh_root(state)

      wait_for(function()
        local root = state.tree:get_nodes()[1]
        return root ~= nil and root.id == "calltree_root" and root:get_child_ids() ~= nil and #root:get_child_ids() > 0
      end)
      local root = state.tree:get_nodes()[1]
      assert.equal("Callers of main", root.name, "same focus re-rendered")
      assert.is_truthy(root:is_expanded(), "root stays expanded")
      local bar2 = state.tree:get_node("calltree_root.1")
      assert.is_falsy(bar2:is_expanded(), "child expansion collapsed")
      assert.is_nil(bar2.loaded, "children refetch lazily on re-expand")
    end)

    it("drops a fetch that was in flight when refresh_root fired", function()
      -- resolver whose bar-children fetch completes only when flushed,
      -- so it lands after refresh_root has replaced the tree
      local pending = {}
      local state = manager.get_state("calltree")
      state.extra = {
        direction = "callers",
        resolver = {
          item_at = function(_, cb)
            cb(nil, main_item())
          end,
          children = function(args, cb)
            if args.item.name == "main" then
              cb(nil, { bar_item() })
            else
              table.insert(pending, function()
                cb(nil, { main_item() })
              end)
            end
          end,
        },
      }
      vim.cmd("Neotree calltree left")
      wait_for(function()
        return state.tree:get_node("calltree_root.1") ~= nil
      end)

      state.commands.toggle_node(state, state.tree:get_node("calltree_root.1"))
      state.commands.refresh_root(state)
      wait_for(function()
        local root = state.tree:get_nodes()[1]
        return root ~= nil and #root:get_child_ids() > 0
      end)

      -- the stale fetch completes now, against the re-rendered tree
      for _, flush in ipairs(pending) do
        flush()
      end

      local bar = state.tree:get_node("calltree_root.1")
      assert.is_truthy(bar, "fresh bar rendered")
      assert.is_nil(bar.loaded, "stale fetch must not load the fresh node")
      assert.is_nil(state.tree:get_node("calltree_root.1.1"), "no orphan children placed")
    end)
  end)

  describe("re-invoke while open", function()
    it("focuses the tree without re-navigating at the code window cursor", function()
      local state = open_calltree()
      wait_for(function()
        return state.tree:get_node("calltree_root.1") ~= nil
      end)
      assert.is_falsy(state.dirty, "navigate clears the dirty flag")

      local resolves = 0
      local resolver = state.extra.resolver
      local orig_item_at = resolver.item_at
      resolver.item_at = function(args, cb)
        resolves = resolves + 1
        return orig_item_at(args, cb)
      end
      local bar_before = state.tree:get_node("calltree_root.1")

      -- move the code-window cursor elsewhere; a re-invoke must not re-root
      vim.api.nvim_set_current_win(state.lsp_winid)
      vim.api.nvim_win_set_cursor(state.lsp_winid, { 2, 3 })

      vim.cmd("Neotree calltree left")

      assert.equal(0, resolves, "no second resolution while open")
      assert.equal(state.winid, vim.api.nvim_get_current_win(), "tree focused")
      assert.equal(bar_before, state.tree:get_node("calltree_root.1"), "nodes untouched")
    end)
  end)

  describe("background refresh fan-out", function()
    -- manager.refresh(source_name) ignores its argument and navigates every
    -- state in the current tab: a file write, git event or cwd change in any
    -- other source (e.g. the default-on enable_refresh_on_write) reaches the
    -- calltree as a navigate with no path_to_reveal.

    -- Open the tree with a resolver that maps the cursor position to a focus:
    -- the first line of TARGET resolves main, anything below it bar. Records
    -- every position it was asked to resolve.
    local function open_position_aware(positions)
      local state = manager.get_state("calltree")
      state.extra = {
        direction = "callers",
        resolver = {
          item_at = function(args, cb)
            table.insert(positions, args.position)
            cb(nil, args.position[1] == 0 and main_item() or bar_item())
          end,
          children = function(args, cb)
            if args.item.name == "main" then
              cb(nil, { bar_item() })
            else
              cb(nil, { main_item() })
            end
          end,
        },
      }
      vim.cmd("Neotree calltree left")
      wait_for(function()
        return state.tree ~= nil and state.tree:get_node("calltree_root.1") ~= nil
      end)
      return state
    end

    it("keeps the focus and expansion when another source refreshes", function()
      local positions = {}
      local state = open_position_aware(positions)
      assert.equal("Callers of main", state.tree:get_nodes()[1].name)

      state.commands.expand_node(state, state.tree:get_node("calltree_root.1"))
      wait_for(function()
        return state.tree:get_node("calltree_root.1.1") ~= nil
      end)

      -- the user switches to the editor and moves onto another element
      vim.api.nvim_set_current_win(state.lsp_winid)
      vim.api.nvim_win_set_cursor(state.lsp_winid, { 2, 0 })

      manager.refresh("filesystem")
      vim.wait(100, function() return false end, 50)

      assert.equal(1, #positions, "no second resolution at the moved cursor")
      assert.equal("Callers of main", state.tree:get_nodes()[1].name, "focus kept")
      assert.is_truthy(state.tree:get_node("calltree_root.1"):is_expanded(), "expansion kept")
      assert.is_truthy(state.tree:get_node("calltree_root.1.1"), "fetched children kept")
    end)

    it("drops a background refresh that fires while the focus resolves", function()
      local resolves = 0
      local resolve_item
      local state = manager.get_state("calltree")
      state.extra = {
        direction = "callers",
        resolver = {
          item_at = function(_, cb)
            resolves = resolves + 1
            resolve_item = cb
          end,
          children = function(args, cb)
            if args.item.name == "main" then
              cb(nil, { bar_item() })
            else
              cb(nil, {})
            end
          end,
        },
      }
      vim.cmd("Neotree calltree left")
      wait_for(function()
        return resolve_item ~= nil
      end)
      local first_resolve = resolve_item

      -- the user switches to the editor; the cursor lands on another element
      vim.api.nvim_set_current_win(state.lsp_winid)
      vim.api.nvim_win_set_cursor(state.lsp_winid, { 2, 0 })

      -- the refresh arrives while the focus is still resolving
      manager.refresh("filesystem")

      -- the original resolution completes afterwards
      first_resolve(nil, main_item())
      wait_for(function()
        local root = state.tree:get_nodes()[1]
        return root ~= nil and root.name == "Callers of main"
      end)

      assert.equal(1, resolves, "the background refresh must not start a second resolution")
    end)

    it("keeps the guard across a state.extra swap (README resolver injection)", function()
      local positions = {}
      local state = open_position_aware(positions)
      assert.equal("Callers of main", state.tree:get_nodes()[1].name)

      -- the README documents swapping state.extra wholesale to inject a
      -- resolver while the tree is open; internal bookkeeping must survive it
      state.extra = {
        direction = "callers",
        resolver = state.extra.resolver,
      }

      manager.refresh("filesystem")
      vim.wait(100, function() return false end, 50)

      assert.equal(1, #positions, "no resolution after an extra swap + refresh")
      assert.equal("Callers of main", state.tree:get_nodes()[1].name, "focus kept")
    end)

    it("reveal re-resolves the focus at the moved cursor", function()
      local positions = {}
      local state = open_position_aware(positions)
      assert.equal("Callers of main", state.tree:get_nodes()[1].name)

      vim.api.nvim_set_current_win(state.lsp_winid)
      vim.api.nvim_win_set_cursor(state.lsp_winid, { 2, 0 })
      require("neo-tree.command").execute({ source = "calltree", reveal = true })

      wait_for(function()
        local root = state.tree and state.tree:get_nodes()[1]
        return root ~= nil and root.name == "Callers of bar"
      end)
      assert.equal(2, #positions, "reveal re-resolves at the cursor")
    end)

    it("reopening after close re-resolves the focus at the cursor", function()
      local positions = {}
      local state = open_position_aware(positions)
      assert.equal("Callers of main", state.tree:get_nodes()[1].name)

      vim.cmd("Neotree close")
      vim.api.nvim_win_set_cursor(state.lsp_winid, { 2, 0 })
      vim.cmd("Neotree calltree left")

      wait_for(function()
        local root = state.tree and state.tree:get_nodes()[1]
        return root ~= nil and root.name == "Callers of bar"
      end)
      assert.equal(2, #positions, "reopen re-resolves at the cursor")
    end)
  end)

  it("marks children that repeat an ancestor as non-expandable", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    local bar = state.tree:get_node("calltree_root.1")
    state.commands.expand_node(state, bar)

    wait_for(function()
      return state.tree:get_node("calltree_root.1.1") ~= nil
    end)
    local repeat_node = state.tree:get_node("calltree_root.1.1") -- main again
    assert.is_truthy(repeat_node.extra.recursive)
    assert.equal(0, #repeat_node:get_child_ids())
    -- expanding the marker fetches nothing
    state.commands.expand_node(state, repeat_node)
    assert.equal(0, #repeat_node:get_child_ids())
  end)

  it("renders an edge-less node as a loaded leaf", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.2") ~= nil
    end)

    local qux = state.tree:get_node("calltree_root.2")
    state.commands.expand_node(state, qux)

    wait_for(function()
      return state.tree:get_node("calltree_root.2").loaded
    end)
    assert.equal(0, #state.tree:get_node("calltree_root.2"):get_child_ids())
  end)

  it("re-roots at a node keeping the direction", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    local bar = state.tree:get_node("calltree_root.1")
    state.commands.re_root(state, bar)

    wait_for(function()
      local root = state.tree:get_nodes()[1]
      return root.name == "Callers of bar"
    end)
    wait_for(function()
      return #state.tree:get_node("calltree_root"):get_child_ids() > 0
    end)
    local names = vim.tbl_map(function(id)
      return state.tree:get_node(id).name
    end, state.tree:get_node("calltree_root"):get_child_ids())
    table.sort(names)
    assert.same({ "baz", "main" }, names)
    assert.equal("callers", state.extra.direction)
  end)

  it("re-root on the merged root is a no-op", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    local root = state.tree:get_nodes()[1]
    state.commands.re_root(state, root)

    assert.equal("Callers of main", state.tree:get_nodes()[1].name)
    assert.equal("bar", state.tree:get_node("calltree_root.1").name)
  end)

  it("toggles direction at the current root without moving it", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)
    assert.equal("Callers of main", state.tree:get_nodes()[1].name)

    state.commands.toggle_direction(state)

    wait_for(function()
      local root = state.tree:get_nodes()[1]
      return root.name == "Callees of main"
    end)
    wait_for(function()
      return #state.tree:get_node("calltree_root"):get_child_ids() > 0
    end)
    local names = vim.tbl_map(function(id)
      return state.tree:get_node(id).name
    end, state.tree:get_node("calltree_root"):get_child_ids())
    assert.same({ "corge" }, names)
    assert.equal("callees", state.extra.direction)
  end)

  it("jumps to the definition when the edge has no call site", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    local bar = state.tree:get_node("calltree_root.1")
    state.commands.jump_to_symbol(state, bar)

    assert.equal(state.lsp_winid, vim.api.nvim_get_current_win())
    local buf_name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(state.lsp_winid))
    assert.equal(BAR_FILE, buf_name)
    assert.same({ 6, 2 }, vim.api.nvim_win_get_cursor(state.lsp_winid))
  end)

  it("jumps to the call site for a caller node", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.2") ~= nil
    end)

    local qux = state.tree:get_node("calltree_root.2")
    state.commands.jump_to_symbol(state, qux)

    assert.equal(state.lsp_winid, vim.api.nvim_get_current_win())
    local buf_name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(state.lsp_winid))
    assert.equal(C_FILE, buf_name)
    assert.same({ 3, 0 }, vim.api.nvim_win_get_cursor(state.lsp_winid))
  end)

  it("jumps to the call site in the parent's file for a callee node", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)
    state.commands.toggle_direction(state)
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil and state.tree:get_node("calltree_root.1").name == "corge"
    end)

    state.commands.jump_to_symbol(state, state.tree:get_node("calltree_root.1"))

    local buf_name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(state.lsp_winid))
    assert.equal(TARGET, buf_name)
    assert.same({ 1, 15 }, vim.api.nvim_win_get_cursor(state.lsp_winid))
  end)

  it("jumps to the call site of a lazily fetched child", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    state.commands.expand_node(state, state.tree:get_node("calltree_root.1"))
    wait_for(function()
      return state.tree:get_node("calltree_root.1.2") ~= nil
    end)

    state.commands.jump_to_symbol(state, state.tree:get_node("calltree_root.1.2"))

    local buf_name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(state.lsp_winid))
    assert.equal(C_FILE, buf_name)
    assert.same({ 5, 1 }, vim.api.nvim_win_get_cursor(state.lsp_winid))
  end)

  it("previews the jump target in a floating window", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.2") ~= nil
    end)
    local _, linenr = state.tree:get_node("calltree_root.2")
    vim.api.nvim_win_set_cursor(state.winid, { linenr, 0 })

    state.resolved_mappings["p"].handler()
    wait_for(function()
      return preview_winid() ~= nil
    end)

    local win = preview_winid()
    local buf = vim.api.nvim_win_get_buf(win)
    assert.same(
      { "c line0", "c line1", "c line2", "c line3", "c line4" },
      vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    )
    assert.same({ 3, 0 }, vim.api.nvim_win_get_cursor(win))
  end)

  it("toggles the preview closed on a second press", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.2") ~= nil
    end)
    local _, linenr = state.tree:get_node("calltree_root.2")
    vim.api.nvim_win_set_cursor(state.winid, { linenr, 0 })

    state.resolved_mappings["p"].handler()
    wait_for(function()
      return preview_winid() ~= nil
    end)
    local win = preview_winid()

    state.resolved_mappings["p"].handler()
    wait_for(function()
      return not vim.api.nvim_win_is_valid(win)
    end)
  end)

  it("jumps to the focus definition from the merged root", function()
    local state = open_calltree()
    wait_for(function()
      return state.tree:get_node("calltree_root.1") ~= nil
    end)

    state.commands.jump_to_symbol(state, state.tree:get_nodes()[1])

    assert.equal(state.lsp_winid, vim.api.nvim_get_current_win())
    local buf_name = vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(state.lsp_winid))
    assert.equal(TARGET, buf_name)
    assert.same({ 1, 2 }, vim.api.nvim_win_get_cursor(state.lsp_winid))
  end)

  it("jump on the error root is a no-op", function()
    local state = manager.get_state("calltree")
    state.extra = { direction = "callers", resolver = mock.new({}) }
    vim.cmd("Neotree calltree left")
    wait_for(function()
      return state.tree ~= nil
    end)

    state.commands.jump_to_symbol(state, state.tree:get_nodes()[1])

    assert.equal("No callable found at cursor", state.tree:get_nodes()[1].name)
  end)
end)
