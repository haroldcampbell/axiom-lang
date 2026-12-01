# Axiom

This repository contains the Axiom compiler and portable VM toolchain. M6.1A
builds versioned Axiom Binary Format (`.axb`) artifacts by default. The stock
`darwin/arm64` distribution needs no Go, Python, Apple SDK, native compiler,
assembler or linker for installation or ordinary use.

## Install and use M6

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

The installed native executable is the target-specific VM/launcher. Portable
programs and the compiler payload live in ABF version 1, declare host ABI 1,
and carry a SHA-256 checksum over their deterministic payload. The VM checks
magic, versions, size, checksum, function table and entry before execution.
Artifacts are limited to 16 MiB, 65,535 functions, 255 parameters per
function and 1,024 nested calls; source and bounded standard-library
operations retain their 1 MiB limits. A bad artifact or runtime bounds failure
returns status 2.

The native VM is a trusted seed that uses the operating-system runtime ABI; it
is not claimed to be seedlessly self-hosted. Its bootstrap build may use Go,
but the checked-in release does not invoke or discover Go. Optional Go and
Python adapters require their separately supplied runtimes and are not stock
dependencies.

Rebuild the portable compiler without an external toolchain:

```sh
compiler=$prefix/lib/axiom/compiler.axb
"$axiom" build -o /tmp/a1.axb bootstrap/compiler.ax
"$axiom" run /tmp/a1.axb -- build -o /tmp/a2.axb bootstrap/compiler.ax
cmp "$compiler" /tmp/a1.axb
cmp /tmp/a1.axb /tmp/a2.axb
```

Run the complete offline/sentinel gate with an empty artifact directory:

```sh
./scripts/verify-m61.sh "$(mktemp -d)"
```

M6.1A implements package resolution, lock/cache validation, API emission and
compatibility checking in Axiom. Every shipped `std.*` module owns its public
validation, limits, statuses, framing and diagnostics in Axiom over the
versioned primitives in `toolchain/host-abi.json`. Rebuild the active portable
closure with `./scripts/rebuild-m61.sh "$(mktemp -d)"`; the exact inputs are
listed in `toolchain/active-sources.txt`.

M6.1A does not claim complete frontend equivalence or quarantine the bootstrap
Go reference sources. Those remain the explicit M6.1B and M6.1C follow-ups;
they are not read by the stock portable rebuild.

The historical milestone sections below document the bootstrap path and prior
native backend; they are retained as provenance rather than current setup.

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
./bin/axiom build -o /tmp/returns-42 testdata/m42/files/first.ax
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

## Rebuild the compiler

From a clean checkout, with the environment above:

```sh
artifacts=$(mktemp -d)
./scripts/verify-m42.sh "$artifacts"
"$artifacts/a2" build -o "$artifacts/demo" testdata/m42/files/first.ax
"$artifacts/demo"
```

The verifier builds the Go-hosted seed with the small bridge in
`bootstrap/bridge`. The seed lowers `bootstrap/compiler.ax` and its imported
`syntax.ax` to build A1. A1 reads the same Axiom sources to build A2. It then
checks the M4.2 entry rules with all three compilers, along with installed
cases, migrated regressions and maintained examples.

The Axiom driver owns module traversal, token lowering and the byte-offset map.
The Go adapter supplies file IO, Go parsing and binding checks, native type
checking, linking and atomic output publication. The historical M1 frontend
remains in the seed implementation, while current builds require `module main`.
Compiled programs use Go-managed storage.
An invalid dynamic index exits with status 2 and a runtime diagnostic. The
compiler rejects inputs over 1 MiB before lowering and closes source files on
both read and compile failures.

For an example of module imports, typed callbacks and escaping closures, see
the historical `testdata/m41/regressions/m2/201-functions-and-closures.ax`.
The M4.2 verifier stages it with a `module main` entry while preserving the
original fixture bytes. Direct-file imports resolve from the entry directory.

The default source diagnostic format is `path:line:column: CODE: message`.
Use `AXIOM_DIAGNOSTIC_FORMAT=json` to receive one source diagnostic on stderr
with `path`, `code`, `start`, and `end`. Byte offsets are zero-based and
half-open. Operational failures retain their stage-prefixed text format.

## Install and use the M3 distribution

M3 targets native `darwin/arm64`. Install the driver into a new prefix:

```sh
prefix=$(mktemp -d)
./scripts/install.sh "$prefix"
"$prefix/bin/axiom" test testdata/m41/regressions/m3/passing
"$prefix/bin/axiom" fmt --check testdata/m41/regressions/m3/format.expected.ax
```

The executable bundles the compiler, formatter, test runner, and standard
library sources. Native builds and test compilation retain one external
dependency: `AXIOM_GO` must name the pinned private Go toolchain described
above. Formatting does not invoke Go. Run
`./scripts/verify-m3.sh "$(mktemp -d)"` for the installed acceptance suite.

`axiom test ROOT` discovers top-level nongeneric `TestName` functions with
no parameters or results in `*_test.ax` files that import `std.test`.
Cases run in module, relative-path, and name order, each in a fresh working
directory and `TMPDIR`. Exit status is 0 for success or zero tests, 1 for
test failures, and 2 for discovery, usage, or runner errors.

`axiom fmt [--check] FILE.ax ...` validates the complete input batch before
writing. Write mode atomically replaces changed files while preserving
permission bits. Check mode writes nothing and returns 1 for differences.
Invalid syntax, IO failures, and usage errors return 2.

## Resolve, build and evolve M4 packages

An M4 package is a directory with `axiom.json` and `src/`. Pass the directory
to the installed compiler to build it. A standalone source-file build selects
one explicit `module main` file.

```sh
axiom pkg resolve --repo /path/to/snapshot --cache /path/to/cache ./client
axiom build --locked --offline --cache /path/to/cache -o /tmp/client ./client
axiom api emit --view 1 ./producer > interface.json
axiom api check --baseline interface.json --digest "$trusted_digest" ./candidate
```

The schema-1 manifest declares `schema`, `package` (publisher/name), `release`
(exact three-component version), `source` (`"src"`), `dependencies` (alias to
`package`, `release`, and `api`), and `apiViews` (view label to sorted public
names). Every source file declares its directory-derived `module`. Files in
one namespace share private declarations. Use explicit `use` imports for
other namespaces and qualify a name when multiple visible declarations match.

The filesystem repository contains schema-1 `snapshot.json` and
`payloads/sha256/<hex>/` trees. Its `packages` array maps package and release
to a digest. To compute a payload digest, hash `AXIOM-PACKAGE-1\n` followed by
one record per file (`axiom.json` and regular files below `src/`). Each record
is the relative UTF-8 path, NUL, decimal byte length, LF, and exact file bytes.
Order records by relative path. Payload trees may not contain symlinks.

Resolve populates `sha256/<hex>/` under the chosen cache (default
`.axiom/cache` under the package root) and writes `axiom.lock` on success.
The lock stores the target, canonical manifest and snapshot digests, exact
package releases, views and payload digests, and dependency edges sorted by
owner and alias. JSON lockfiles and API outputs use byte-sorted object keys
and end with LF. Review and version the lock. The lock's expected digests
verify package bytes independently of the cache directory names. Use a
trusted repository when resolving a new lock. M4 does not authenticate
publishers. Locked builds keep the lock intact, require locally verified
payloads, and perform no repository reads. Reproducing a build still requires
the M3 native toolchain and the consumer source.

API labels are independent of release numbers. Preserve a supported view's
exact exported surface and put additions in a new view. Emit one interface
per release and view. Keep the published baseline and its SHA-256 digest under
independent review, then check each supported baseline view against the
candidate. The JSON report distinguishes compatible (exit 0), incompatible
(exit 1), and untrusted baselines (exit 2). Explicitly report a removed view as
a compatibility break before retiring it. The checks cover symbol presence,
kind and source signatures. Effects, ABI, behavior, layout and frozen
dependency closure are outside this check.

Run `./scripts/verify-m4.sh "$(mktemp -d)"` on Apple Silicon macOS. The verifier
uses Ruby for fixture setup and macOS `sandbox-exec` to deny networking to the
offline compiler and its subprocesses. It runs the installed distribution
against cases 401–422.

## M4.1 language ergonomics

Use `i32`, `int`, `bool`, `byte` and `text` in source. The compiler
rejects the former uppercase spellings. Package API signatures keep the M4
canonical names. The module language has `any` for values with a runtime type and
`char` for a Unicode scalar. For example, `let name [5]char = "Sammy"`
initializes exactly five scalars. A mismatched array length or an ordinary
text variable in place of the initializer literal is rejected.

Run `./scripts/verify-m41.sh "$(mktemp -d)"` to exercise the new syntax,
error spans, M4 API compatibility, entry selection and dotted namespace
formatting.

## M4.2 application entries

Every executable declares `fn main() -> i32` in `module main`. A direct build
selects the file passed on the command line, regardless of its basename. A
package build selects `src/main.ax`; reusable files keep their package-derived
module names. From a package entry, an immediate child namespace can be
imported by directory name (`use companies`) or by its canonical name
(`use crm.companies`). A dependency alias cannot shadow the short local form.

Libraries can emit and check APIs without an application entry, and test
modules retain their ordinary module names. Run
`./scripts/verify-m42.sh "$(mktemp -d)"` for cases 461–471, migrated
regressions, maintained examples, and the seed-to-A2 rebuild.

## M5 systems and interoperability

M5 adds bounded HTTP/JSON serving, crash-detecting durable records, a fixed
binary interchange schema, and explicit host adapters. Programs request an
opaque process-local capability with `authority.Request`; the host grants
scopes through `AXIOM_CAPABILITIES`. The shipped scopes are `network`,
`store`, `database`, `process`, and `host`. A missing or wrong scope is denied
inside the adapter before external work begins. This is an enforceable adapter
boundary, not a language-level effect system.

`std.http` limits request bytes, response bytes, concurrent handlers, handler
time, and shutdown drain time. `std.store` acknowledges only a synced,
checksummed temporary record that was atomically renamed and followed by a
directory sync on Darwin. `std.wire` exchanges `{ID i32, Name text, Active
bool}` through Protocol Buffers, MessagePack, or Go gob and provides bounded
32-bit length-framed stream decoding.

`std.python` runs one JSON call in a fresh interpreter; values are copied and
exceptions, timeout, invalid output and size limits remain distinct.
`std.host` demonstrates copied Go values, ordinary errors, panic containment
and cleanup. `std.sqlite` uses the system SQLite C ABI with opaque handles and
exactly-once statement/database cleanup; a program importing it must build
with `AXIOM_CGO=1`. Ordinary Axiom builds remain cgo-free.

Run the full gate on Apple Silicon macOS:

```sh
artifacts=$(mktemp -d)
./scripts/verify-m5.sh "$artifacts"
```

The gate runs M4.2 regressions and self-rebuild, adapter fault tests,
independent peers for all three wire formats, Python in both directions,
SQLite cleanup, HTTP faults, predeclared load thresholds, and all maintained
examples. See [HTTP JSON service](lang-examples/http-json-service/) and
[Wire interchange](lang-examples/wire-interchange/).

| Module | Public functions |
|---|---|
| `std.test` | `Assert(bool)`, `EqualI32(i32, i32)`, `RunExecutable(text) -> (text, i32)` |
| `std.fs` | `Open(text, bool) -> (int, bool)`, `Close(int) -> bool` |
| `std.io` | `Read(int, int) -> ([]byte, bool)`, `Write(int, []byte) -> bool` |
| `std.path` | `Join(text, text) -> text`, `WithTemp(fn(text) -> bool) -> bool` |
| `std.text` | `ValidUTF8(text) -> bool`, `ByteLen(text) -> int` |
| `std.cli` | `Args() -> []text`, `In(int) -> ([]byte, bool)`, `Out(text)`, `Err(text)`, `Exit(i32)` |
| `std.mem` | `Allocate(int) -> ([]byte, bool)` |
| `std.collections` | `Grow([]byte, int) -> ([]byte, bool)`, `Get([]byte, int) -> (byte, bool)`, `Set([]byte, int, byte) -> bool` |
| `std.authority` | `Request(text) -> (Capability, bool)` |
| `std.http` | Bounded `Serve`, cancellation-aware `Wait`, and peak-RSS metrics |
| `std.store` | Checksummed durable `Write` and `Read` |
| `std.wire` | Protobuf, MessagePack and gob record and framed-stream codecs |
| `std.sqlite` | Opaque SQLite handles, queries, cleanup, and nullable text |
| `std.python` | Bounded JSON call in a fresh Python interpreter |
| `std.host` | Go adapter with error and panic containment |

Standard imports use their last component as the alias, such as `fs` for
`use std.fs`. File reads, writes, stdin reads, allocation, and growth are
bounded to 1 MiB per operation. File handles are caller-owned and close once;
`WithTemp` closes its initial handle and removes the path after the callback.
`Grow` returns independent storage. Text length and diagnostic offsets count
bytes; call `ValidUTF8` before requiring valid encoding. Invalid handles,
indexes, limits, permissions, partial writes, and oversized operations report
failure without returning partial data.

## Language examples

Build and run Game of Life, an ASCII file filter, or Fibonacci with arguments
and stdin. Each example has a walkthrough of the Axiom features it uses.
See the [language examples](lang-examples/README.md) for setup and verification.
