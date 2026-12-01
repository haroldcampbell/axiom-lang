# Contributing to Axiom

Active compiler, tooling and standard-library implementation is Axiom source
under `bootstrap/`. Add every release input and output mapping to
`toolchain/active-sources.txt`; host primitives must also be declared in
`toolchain/host-abi.json`. Do not add compiler, command or library policy to
the native runner boundary.

Use the checked-in runner to rebuild and verify changes:

```sh
rebuilt=$(mktemp -d)
rmdir "$rebuilt"
./scripts/rebuild-m61.sh "$rebuilt"
./scripts/test.sh
```

The rebuild must use no Go, Python, Apple SDK, native compiler, assembler,
linker or network. `scripts/test.sh` creates complete T1 and T2 trees in
renamed roots, compares every byte, exercises the stock archive and reruns the
active suite with Git and bootstrap history unavailable.

`historical/go-bootstrap/` is reference-only provenance from the last active
Go bootstrap revision. Active code, tests, examples, installation, rebuilding
and packaging must not depend on it. The native runner remains an immutable
stage-0 trust anchor until the separately approved M6.2 work replaces it.
