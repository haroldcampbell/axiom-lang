# M55 go/no-go: lexer on a register VM

The experiment behind the M55 go/no-go recorded in
`specs/milestones-planned/m55-portable-bytecode-vm/milestone.md` (parent repository).

- `baseline.ax` ran on the tree-walking runner that M55 EQ-03 retired. Mode `reallex` runs a
  verbatim copy of `frontend.lex`; `corelex` runs an integer-only core with
  the same steps; `real` and `core` also print a checksum over class, start,
  end, precedence, body depth and body close of every token.
- `lexer.asm` is that core, hand-written as register bytecode (244
  instructions, four u16 fields each). Keep it as a fixture: the M55 emitter's
  output for the lexer must produce the same tokens and run at least as fast.
- `vm.ax` is the dispatch loop, written in the native subset that the runner
  uses, and built with `native.backend.ax`.

Replay from the child checkout (`P` is an empty scratch directory; the
assembler and bundler live in the parent's `.ai/m55/`):

```sh
cut -d' ' -f1 toolchain/active-sources.txt | grep '\.ax$' | sed "s|^|$PWD/|" > "$P/files.txt"
python3 -I ../.ai/m55/asm.py testdata/m55/go-no-go/lexer.asm "$P/lexer.bin"
python3 -I ../.ai/m55/bundle.py "$P/files.txt" "$P/bundle.bin"
axiom build -o "$P/linker.axb" bootstrap/native.backend.ax
axiom build -o "$P/vm.axb" testdata/m55/go-no-go/vm.ax
axiom run "$P/linker.axb" -- build -o "$P/vm" "$P/vm.axb"
axiom build -o "$P/baseline.axb" testdata/m55/go-no-go/baseline.ax
"$P/vm" "$P/lexer.bin" "$P/bundle.bin" 1 1          # tokens, checksum
axiom run "$P/baseline.axb" -- real 1 "$P/files.txt"  # same tokens and checksum
"$P/vm" "$P/lexer.bin" "$P/bundle.bin" 20 0         # time 20 passes
axiom run "$P/baseline.axb" -- corelex 20 "$P/files.txt"   # the same 20 passes
```

M55-PERF-02 compares the last two commands: the same algorithm, emitted and
hand-written, each on a VM built by the same native backend. `reallex` does
more work a token (a record, its text and the number-spelling checks), so it
is reported beside them, not compared.
