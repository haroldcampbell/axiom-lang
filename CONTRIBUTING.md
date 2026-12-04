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

For local bootstrap work, build only the candidate you need. These targets
take an empty output directory and use the checked-in seed by default:

```sh
./scripts/rebuild-m61.sh --compiler /tmp/axiom-compiler-dev
./scripts/rebuild-m61.sh --toolchain /tmp/axiom-toolchain-dev
./scripts/rebuild-m62.sh --runner /tmp/axiom-runner-dev
./scripts/rebuild-m62.sh --native /tmp/axiom-native-proof
```

`--compiler` produces a portable compiler for explicit `axiom run` probes.
`--toolchain` produces the CLI sidecar. To exercise it through `axiom build`
or `axiom test`, copy the stock runner and its `src/stdlib` tree next to the
new CLI sidecar, and invoke that copy. `--runner` produces and self-tests one
native runner. `--native` proves the two native generations and stops before
the portable rebuild. The development outputs are not complete distributions.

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
On success the evidence directory contains `release.tar.gz` and its SHA-256
manifest. That archive is the one checked by the verifier.

Do not add `.go`, `.go.txt`, `go.mod`, `go.sum`, project-owned C shims or an
external native-toolchain dependency. Earlier bootstrap implementations are
preserved only in recorded Git revisions. The checked-in native seed must
remain byte-self-reproducible from the declared Axiom source closure.
