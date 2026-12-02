# Contributing to Axiom

The native runner, compiler, tooling and standard-library implementation is
Axiom source under `bootstrap/`. Add every release input and output mapping to
`toolchain/active-sources.txt`; host primitives must also be declared in
`toolchain/host-abi.json`. Do not add compiler, command or library policy to
the native runner boundary.

Use the checked-in runner to rebuild and verify changes:

```sh
rebuilt=$(mktemp -d)
rmdir "$rebuilt"
./scripts/rebuild-m62.sh "$rebuilt"
./scripts/test.sh
```

The rebuild must use no Go, Python, Apple SDK, native compiler, assembler,
linker or network. `scripts/test.sh` creates complete T1 and T2 trees in
renamed roots, compares every byte, exercises the stock archive and reruns the
active suite with Git and bootstrap history unavailable.

Do not add `.go`, `.go.txt`, `go.mod`, `go.sum`, project-owned C shims or an
external native-toolchain dependency. Earlier bootstrap implementations are
preserved only in recorded Git revisions. The checked-in native seed must
remain byte-self-reproducible from the declared Axiom source closure.
