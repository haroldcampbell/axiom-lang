# Axiom

This repository contains the Axiom bootstrap compilers. The M1 entry point
implements the original single-entry-point subset. The M2 seed and Axiom
driver also accept module-based programs and emit native executables through
the pinned Go toolchain.

## Build and test

Set `AXIOM_GO` to the absolute path of the verified private Go executable. The
explicit path prevents an accidental substitution by another Go installation.

```sh
export AXIOM_GO=/absolute/path/to/private/go/bin/go
export GOEXPERIMENT=enums
export GOTOOLCHAIN=local
./scripts/verify-toolchain.sh
"$AXIOM_GO" build -o bin/axiom ./cmd/axiom
./scripts/test.sh
```

Build and run an Axiom program:

```sh
./bin/axiom build -o /tmp/returns-42 testdata/conformance/returns-42.ax
/tmp/returns-42
```

The compiler never replaces an existing output path. Source rejection exits 1;
usage, input, backend, and publication failures exit 2.

## Pinned M1 toolchain

M1 uses the private Go source revision
`20481875f68f3e40b8105d75be3f61b5cba824a1`, rebuilt from that clean source as
`go1.28-devel_20481875f68` with `GOEXPERIMENT=enums`. The selected host and
native target are `darwin/arm64`. `scripts/verify-toolchain.sh` ties the binary
banner and `GOROOT` back to the clean source revision before acceptance tests.

## Rebuild the M2 compiler

From a clean checkout, with the environment above:

```sh
artifacts=$(mktemp -d)
./scripts/verify-m2.sh "$artifacts"
"$artifacts/a2" build -o "$artifacts/demo" testdata/m2/201-functions-and-closures.ax
"$artifacts/demo"
```

The script builds the Go-hosted seed with the small bridge in
`bootstrap/bridge`. The seed lowers `bootstrap/compiler.ax` and its imported
`syntax.ax` to build A1. A1 reads the same Axiom sources to build A2. Each
compiler runs the same numbered fixtures, and the script prints the binary
hashes. The harness also tests source handle closure before compilation.

The Axiom driver owns module traversal, token lowering and the byte-offset map.
The Go adapter supplies file IO, Go parsing and binding checks, native type
checking, linking and atomic output publication. It also retains the original
M1 frontend for headerless sources. Compiled programs use Go-managed storage.
An invalid dynamic index exits with status 2 and a runtime diagnostic. The
compiler rejects inputs over 1 MiB before lowering and closes source files on
both read and compile failures.

For an example of module imports, typed callbacks and escaping closures, see
`testdata/m2/201-functions-and-closures.ax`. Module imports resolve from the
entry file's directory.

The default source diagnostic format is `path:line:column: CODE: message`.
Use `AXIOM_DIAGNOSTIC_FORMAT=json` to receive one source diagnostic on stderr
with `path`, `code`, `start`, and `end`. Byte offsets are zero-based and
half-open. Operational failures retain their stage-prefixed text format.
