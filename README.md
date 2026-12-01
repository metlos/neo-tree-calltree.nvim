# neo-tree-calltree.nvim

A [neo-tree.nvim](https://github.com/nvim-neo-tree/neo-tree.nvim) source that shows the call tree of a function: invoke
it with the cursor on (or inside) a callable in a buffer and it resolves the symbol via LSP and renders **all callers**
(who calls this function, recursively) or **all callees** (what this function calls, recursively) as a lazily expanding
tree.

## Status

Working: callHierarchy resolution with references-based fallback, lazy expansion, merged root node carrying the focus
item, re-root, direction toggle, cycle-safe rendering, jump-to-symbol at the call site (root included), floating
preview, strict `<cr>` expand/collapse toggle, `R` refresh. Unit tested with mocked LSP responses (84 specs). See
[Development](#development) for how to run them.

## Requirements

- Neovim ≥ 0.10
- [neo-tree.nvim](https://github.com/nvim-neo-tree/neo-tree.nvim)
- One or more LSP servers attached to your buffers; callHierarchy capability is used when the server supports it,
  otherwise a references-based fallback resolves edges via document symbols.

## Install

The plugin registers as a neo-tree source; there is no `plugin/` directory and nothing loads before neo-tree requires
the `calltree` module.

### lazy.nvim

```lua
{
  "you/neo-tree-calltree.nvim",
  dependencies = { "nvim-neo-tree/neo-tree.nvim" },
}
```

### manual

Add the repo to your runtimepath (e.g. `vim.opt.rtp:append("/path/to/neo-tree-calltree.nvim")`).

## Setup

```lua
require("neo-tree").setup({
  sources = { "filesystem", "calltree" },
  calltree = {
    direction = "callers", -- initial direction: "callers" or "callees"
  },
})
```

## Usage

Put the cursor on or inside a function, then:

```
:Neotree calltree
```

The tree opens with the resolved callable as a merged root node — "Callers of my_fn" (or "Callees of my_fn") — with one
level of callers (or callees) directly beneath it. The root is a real node: `o` on it jumps to the focus's definition,
and re-rooting on it is a no-op.

| Key    | Action                                                           |
| ------ | ---------------------------------------------------------------- |
| `<cr>` | expand/collapse toggle (lazily fetches children on first expand) |
| `o`    | jump to the call site of the edge above (definition as fallback) |
| `p`    | toggle a floating preview of the jump target                     |
| `R`    | refresh the tree from the stored root item                       |
| `r`    | re-root the tree on node under cursor                            |
| `d`    | toggle callers↔callees direction                                 |

`<cr>` is a strict toggle: on an expanded node it collapses, on a collapsed node with children it expands, on a
not-yet-loaded node it lazily fetches its callers/callees, and it does nothing on non-expandable nodes (childless
leaves, `↻ recursive` markers). `R` re-renders the tree from the stored root item — expansion state resets and children
refetch lazily on re-expand. Invoking `:Neotree calltree` again while the window is open just focuses the tree; close
and reopen it (or press `R`) to resolve a new focus at the code window's cursor. The tree is immune to background
refreshes while open (file writes, git or cwd events in other neo-tree sources re-navigate every open source — the
calltree ignores those, keeping your focus and expansion); `:Neotree calltree reveal` re-resolves at the cursor.

`o` lands where the edge above the node is used: in callers mode, at the caller's invocation of the focus; in callees
mode, at the parent's invocation of the callee. When the resolver reported no call-site range, the jump falls back to
the symbol's definition (`selectionRange`). `p` previews the same target in a floating window and follows the tree
cursor; press again to close.

Each symbol line carries a right-aligned location column — the jump target's path relative to the current working
directory plus its 1-based line number (`b.lua:12`); the same target `o`/`p` act on. Symbol names render with the same
syntax highlighting they get in their source file (treesitter, resolved from the symbol's definition; falls back to the
symbol-kind highlight when the file has no treesitter support).

Recursive calls render as `name ↻ recursive` and are not expandable. When the call hierarchy is cyclic, an ancestor
appearing as its own descendant is marked instead of fetched again.

### Resolvers

Resolution goes through a resolver with two operations: `item_at` (cursor → root callable) and `children` (node → its
callers/callees). Children items carry `call_range`, the range of the call site the edge points at (where the caller
invokes the child, or the parent invokes the callee). The default resolver tries callHierarchy first and falls back to a
references-based scan when the server does not support callHierarchy. To plug in your own:

```lua
-- after :Neotree calltree has opened at least once, or via state hooks
local state = require("neo-tree.sources.manager").get_state("calltree")
state.extra.resolver = require("calltree.resolvers.mock").new({ root = ..., edges = ... })
```

Known limits: no auto-refresh on buffer edits (use `R`); LSP request timeout fixed at 5 seconds.

## Development

Tests (busted, run inside headless nvim):

```
make test
```

Formatting (stylua):

```
make format
```

Tests run against mocked LSP responses — no language server needed. The test `LPATH` expects neo-tree at
`/srcs/neo-tree.nvim` and nui/plenary under `/tmp` (dev environment layout); adjust the `Makefile` if your layout
differs.
