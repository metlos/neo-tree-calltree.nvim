# neo-tree-calltree.nvim

A [neo-tree.nvim](https://github.com/nvim-neo-tree/neo-tree.nvim) source that shows the call tree of a function: invoke
it with the cursor on (or inside) a callable in a buffer and it resolves the symbol via LSP and renders **all callers**
(who calls this function, recursively) or **all callees** (what this function calls, recursively) as a lazily expanding
tree.

## Status

Working: callHierarchy resolution with references-based fallback, lazy expansion, merged root node carrying the focus
item, re-root, direction toggle, cycle-safe rendering, jump-to-symbol (root included), call-site ranges on edges. Unit
tested with mocked LSP responses (68 specs). See [Development](#development) for how to run them.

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

| Key     | Action                                             |
| ------- | -------------------------------------------------- |
| `<tab>` | expand a node (lazily fetches its callers/callees) |
| `<cr>`  | jump to the symbol's definition                    |
| `o`     | jump to the symbol's definition                    |
| `r`     | re-root the tree on node under cursor              |
| `d`     | toggle callers↔callees direction                   |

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

Known limits: refresh by re-invoking `:Neotree calltree` (no auto-refresh on buffer edits); LSP request timeout fixed at
5 seconds.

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
