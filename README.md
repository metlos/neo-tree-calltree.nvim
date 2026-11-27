# neo-tree-calltree.nvim

A [neo-tree.nvim](https://github.com/nvim-neo-tree/neo-tree.nvim) source that shows the call tree of a
function: invoke it with the cursor on (or inside) a callable in a buffer and it resolves the symbol via
LSP and renders **all callers** (who calls this function, recursively) or **all callees** (what this
function calls, recursively) as a lazily expanding tree.

## Status

Early development. Source skeleton with mock resolver — see `.pi/strata/calltree/` for the plan.

## Usage (once functional)

```lua
require("neo-tree").setup({
  sources = { "filesystem", "calltree" },
})
```

Then `:Neotree calltree` on a symbol opens the tree. Expand nodes to walk the call graph, re-root on a
node to make it the new focus, toggle between callers and callees directions.

## Development

Tests (busted, run inside headless nvim):

```
make test
```
