# Axiom

Axiom is an Axiom-hosted compiler and portable toolchain. The checked-in
`darwin/arm64` `axiom` executable is the single native stage-0 trust anchor;
the active parser, resolver, checker, diagnostics, backend, compiler driver,
commands, package/API tooling and standard-library policy are Axiom source.
Installation, use and complete portable-toolchain rebuilds require no Go,
Python, Apple SDK, native compiler, assembler, linker or network access.

## Install and use

```sh
prefix=$(mktemp -d)
./scripts/install.sh "$prefix"
axiom=$prefix/bin/axiom
"$axiom" init --package example.com/hello /tmp/hello
"$axiom" build -o /tmp/hello.axb /tmp/hello
"$axiom" run /tmp/hello.axb
"$axiom" test testdata/m41/regressions/m3/passing
"$axiom" fmt --check testdata/m41/regressions/m3/format.expected.ax
```

Portable programs and compiler/toolchain payloads use Axiom Binary Format
version 1 and host ABI version 1. The runner verifies format, checksum, bounds
and entry metadata before execution. The remaining native boundary is ABF
loading and verification, VM execution, bounded memory, process entry,
portable-payload dispatch and the primitive operations declared by
`toolchain/host-abi.json`.

## Rebuild the complete toolchain

From the source checkout:

```sh
t1=$(mktemp -d)
t2=$(mktemp -d)
rmdir "$t1" "$t2"
./scripts/rebuild-m61.sh "$t1"
AXIOM_RUNNER="$PWD/release/darwin-arm64/axiom" \
AXIOM_BUILDER="$t1/compiler.axb" \
  "$t1/scripts/rebuild-m61.sh" "$t2"
diff -ru "$t1" "$t2"
```

From an installation:

```sh
rebuilt=$(mktemp -d)
rmdir "$rebuilt"
AXIOM_RUNNER="$prefix/bin/axiom" \
AXIOM_BUILDER="$prefix/lib/axiom/compiler.axb" \
  "$prefix/share/axiom/scripts/rebuild-m61.sh" "$rebuilt"
```

Each rebuilt tree contains the compiler and toolchain payloads, all declared
Axiom/data sources, standard-library sources, provenance and checksums.
`toolchain/active-sources.txt` is the complete input closure.

## Verify and package

```sh
./scripts/test.sh
./scripts/package-m61.sh /tmp/axiom-m61c-darwin-arm64.tar.gz
```

The M6.1 verifier poisons external toolchains, rebuilds T0→T1→T2 in renamed
roots, reruns cases 101–624 with Git and bootstrap history unavailable, checks
maintained examples, installs into an empty prefix and rebuilds from the stock
archive.

Superseded Go bootstrap implementation and its old Go-dependent verification
scripts are retained only in `historical/go-bootstrap/` as inactive
provenance. The three Go programs under `testdata/m5/` are external
interoperability peers, not compiler or runner dependencies. M6.2 is the
separate milestone that replaces the Go-origin stage-0 runner itself.
