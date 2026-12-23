# Axiom

Axiom is an Axiom-hosted compiler, native runner and portable toolchain. The
checked-in `darwin/arm64` `axiom` executable is the single native seed; its
verifier, VM, runtime, host boundary, AArch64 code generator and Mach-O writer
are maintained in Axiom source. Installation, use and complete native-runner
and portable-toolchain rebuilds require no Go, Python, Apple SDK, native
compiler, assembler, linker or network access.

[Release history](release.md)

## Install and use

For syntax highlighting, current-buffer formatting, and saved-source
diagnostics in VS Code, see the
[private extension installation instructions](editors/vscode/README.md).

Use `release/current/bin/axiom` for the latest activated local release.
The directory contains the runner and its matching compiler, toolchain, and
standard library. If it is absent, [rebuild and qualify the toolchain](#rebuild-the-complete-toolchain)
and [retain the result](#retain-and-switch-local-releases). The checked-in
`release/darwin-arm64` distribution supplies the bootstrap seed.
Refresh it only when the existing seed can no longer bootstrap supported
sources or when adopting a separately qualified new baseline.

```sh
axiom="$PWD/release/current/bin/axiom"
"$axiom" --version
"$axiom" init --package example.com/hello /tmp/hello
"$axiom" build -o /tmp/hello.axb /tmp/hello
"$axiom" run /tmp/hello.axb
"$axiom" test testdata/regression
"$axiom" test --run TestQuotation --json testdata/regression
"$axiom" fmt --stdout testdata/m84/compact.ax
```

Tests are ordinary Axiom functions named `TestName` in `_test.ax` files that
import `std.test`. Run `axiom test ./...` from your project to discover tests
recursively. `axiom fmt .` writes canonical formatting across a project,
and `axiom fmt --check .` lists files that need formatting.

Run `axiom --help` or `axiom COMMAND --help` for installed usage. A build
without `-o` writes `build/FILE.axb` for a source file, `build/DIR.axb` for
a named package directory, or `build/out.axb` for the current package.
On Darwin arm64, a subsequent build can replace an unchanged Axiom-owned
`.axb` immediately under the invocation's `build/` directory. Explicit
outputs outside that directory require an unused destination. For a
dependency-free local package, keep a session-owned last-good artifact
with the following command.

```sh
axiom build --watch -o app.axb .
```

The watch exits 130 on interruption, retains the last published artifact,
and removes its ownership lock.

Run the current fixture-driven toolchain suite from the source checkout
with the installed runner, compiler, and toolchain from that revision.

```sh
"$axiom" test --fixtures testdata test/toolchain
"$axiom" test --fixtures testdata --run TestM15OriginalSplitViews --json test/toolchain
```

The suite stages inputs in each test's temporary workspace and invokes
the installed CLI through `test.RunAxiom`. It includes both M15 case 1501
producer layouts and the remaining M15 cases for namespace loading and
locked dependency aliases. Select all seven M15 tests with
`--run TestM15`. Select `TestManifestPublicationRace` or
`TestCompetingArtifactPublishers` to exercise concurrent publication.

Use `--file-shard INDEX/COUNT` to partition a suite into contiguous groups of
whole test files. Each shard keeps the suite-relative test names and executes
its files in source order.

The seed uses Axiom Binary Format (ABF) 1 and host ABI 1. The current runner
accepts ABF 1 and 2. Checked integer operations and typed results use ABF 2
when their lowered operations require it. C bridge artifacts require host
ABI 2, deadline artifacts require host ABI 3, and the built-in watch
publication boundary requires host ABI 4. A runner verifies the
format, host ABI, checksum, bounds, and entry metadata before execution.
[Current host ABI inventory](toolchain/host-abi.json).

## Rebuild the native runner

```sh
native=$(mktemp -d)
./scripts/rebuild-m62.sh --native "$native"
```

This builds the native backend and runner ABFs, emits a successor runner,
and uses it to repeat the build. It requires the two successor executables
to match byte for byte. Set `AXIOM_RUNNER` and `AXIOM_BUILDER` to choose a
qualified bootstrap installation.

For a single native build, the backend can write an assembly listing to a
fresh destination. Build the two ABFs with the same toolchain, then set
`AXIOM_NATIVE_LISTING` for the native invocation.

```sh
work=$(mktemp -d)
axiom="$PWD/release/darwin-arm64/axiom"
"$axiom" build -o "$work/backend.axb" bootstrap/native.backend.ax
"$axiom" build -o "$work/runner.axb" bootstrap/native.runner.ax
AXIOM_NATIVE_LISTING="$work/runner.tsv" \
  "$axiom" run "$work/backend.axb" -- build -o "$work/runner" "$work/runner.axb"
```

Listing offsets and branch targets are relative to `__text`. Each row shows
the final instruction word, mnemonic and operands. Release qualification
runs the focused native probes and compares listings with Mach-O.

## Rebuild the complete toolchain

From the source checkout, stage the distribution and install it into a
fresh prefix. The rebuild includes the native runner, the compiler and
toolchain payloads, and the standard library from the current source tree.

```sh
work=$(mktemp -d)
./scripts/rebuild-m62.sh "$work/release/darwin-arm64"
prefix="$work/prefix"
AXIOM_RELEASE_DIR="$work/release/darwin-arm64" sh scripts/install.sh "$prefix"
axiom="$prefix/bin/axiom"
```

To rebuild just the portable payloads from an existing installation, pin
its runner digest and use its compiler to build from the installed sources.

```sh
rebuilt=$(mktemp -d)
AXIOM_RUNNER="$prefix/bin/axiom" \
AXIOM_BUILDER="$prefix/lib/axiom/compiler.axb" \
AXIOM_EXPECTED_RUNNER_SHA256="$(shasum -a 256 "$prefix/bin/axiom" | cut -d' ' -f1)" \
  "$prefix/share/axiom/scripts/rebuild-m61.sh" "$rebuilt"
```

Each rebuilt tree contains the compiler and toolchain payloads, all declared
Axiom/data sources, standard-library sources, provenance and checksums.
`toolchain/active-sources.txt` is the complete input closure.

## Release folders

| Path | Tracked | Role |
|---|---|---|
| `release/darwin-arm64` | yes | The bootstrap seed. A fresh clone builds the toolchain from it. |
| `release/versions/<id>` | no | Retained local releases. |
| `release/current` | no | Link to the active local release. Point `AXIOM_PATH` or `PATH` here. |

## Retain and switch local releases

After a major milestone or batch passes qualification, save its staged
distribution under a new ID. `retain` also activates it, so
`release/current` always names the newest release. Run from the source
checkout:

```sh
id=batch-5-d4650ca
sh scripts/local-release.sh retain "$id" "$work/release/darwin-arm64"
./release/current/bin/axiom --version
```

Use the ID and staging directory of the batch you qualified. Pass an
accepted private VSIX as the optional last argument to `retain` to store it
under the version's `share/axiom/editors/` directory. The helper verifies
the distribution checksums and runs a native self-test and a build/run
smoke check before retaining the install. Activation verifies the retained
files and smoke-tests the runner before switching `current`.

List installed versions with `ls release/versions`. To run an earlier
release directly, use `release/versions/<id>/bin/axiom`. To switch the
default back, run `sh scripts/local-release.sh activate <id>`.

### Refresh the bootstrap seed

Refresh the tracked seed when it can no longer build the current sources,
or to adopt a new qualified baseline. A change of artifact format doesn't
need a refresh: `axiom qualify release` builds generation 1 with a stage-0
compiler and linker made by the seed, so the seed's runner only runs
artifacts in its own format. Use the distribution that
`axiom qualify release` staged in its evidence:

```sh
sh scripts/local-release.sh seed "$release_evidence/checkout/release/darwin-arm64"
```

The helper checks the distribution's checksums and its runner against
`toolchain/stage0.json`, then runs a native self-test and a build/run
smoke check. It then replaces `release/darwin-arm64` and copies the matching
`toolchain/stage0.json`. Commit both, then prove that a forced-clean
`axiom qualify release --seed release/darwin-arm64 --no-cache` passes.
Run `./release/current/bin/axiom --version` for the active release ID and
build fingerprint. The fingerprint identifies the exact runner, compiler
and toolchain bytes. Standalone runners report their own digest.

For a short command with a version-enabled runner, add the active
installation to `PATH` from `axiom-lang`:

```sh
export PATH="$PWD/release/current/bin:$PATH"
axiom --version
```

Git ignores the versioned installations and the `current` link. They
live in this checkout, so keep a copy outside it if you need to preserve
them across machines or after removing the checkout.

## Verify and package

Qualify a candidate from the current source by rebuilding the runner and
portable toolchain, comparing the successive generations, and running the
fixture suites on a fresh installation. Retain and activate the qualified
distribution using the commands above. [Complete toolchain rebuild](#rebuild-the-complete-toolchain)
· [Local release retention](#retain-and-switch-local-releases).

The stock archive uses its matching source revision for reproducibility
checks. [Stock verification replay](release.md#replay-the-m18-stock-verification).

The qualification graph can build from a bootstrap seed before running the M18
release gate. `qualify` starts processes; the checked-in `axiom.json`
grants it `process.exec`:

```json
{"qualify": {"capabilities": ["process.exec"]}}
```

`axiom qualify` reads this from `--root` (or the current directory) only
when `AXIOM_CAPABILITIES` is unset, and honors only `process.exec`. Use a new evidence directory for each invocation and share the
cache between a baseline and its repairs.

```sh
seed="$PWD/release/darwin-arm64"
cache=$(mktemp -d)
baseline=$(mktemp -d)
repair=$(mktemp -d)
release_evidence=$(mktemp -d)
axiom qualify plan
axiom qualify build \
  --root "$PWD" --seed "$seed" --evidence "$baseline" --cache "$cache"
# After a toolchain-only change, read build-report.json for native and compiler hits.
axiom qualify build \
  --root "$PWD" --seed "$seed" --evidence "$repair" --cache "$cache"
axiom qualify release \
  --root "$PWD" --seed "$seed" --evidence "$release_evidence" --cache "$cache" --no-cache
```

For a focused bootstrap check, pass `--through STAGE` to `qualify build` to
run that stage and its prerequisites. For a same-generation resume, pass
`--resume PRIOR_BUILD_EVIDENCE` with a new evidence directory and the original
cache. A build retains the plan, source inventory, per-stage hashes, stdout,
stderr, and traces. Its distribution is under `artifacts/distribution`.
To run only the M18 gate on an existing installation, pass
`--distribution INSTALL_DIR` instead of `--seed`. The installed files must
match the candidate extracted by the verifier. To supply an existing archive,
also pass `--archive ABSOLUTE_FILE --sha256 EXPECTED_HASH`. Add
`--handoff-only` to check the archive digest, installation and source closure.
The handoff-only check records `qualification=not-run`. The full release gate
still runs the independent self-host and regression checks.

## Measure and reuse compiler analysis

Set `AXIOM_COMPILER_TRACE` to a fresh output path to record the resolved
import graph, per-unit analysis decisions, counts and phase milliseconds as
JSON lines. The trace uses exclusive publication. Choose a new path for each
invocation.

```sh
work=$(mktemp -d)
AXIOM_COMPILER_TRACE="$work/first.jsonl" AXIOM_COMPILER_CACHE="$work/cache" \
  "$axiom" build -o "$work/first.axb" testdata/m63/636-incremental/base/main.ax
AXIOM_COMPILER_TRACE="$work/repeat.jsonl" AXIOM_COMPILER_CACHE="$work/cache" \
  "$axiom" build -o "$work/repeat.axb" testdata/m63/636-incremental/base/main.ax
cmp "$work/first.axb" "$work/repeat.axb"
tail -1 "$work/repeat.jsonl"
```

The trace fields `body_parses` and `body_parse_ms` count and time entries into
the shared function-body parser, including function literals. A build keeps
one cache entry, the program's artifact. An unchanged program is copied from
the cache without checking or emitting it (`body_parses` is 0); any edit
compiles the whole program again, because units share the artifact's tables.
`axiom check` keeps one entry a unit instead: after a private body edit only
that unit is checked, and a changed declaration also checks the units that
import it. Macro graphs always use full analysis. Keep the cache in a local
directory you control. Missing, stale and unreadable entries fall back to
compiling from source.

Run the edit matrix with `"$axiom" test --fixtures testdata --run TestM63 test/toolchain`.
On Apple Silicon macOS, `bash scripts/benchmark-m63.sh TOOLCHAIN_CHECKOUT
EMPTY_EVIDENCE_DIR REVISION WORKLOAD_CHECKOUT` records five samples per
command against the same workload checkout for baseline and candidate.
`sh scripts/compare-m63.sh BASELINE_EVIDENCE CANDIDATE_EVIDENCE` compares
median wall time and peak resident memory against the milestone budgets.

## Use another package

In the importing file, name the package and its modules.

```axiom
from html_views use template
from auth use { auth, web.tokens }
```

A library made with `axiom init --lib` has no `main.ax`. Its source is next to
`axiom.json`, and its root module is named after the package.

`axiom build` names the nearby package if `axiom.json` doesn't list it yet.
Add it, or name a folder yourself.

```sh
axiom pkg fix
axiom pkg add html_views ../html-views
```

## Edit a package manifest

Run these commands from a package root or add `--workspace ROOT`.

```sh
axiom pkg manifest show
axiom pkg manifest validate
axiom pkg manifest set --release 2.0.1 --dry-run
axiom pkg manifest dependency set answer --release 2.0.0
axiom pkg manifest view create 2 --export answer.Answer --export answer.Double --export answer.Value
```

`axiom init` creates the initial manifest. Use `pkg manifest` to change
metadata, dependency requests, extension values, and API views. Add
`--format json` to read or capture a machine-readable edit result. Use
`axiom pkg resolve` separately to update the lock after changing a request.
Before publishing a changed view, compare it with the reviewed interface
using `axiom api check --baseline FILE --digest SHA256 ROOT`.

## Inspect and compare package semantics

Add `--show functions`, `--show modules`, or `--show symbols` to see a source
inventory with file paths and inclusive line ranges. Use `--detail simple`
for a terse inventory. Both file and workspace inspection support `--format
pretty` for indented JSON and `--format pretty-colored` for ANSI colors.

```sh
"$axiom" inspect lang-examples/capitalize-file/main.ax --format pretty
"$axiom" inspect lang-examples/capitalize-file/main.ax --show functions --format pretty
"$axiom" inspect --workspace testdata/m9/base --show symbols --detail simple --format pretty-colored
```

`axiom inspect --workspace PACKAGE --format json` emits a deterministic,
read-only snapshot of a dependency-free package. The report includes ordinary
top-level functions, canonical signatures, direct call bindings, diagnostics,
coverage, source digests and versioned token and checked-body fingerprints.
Source errors return status 1 while preserving any facts the compiler could
establish; invalid input or unsupported package shapes return status 2.

The semantic commands consume snapshots instead of modifying source:

```sh
"$axiom" inspect --workspace before --format json > before.json
"$axiom" inspect --workspace after --format json > after.json
"$axiom" semantic identity --before before.json --after after.json \
  --sidecar reviewed-identity.json > identity.json
"$axiom" semantic diff --before before.json --after after.json \
  --mapping identity.json --api-report api-check.json > changes.json
```

Identity continuity is explicit: a reviewed sidecar can record renames, moves
and copies, and is rejected when its snapshot IDs or endpoints are stale.
Structural similarity alone never transfers an identity. Semantic diff keeps
implementation classification, direct-caller impact and API compatibility as
separate fields. Unsupported checked bodies and incomplete reference coverage
are reported as unknown rather than inferred.

To pin one declaration, emit a freeze baseline from a trusted snapshot and
store its SHA-256 digest independently:

```sh
key='["example.axiom/quote","quote","function","Quote"]'
"$axiom" semantic freeze emit --snapshot before.json --key "$key" > freeze.json
digest=$(shasum -a 256 freeze.json | cut -d' ' -f1)
"$axiom" semantic freeze check --candidate after.json \
  --baseline freeze.json --digest "$digest" --api-report api-check.json
```

A freeze covers only the selected declaration's normalized signature and
checked body. It does not cover callees, runtime behavior, effects, ABI,
layout, performance or the dependency closure. Missing, stale or digest-
mismatched baselines are trust failures and do not perform a comparison.

The fixture suite covers M9–M12. To focus one of those milestones, use
`"$axiom" test --fixtures testdata --run TestM12 test/toolchain` with the
appropriate name prefix.

## Verify map lookup presence

A two-target map lookup produces the stored value followed by a boolean
presence flag. The compiler emits the existing portable `comma-ok` index
operation, so the artifact runs on the M6.4 native seed. Run the focused
syntax, diagnostic and evaluation-order checks with the installed runner.

```sh
"$axiom" test --fixtures testdata --run TestM67 test/toolchain
"$axiom" test --fixtures . --run TestM64PortableCompatibility test/examples
```
