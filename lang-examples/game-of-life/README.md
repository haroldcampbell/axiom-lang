# Conway's Game of Life

This program prints three generations of a blinker on a 5×5 board. Live
cells appear as `#`, dead cells as `.`. The middle three cells start in a
horizontal line, turn vertical, then return to the starting pattern. Cells
beyond the board count as dead.

With the [example setup](../README.md) in place, run from `axiom-lang`.

```sh
axiom build -o "$out/life" lang-examples/game-of-life/main.ax
axiom run "$out/life"
```

## Read the code

- `neighbors` checks the eight surrounding positions with nested `for`
  loops. The conditions check the bounds before indexing the slice.
- `step` reads one generation and writes to a separate slice. Every cell's
  next state depends on the same starting board.
- `current, next = next, current` swaps the slices for reuse. Both bindings
  use `var` because they are reassigned. A `let` binding, such as the row
  buffer in `draw`, can still hold a slice whose elements are mutable.
- `draw` converts each row of bytes to `Text` and sends it to stdout with
  `cli.Out`. `cli.Exit(0)` finishes after printing the boards.

Try changing the seed to a 2×2 block. Each generation should show the same
board.
