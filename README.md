# Axiom

This repository contains the M1 bootstrap compiler for Axiom. It accepts the
single-entry-point subset specified by the private project specification and
emits a native executable through a verified Go toolchain.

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
