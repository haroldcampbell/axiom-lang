# Contributing to Axiom

The native runner, compiler, tooling and standard-library implementation is
Axiom source under `bootstrap/`. Add every release input and output mapping to
`toolchain/active-sources.txt`; host primitives must also be declared in
`toolchain/host-abi.json`. Do not add compiler, command or library policy to
the native runner boundary.

Install the checked-in release and run the contributor fixture suite.

```sh
prefix=$(mktemp -d)
./scripts/install.sh "$prefix"
"$prefix/bin/axiom" test --fixtures testdata test/toolchain
```

Add `--run PREFIX --json` to rerun a named group or case. Each case stages
its own inputs and invokes the installed executable.

Use the checked-in runner for rebuild and release qualification.

```sh
rebuilt=$(mktemp -d)
rmdir "$rebuilt"
./scripts/rebuild-m62.sh "$rebuilt"
"$prefix/bin/axiom" verify release --evidence "$evidence"
```

The rebuild must use no Go, Python, Apple SDK, native compiler, assembler,
linker or network. The release verifier compares R1/R2 and T1/T2 byte for
byte, installs the stock archive, and reruns the suites with Git and bootstrap
history unavailable. Use a new or empty evidence directory. See
[the M17 fixture notes](testdata/m17/README.md) for named reruns and an example
of the evidence retained by the release workflow.

Do not add `.go`, `.go.txt`, `go.mod`, `go.sum`, project-owned C shims or an
external native-toolchain dependency. Earlier bootstrap implementations are
preserved only in recorded Git revisions. The checked-in native seed must
remain byte-self-reproducible from the declared Axiom source closure.
