# Fibonacci

This program prints the nth Fibonacci number using zero-based indexing
(`F(0) = 0`, `F(1) = 1`). It accepts a decimal index from 0 through 46.
`F(46)` is the last term that fits in a signed 32-bit integer.

With the [example setup](../README.md) in place, run from `axiom-lang`.

```sh
axiom build -o "$out/fibonacci" lang-examples/fibonacci/main.ax
axiom run "$out/fibonacci" -- 10
printf '10\n' | axiom run "$out/fibonacci"
```

Both commands print `55` followed by a newline. With no argument the
program uses `std.cli.In` and reads up to 64 bytes through EOF. At a
terminal, type the number and press Enter, then Ctrl-D on the empty line.

## Read the code

- `parseIndex` trims spaces, tabs, CR, and LF from the ends of the input.
  It indexes `Text` by byte and accumulates decimal digits as an `Int`.
  Its `(Int, Bool)` result tells the caller whether the index is valid.
- The Fibonacci loop uses two `I32` variables. In the multiple assignment
  both right-hand expressions use the prior values. The loop stops at the
  requested term so it never computes `F(47)`.
- Returning an `I32` from `main` prints the number and exits successfully
  under the M3 executable wrapper. On error the program uses `cli.Err` and
  explicitly sets an exit status. Invalid input exits with status 2 and
  stdin read failures exit with status 1.
