# Axiom release history

This history records changes between qualified releases. Run `axiom --version`
to identify the installed release ID, target, and build fingerprint.
See [Install and use](README.md#install-and-use) for the current setup.

## M70 · Records are values

- **Breaking change: rebuild everything.** Assignment, returns, captures
  and collection stores copy inline records and arrays. `var b = a` gives
  `b` its own record; updating `b` leaves `a` alone. Slice and map storage
  stays shared. Generation 6 adds the checked record copy instruction to
  ABF v3, and the runner refuses generation 5 artifacts.
- Plain record parameters are read-only. A writer declares `c mut Counter`
  and is called with `bump(mut c)`; it changes its caller directly. Forward
  the grant explicitly.
- The checker rejects writes to immutable records and recursive inline
  record layouts. Break a cycle with a slice or map, for example
  `Children[] Node`.

| Previous code | Migration |
| --- | --- |
| `fn bump(c Counter)` changes a field | Declare `c mut Counter` and call `bump(mut c)`. |
| `let c = Counter{}` then `c.N ++` | Use `var c` for a writable local. |
| `var b = a` to update `a` | Write to `a` directly or grant `mut a` to a writer. |
| `var item = rows[i]` to change the element | Update `rows[i].N` or pass `mut rows[i]`. |
| `type Node struct { Child Node }` | Use `Children[] Node` or a map. |

- Fixed before release: four compiler and toolchain sites still updated a
  local copy of a record where they meant the original. The visible one
  was a `return` from a `catch` arm, which popped the caller's handler, so
  the caller's next `throw` went uncaught.
- The compiler's own self-build is slower: 1.64 s against 0.85 s for the
  same build on M73, with 159 MB peak memory. Recovering compiler time is
  deferred.

## M73 S03–S04 · Trace roots in source

- **Breaking configuration change.** Remove `roots` from
  `AXIOM_SCOPE_TRACE_CONFIG` JSON. Mark each function or annotation group
  with `@trace_root` and rebuild. A legacy key fails before entry. With no
  marked functions, the report has `"traceRootCount":0` and empty events.
- `axiom inspect` displays marked functions. `axiom check --scope-report`
  includes them by default. Use `--scope-root` to select report entries.
- **Migrating from before M73 S02.** Replace text in authority calls and
  `@requires` with `trace.SystemScope` members or members of an enum
  extending `authority.Scope`. Launch grants and scope policies still use
  text. Check `schemaVersion` before decoding schema 3. A selected check
  emits `authorization.check` with its public outcome and path.

## M73 S02 · Typed application scopes

- Authority calls and `@requires` now take scope members instead of text.
  Use a `trace.SystemScope` member or a member of your own enum extending
  `authority.Scope`. Launch grants stay text.
- `trace.Observe` selections accept 1–16 distinct scopes. A selected
  request, check or entry requirement emits one authorization result with
  the scope, operation, outcome and call path.
- Trace schema 3 adds `authorization.check`. Readers must check the
  version before decoding a report. JSON trace roots move to source in
  M73 S03.

## M70 S02a · Record writer migration

- Record writers in the compiler and standard library now declare `mut`.
- The opt-in `check --records-audit` skips writes that already have an
  explicit grant.
- Assigning a record to a second name still shares changes between the
  two bindings. Value copies follow in a later M70 slice.

## M73 S01 · Extensible text enums

- An empty text enum declares an open base: `type Scope enum<text> {}`.
  Extensions use `enum<Base>`, as in
  `type Reports enum<Scope> { Read: "reports.read" }`.
- Each member needs a distinct nonempty text value across the build for
  its base; the compiler names both owners of a duplicate, across modules
  and packages.
- Members widen to the base, and a switch on the base needs `default`.
  Use `std.enums.Value` to get the text. Parse a specific extension with
  `std.enums.TryParse`.
- `axiom fmt` and the VS Code extension (0.8.0) support `enum<Base>`.
  Scope-typed authority APIs follow in M73 S02.

## M70 · Explicit updates to record arguments

- A record parameter may be written `counter mut Counter`. Call with
  `mut counter` on a writable binding, field or element. A call rejects
  overlapping record grants. Function types, exported signatures and
  semantic snapshots preserve the permission.
- `axiom check --records-audit FILE` reports writes through ordinary
  parameters, field updates through immutable bindings, possible sharing
  dependencies and recursive fields as JSON advice on stderr. Findings
  keep a successful check successful.
- This release adds the syntax and the audit only. Ordinary record
  writes, assignments and calls behave as before. Use the new spelling
  when migrating a record writer and forward the permission explicitly
  through its callers; M70's later slices make records values and
  migrate the standard library.

## M66 · Scope event handlers

- New `std.trace`: `Observe`, `Selection`, `Event`, `Report` and
  `SystemScope`. `trace.Observe(selection, handler, body)` runs `body` and
  hands `handler` an event each time a selected adapter is attempted and
  when it finishes. Inside a protected call, events wait until it returns;
  a handler that throws stops only itself. The compiler checks a handler's
  effects where `Observe` is called.
- The runner gains `raw.TraceBegin` and `raw.TraceEnd`, delivers events
  from its existing slot-32 hooks, and adds a `heap: trace-hook-calls` line
  to `AXIOM_VM_HEAP` reports.
- The scope gate lists only the calls on an AX106 path, and under an
  executable policy it rejects unresolved function values passed to
  standard-library functions (`unresolvedCallback`).
- No syntax change and no ABF generation change. Not yet: vetoing, region
  events, roots chosen in source, native hooks (M57), other platforms.

## M69 · Visible `append` growth

- `append` is accepted only where its result replaces the slice it grows:
  `xs = append(xs, …)` (the same name, field or map entry), or
  `return append(xs, …)` where `xs` is a local or a `mut` parameter.
  Other placements, such as `let next = append(base, 7)`, are AX102 and
  suggest a literal instead: `[]i32{base..., 7}`.
- Source-breaking, with no runtime change: the same programs build the
  same artifacts.
- Fixes the scope gate receiving the scope-policy file's path as an
  allowed scope in builds that use a cache directory.
- `std.wire`'s encoder changed form; the `wire-interchange` compatibility
  digest is updated.

## M67 · Read-only slice parameters

- Plain slice parameters such as `values []i32` provide read access.
  To update the caller's slice, declare `values mut []i32` and call
  the function with `mut values`. A writable callback retains that
  permission in its type, such as `fn(mut []i32)`.
- Read-only permissions follow aliases and nested collection access.
  To return an independently writable slice, copy its elements first.
  Slicing a collection of references copies its outer slots and keeps
  the referenced elements shared.
- Migrate source packages and their callers together. The destination
  of `collections.CopyBytes`, the slice in `collections.FillBytes`, and
  the slice in `collections.Set` now take an explicit write grant.
- Regenerate old API baselines with `axiom api emit --view VIEW ROOT`
  and pass the new baseline and its digest to `axiom api check`. Either
  direction of a public slice-parameter mode change is API-incompatible.
- Permissions are checked before lowering. Slice parameter passage uses
  the same VM calling convention and storage as before.
- The bootstrap sources now use `mut`, so this release is built from the
  `m67-syntax-d7af2ec` seed, and the checked-in seed is refreshed.

## M68 · Scope gate checks passed callbacks

- A function passed by name, as in `collections.ForEach(values, save)`,
  now counts as called by the function that passes it. Earlier releases
  didn't check callbacks given to standard-library functions or to
  functions in another file, so a group that rejects a scope could still
  reach it through one.
- A build that relied on that gap now fails with AX106. The call chain
  names the passing function, for example
  `main.Audited -> stdlib.collections.ForEach -> main.record -> stdlib.fs.Append`.
  No program in the repository relied on it, and every existing scope
  diagnostic is unchanged.

## M67 · Slice write grant syntax

- A function can mark a slice parameter it writes to with `mut`:
  `fn write(values mut []i32)`. A caller passes the argument with `mut`
  too: `write(mut values)`. A function type carries the mark, as in
  `fn(mut []i32)`, and the checker compares it exactly, so a function
  that writes can't stand in for one that only reads, or the reverse.
- Leaving out `mut` where the parameter has it, or adding it where the
  parameter doesn't, is a check error that says which to do. `mut` is
  allowed only on a nonvariadic slice parameter of a function; anywhere
  else (a return type, a variable, a record field, a macro argument or a
  spread) it is rejected.
- This release adds the syntax only. A plain slice parameter can still be
  written to; M67's later slices make plain slice parameters read-only and
  migrate the standard library.
- `axiom fmt` formats `mut` as a word, and the VS Code extension (0.7.0)
  highlights it.

## Idea 59 · Stage-0 qualification

- `axiom qualify release` builds generation 1 with a stage-0 compiler and
  linker: the seed's runner runs the seed compiler to build the new
  compiler, which then builds generation 1. A change to the artifact format
  is now qualified straight from the existing seed, with no bridge release
  and no seed refresh.
- `axiom qualify plan` shows the two new stages, `compiler-g0` and
  `linker-g0`. Each release does one more compile, a few seconds.
- No change to the language, the runner or the artifact format.

## M64 · Adapter tracing

- The opt-in runtime scope trace (`AXIOM_SCOPE_TRACE_CONFIG`) now covers
  every standard-library adapter the compiler classifies, not only
  `store.Read`. `scopes` accepts any of `store`, `network`, `filesystem`,
  `database`, `process`, `process.exec`, `host` and `crypto.random`.
- Each classified call records an `operation.attempt` and an
  `operation.result` (`completed`, `denied` or `error`, with a public
  status where the adapter has one). Nested adapters are recorded
  separately, and `std.http.Fetch` records both `network` and
  `process.exec`. No argument, path, URL, payload or returned value enters
  the trace. The trace schema is now version 2.
- The compiler owns the adapter inventory and writes it to a new section
  of the artifact, so ABF v3 moves to generation 5. `axiom inspect` lists
  it. A generation 5 runner rejects generation 4 artifacts with the usual
  rebuild message, so rebuild existing artifacts.
- No new syntax, authority or effect. With tracing off, calls do no extra
  work. Native trace hooks and other platforms come later.

## M65 · Variadics and spread

- A final parameter written `values ...T` accepts zero or more `T` values.
  Inside the function it is a `[]T`. Function types spell it
  `fn(...T) -> R`, a different type from `fn([]T) -> R`.
- `xs...` passes every element of an array or slice `xs` as variadic
  arguments, and adds them to a slice or array literal or to `append`'s
  elements. Any number of spreads can appear in any position, with exact
  element types. A fixed-array literal spreads only fixed arrays.
- A call or literal with spreads always builds new, non-`nil` storage, in
  order, reading each spread once. Fixed-array elements are copied; slices,
  maps and records inside stay shared. No new instruction and no ABF change.
- `axiom fmt`, `axiom api emit` and `check` (`...I32`), `inspect
  --workspace`, `axiom cost` (slice and array literals and spreads are
  priced) and `@complexity` (a slice spread counts as a loop) understand the
  new forms. The VS Code grammar highlights `...`.

## M38 S03 · Unresolved value names

- `axiom check` and `axiom build` report `AX102: unresolved name NAME` at
  an unknown value name, including in interpolation and on the left of an
  assignment. Both exit 1 and the rejected build publishes no artifact.
- For a qualified value name, the diagnostic identifies the first unresolved
  component. Existing missing-call, standard-library member, and macro
  template diagnostics keep their wording.

## M63 · Integer bit patterns

- New pure-Axiom `std.bits` converts `i32` and `i64` values to and from fixed
  big- or little-endian byte arrays while preserving the exact
  two's-complement pattern.
- `UnsignedI32` returns the pattern as `0..4294967295` in an `i64`;
  `FromUnsignedI32` returns `(0, false)` outside that range.
- `OnesI32`/`OnesI64`, `LeadingZerosI32`/`LeadingZerosI64`, and
  `TrailingZerosI32`/`TrailingZerosI64` count within the fixed width. Both
  zero counts return the full width for zero.
- The module needs no capability and adds no source syntax. Number formatting
  stays in `std.text` (`${value:08x}` since M62); M63 adds no `Hex*`,
  `Format*`, wrapping, checked, or saturating function.

## M62 · Formatted interpolation

- A placeholder in `$"..."` may end with `:spec`:
  `[[fill]align][+][#][0][width][.precision][type]`, with `x X o b c`
  types and `{name}` for a width or precision from an `int` or `i32`
  binding. The spec starts at the first `:` outside brackets and literals.
  Mistakes are `AX102` at the spec: an empty spec, misordered parts, an
  unknown type, a width or precision above 255, a `-` or space sign, a bare
  `#`, `0` with fill or align, precision on a number, a spec on `any` or an
  enum, and a `{name}` that isn't an `int` or `i32` binding.
- A formatted placeholder lowers to a call into `std.text`, which the
  compiler loads even if the file doesn't import it. Programs without a
  spec build to the same bytes as before.
- Placeholders accept `i64`, `byte` (printed as a number) and `text.Cell`.
- `std.text` adds `Base`, `ParseIntStatus`, `Align`, `Style`, `Spec`,
  `Cell`, `FormatIntBase`, `FormatI64Base`, `ParseIntBase`,
  `ParseIntLiteral`, `ScalarCount`, `PadLeft`, `PadRight`, `PadCenter`,
  `FormatNumber`, `FormatText`, `FormatCell` and `FormatBool`. None stops
  the program; widths are clamped to 0 through 255.
- The `$`-prefix build advice also fires for `"${x:08x}"`.
- VS Code extension 0.5.0 highlights placeholders, format specs and
  `0x`/`0o`/`0b`/`_` literals.

## M34 S06 · A try needs catch or finally

- `try { ... }` with no `catch` or `finally` is now
  `AX101: try requires catch or finally` at the `try`, from both
  `axiom check` and `axiom build`. It used to pass `check` and then fail
  `build` with `abf3: unsupported name try`.
- `try` stays an ordinary name. When a record named `try` is in scope,
  `try{...}` and `try {...}` are record literals as before.

## M61 · Library packages and grouped imports

- A library's root module is named after the package: `example.com/auth`
  declares `module auth` in the files next to `axiom.json`. `axiom build` on a
  library checks it, prints `checked PACKAGE: library, no artifact written`,
  and writes nothing. `axiom init --lib` makes one.
- `source` in `axiom.json` is optional and is `.` or `src`. Without it the
  source is next to `axiom.json`. New `test` and `build` keys name folders that
  are not part of the package. Folders whose names start with `.` and folders
  with their own `axiom.json` are skipped. `axiom pkg manifest set` takes
  `--source`, `--test` and `--build`, and `axiom pkg manifest unset` removes one.
- Imports from a dependency are `from KEY use MODULE` or
  `from KEY use { A, B as C }`. A second `from KEY` in a file is advice,
  `advice.repeated-from`, and `axiom fmt` merges them. `axiom fmt --width N`
  sets the line width, 100 by default. `axiom check` prints advice and takes
  `--hints on|off`. A watch prints an advice once per change to its file.
- `axiom check FILE` checks a file in a package with the package's
  dependencies.
- VS Code extension 0.4.0 completes and highlights the new imports.
- Upgrade note: `use MODULE from KEY` is an error. Write
  `from KEY use MODULE`; the error gives the line. A manifest without
  `source` whose files are in `src/` needs `"source": "src"`.

## M60 · Record type identity

- Two records with the same name in different modules are different types.
  Passing one where the other is wanted is now
  `AX102: cannot use a.Item as b.Item argument`. It used to compile, and could
  crash the program.
- The compiler checks each value in a record, slice, array or map literal and
  in `append`. `P{Name: 5}` for a text field used to compile and crash. An
  unknown field name and too many values are errors too.
- Two packages can both declare the same record in modules of the same name.
- Upgrade note: a program with one of these mistakes stops compiling. The error
  points at the value and names the type it needs.

## M59 S07 · Export a module

- An API view can export every public declaration of a module with one entry,
  `"template.*"`. `axiom api emit` still prints each declaration, and
  `axiom api check` reports one that was added. Quote it in a shell:
  `axiom pkg manifest view create 1 --export 'template.*'`.
- A program can have 1,048,576 tokens in all files together. The limit for one
  file is still 262,144.
- Releases before this one can't read a package that uses `MODULE.*`.

## M59 S06 · Correct package names

- `axiom pkg fix` writes `_` for `-` in the package names in `axiom.json`, for
  the package itself and for the released packages it requests. It prints each
  change and leaves every other byte alone. Other commands that reject such a
  name now say to run it.

## M59 · Source dependencies and explicit imports

- `use MODULE from KEY` imports a module of the dependency KEY in
  `axiom.json`. `use MODULE as NAME` gives a module a local name. The package
  name no longer has to match a module name.
- A dependency can be a folder: `"html_views": { "path": "../html-views" }`.
  Each build reads its current source, with no repository or lockfile.
  `--locked` refuses such a build.
- An import from an undeclared package is an error that names the nearby
  match. `axiom pkg fix` adds it, `axiom pkg add KEY PATH` adds a chosen one
  and `axiom pkg find` lists what is nearby. A build never edits `axiom.json`.
- `axiom check ROOT` checks every module of a package with its dependencies.
  `axiom fmt` formats files that import a dependency.
- `_` is valid in a package name, and a folder `src/html-views/` holds
  `module html_views`.
- A module that an API view exports must exist. `axiom pkg manifest validate`
  now rejects a package whose source tree a build would reject.
- Packages in one build can have modules with the same name. Two of them can't
  both declare the same record in such a module.
- Private VS Code extension 0.3.0 completes imports, adds dependencies and
  checks whole packages. It also restores standard-library completion, which
  stopped working when library modules became `stdlib.NAME`.
- Upgrade note: change `use KEY` for a dependency to `use MODULE from KEY`. The
  error prints the exact line.
- Upgrade note: change `-` to `_` in the name part of a package identity, in
  `axiom.json` and in the manifests that request it, then run
  `axiom pkg resolve`. A publisher such as `my-team.dev` keeps its hyphen.

## M55 · Portable bytecode and register VM

- Programs compile to ABF v3, a compact register bytecode, and run on a
  virtual machine in the runner. The tree walker and its JSON artifact
  format are gone. A 1,000,000-iteration loop takes 0.02 s (was 7.8 s),
  building the toolchain 1.1 s (83 s), and a forced-clean release 26 s
  (4 min 23 s).
- The runner uses no Foundation or Objective-C. `native.sys` is the only
  module that calls the operating system, and `docs/porting.md` says what a
  port to another platform supplies.
- `int` is a full 64-bit integer. Memory is managed by a tracing collector,
  which also frees cycles. Calls nest 200,000 deep.
- Integer literals are written in decimal, `0x`, `0o` or `0b`, with `_`
  between digits. They take their type from their context, and constant
  expressions are folded in it.
- Arrays are values: every store copies one, with the arrays nested in it.
  An array literal has exactly N elements, and a `let` array or an array
  parameter cannot be written through.
- `byte` arithmetic and `byte(n)` stop with `byte overflow` outside 0-255,
  as `i32` and `i64` do for their ranges.
- `any` values keep their type: conversions out of `any` are checked.
- `axiom inspect FILE.axb` prints an artifact's instructions.
- Canonical JSON orders names by byte and writes numbers exactly. JSON input
  must follow RFC 8259, with at most 128 levels.
- Upgrade note: rebuild every `.axb`. This runner loads only format 3.
- Upgrade note: a leading zero (`0755`) is refused; write `0o755` or `755`.
  `byte(n)` no longer wraps; write `byte(n & 255)` for the low 8 bits. A
  function that changes its copy of an array parameter declares
  `var local = values`.
- Upgrade note: `~` at the start of a path is no longer expanded, and
  `raw.JSONInt` and `raw.JSONBool` accept only an integer and a boolean.

## M54 · Fast release qualification

- `toolchain/qualification.yml` is recipe version 3 (70 lines, was 749). It
  declares the bootstrap products and a fixed-point depth; `axiom qualify`
  derives the stages. Version 2 recipes are rejected.
- A release proves the fixed point once: the seed builds generation 1, which
  builds generation 2, and the two must be byte-identical. The verifier no
  longer rebuilds runner, compiler or toolchain generations. The receipt
  records `fixedPoint` digests and stage keys and a cached `seedCheck`.
- The verifier runs the regression suite one test file per lane, in
  `min(cores - 2, 8)` lanes, with timing-sensitive files in one chain.
  `axiom test --file PATH` selects test files.
- `axiom qualify change` runs the change tier, and `qualify release --resume`
  reuses the passing work of an earlier release with the same inputs.
  `qualify release` refuses a git root with untracked or ignored files.
- Owned child processes start with SIGINT and SIGQUIT at their defaults and
  inherit only standard input, output and error.
- M47 conformance fixtures moved to `testdata/m47/qualification-cases.yml`;
  cases 4703 and 4704 and `scripts/bootstrap-m46-bridge.sh` were removed.
- Upgrade note: release from a `git archive` export, and convert a private
  version 2 recipe by declaring `bootstrap.products` and `bootstrap.fixedPoint`.

## M53 · Self-hosting seed and release paths

- `release/darwin-arm64` is refreshed and builds the current source; a
  forced-clean `axiom qualify release --seed release/darwin-arm64` passes.
  `sh scripts/local-release.sh seed DIST` refreshes it from a qualified
  distribution after checksum, runner-digest and smoke checks.
- `local-release.sh retain` also activates the release, so `release/current`
  always names the newest retained release.
- `axiom qualify` grants itself `process.exec` from the checkout's
  `axiom.json` (`{"qualify": {"capabilities": ["process.exec"]}}`) when
  `AXIOM_CAPABILITIES` is unset.
- `axiom build PACKAGE_DIR` compiles packages in place from a canonical
  absolute root. Diagnostics name the package's own files.
- Upgrade note: package diagnostics print absolute paths, and
  `AXIOM_CAPABILITIES=process.exec` is no longer needed for `qualify` in this
  checkout.

## M50 · Incremental compiler artifacts

- Opt-in `AXIOM_COMPILER_CACHE` reuse stores integrity-checked checked
  summaries and deterministic lowered fragments for direct, package, test,
  compiler, and toolchain compilation routes.
- Interface and context keys cover transitive visible declarations, package
  views, scope and build options, standard-library sources, target and
  compiler identity. Unsupported graphs take an explicit full-work fallback.
- `AXIOM_COMPILER_TRACE` reports unit dispositions and avoided work. Unsetting
  `AXIOM_COMPILER_CACHE` and `AXIOM_COMPILER_BUNDLE` is the complete compiler
  reuse bypass used by forced-clean qualification.
- The precomputed standard-library bundle and all M51 throughput experiments
  were measured and deferred; neither changes the shipped distribution.

## M52 · Local YAML build runner

- Use `axiom pipeline plan` and `axiom pipeline run` to validate and run
  version-1 recipes with explicitly bound local tools.
- Checkout qualification loads `toolchain/qualification.yml` at invocation
  time. Edit the build graph, focused tests, or conformance scenarios without
  rebuilding an installed toolchain. A fresh checkout can build with a
  compatible `axiom` on PATH.
- Qualification still records stage dispositions, exact artifact and archive
  equivalence, installed regressions, and elapsed time.
- The version-2 recipe exposes named `products` and `reference` targets.
  `qualify build --target` freezes their declared inputs from explicit
  `--fixture-root NAME=/absolute/path` bindings while preserving unrelated
  build-stage reuse.

## M48 · Milestone evidence audit

- `axiom verify milestones` inventories milestone evidence and can check a
  completion ledger against a separately pinned outcome map and release.

## M46 · Filesystem module enforcement follow-up · 2026-12-13

Qualified with M43 S07 as `m43-m46-cb423a8` on Darwin arm64.

- Bootstrap, standard-library, native, and tooling modules now live in their
  directory-owned `module.ax` paths. Direct imports resolve only the exact
  owning directory; flat siblings, dotted filenames, and recursive header
  searches no longer participate in resolution.
- Every compiler, toolchain, native-backend, and native-runner build receives a
  nonempty source policy derived from `toolchain/active-sources.txt`.
- `axiom verify modules --root ROOT` audits maintained Axiom sources. The M47
  seed crosses the layout change through `scripts/bootstrap-m46-bridge.sh`,
  which always publishes a canonical policy-aware compiler before rebuilding.

## M43 · Concurrency conformance follow-up · 2026-12-13

Qualified with M46 S04 as `m43-m46-cb423a8` on Darwin arm64.

- Task scopes now expose `End` for scope-owned handle invalidation and
  `FailureOrder` for spawn-ordered failure identities. `OutOfScope` makes an
  escaped handle observable.
- `StartResultI32` and `JoinResultI32` preserve `Result<i32,i32>.Err` as a
  successful typed task value instead of converting it to task failure.
- Cases 4311–4314 now directly exercise cleanup, sibling cancellation,
  repeated joins, transfer and effect rejection, deadline cleanup, healthy
  actor independence, job identity, explicit retry decisions, and process
  terminal outcomes. The executor remains deterministic and cooperative.

## M47 · Incremental build orchestration · 2026-12-13

Qualified as `m47-ea7e3a5` on Darwin arm64. The three fresh archive
qualifications each finished in under 282 seconds.

- Added `axiom qualify plan` and content-addressed release qualification with
  exact M18 evidence restoration, forced-clean `--no-cache` replay, inspection,
  bounded eviction, source-generation keys, and persisted stage diagnostics.
- Added deterministic test repetition, fail-fast selection, listing, sharding,
  compiled-suite artifact reuse, and a measured persistent-worker experiment.
- `std.process` now exposes owned asynchronous `Start`, `Poll`, `Wait`, and
  `Cancel` operations with one terminal observation, bounded streams, elapsed
  time, peak RSS, timeout and process-group cleanup. These operations require
  host ABI 11.
- Qualification concurrency is separate operating-system child processes; M43
  cooperative tasks are not described as OS threads or CPU-parallel workers.

## Batch 12 · M41–M46 · 2026-12-11

Qualified as `m41-m46-8a55271` on Darwin arm64.

- Added once-evaluated `switch`/`case` dispatch with exhaustive enum checking,
  scalar defaults, duplicate diagnostics, and formatter support.
- `axiom run --manifest` now reads reviewed runtime capability grants and an
  FFI policy path; explicitly present environment settings retain precedence.
  Configured launch uses host ABI 10.
- Added deterministic cooperative `std.task`, bounded `std.channel`, and
  isolated `std.actor` APIs with cancellation, deadlock, restart-budget, cell,
  and explicit byte-copy outcomes. No CPU-parallel execution is promised.
- Added named and inline generic constraint unions, specialization checks,
  forwarding-set validation, and public API/semantic representation.
- Added bounded `std.yaml` and `std.csv` parsing and emission with typed
  diagnostics and no partial result on failure.
- Manifested packages now reserve source-root files for `module main` and
  derive reusable dotted module names from child directories. Update mixed
  source roots by moving each module to its matching directory. Direct
  single-file builds remain compatible.

## M40 · 2026-12-11

Qualified as `m40-help-d6913bf` on Darwin arm64.

- Public `--help` pages now describe each command's purpose, flags,
  positional arguments, defaults, and exit statuses in separate sections.
  Command families list their subcommands and provide specific help for
  each supported nested route.

## Batch 11 · 2026-12-10

Qualified as `batch-11-6264787` on Darwin arm64.

- Builds with inferred output now write under the invocation directory's `build/` directory. Update scripts that expect `FILE.axb`, `DIR.axb`, or `out.axb` directly in the invocation directory. A subsequent build can atomically replace an eligible Axiom-owned output. Rejected edits preserve the previous artifact.
- Calls to unresolved functions are rejected during `check` and `build`, including qualified calls in skipped branches, pipelines, and interpolation expressions. Imports are file-local. Declare each file's own imports and pass private callbacks explicitly across module boundaries.
- Successful builds can suggest adding `$` to an ordinary quoted string containing resolvable interpolation markers. Use `axiom build --hints off` to turn off advisories.
- `axiom verify syntax` checks mapped syntax evidence from complete installed test streams. It reports declared gaps alongside missing, skipped, or failed tests.
- The managed build publisher uses host ABI 9. Use the runner and toolchain sidecars from the same release.

## Batch 10 · 2026-12-10

Qualified as `batch-10-031af06`. Added typed `throw` and `catch`, lexical `finally`, and function-scoped `defer`. Artifacts using these forms require host ABI 8. Watch mode now retries when a file disappears during the input scan and discards superseded candidates before publication.

## Batch 9 · 2026-12-10

Qualified as `batch-9-64363c5`. Added checked `i64` math, bounded byte patterns, controlled subprocess input and cancellation, a buffered HTTP client, overlap-safe byte copies, and capability-checked OS entropy. Controlled subprocess execution and entropy use host ABI 7.

## Batch 8 · 2026-12-10

Qualified as `batch-8-f4c2146`. Added bounded byte-text operations, filesystem staging and publication, and SHA-256 utilities. `axiom semantic diff` gained terminal views and exact declaration selection. Existing compact JSON output remains compatible. The new filesystem primitives use host ABI 6.

## Batch 7 · P002 renderer · 2026-12-10

Qualified as `p002-10c9eb5` on the Batch 6 toolchain. The standalone renderer provides `check` and `preview`, strict template data, named slots and partials, graph and render limits, and escaping for supported HTML contexts. See the [renderer sources and fixtures](products/html-views/).

## Batch 6 · 2026-12-10

Qualified as `batch-6-f839177`. Added `$"..."` interpolation, exact-length byte-buffer resizing, byte-offset delimiter search, bounded text assembly, and whole-file reads with typed outcomes. The bounded file reader uses host ABI 5.

## Version reporting · 2026-12-09

Qualified as `m33-s05-2cc36bf`. Added `axiom --version`. For a retained installation before this release, identify it by its `release/versions/<id>` directory or run `readlink release/current` to inspect the active local selection.

## Batch 5 · 2026-12-08

Added per-command help, inferred output filenames, last-good watch builds for a dependency-free local package, and a diagnostic for type-before-name local declarations. Inferred outputs were placed directly in the invocation directory. Watch publication requires host ABI 4. Private VS Code extension 0.2.1 added formatting and saved-source diagnostics. Extension 0.2.2 later added standard-library completion and signature help. See [VS Code setup](editors/vscode/README.md).

## Batches 1–4 · 2026-12-07

| Release | Changes |
| --- | --- |
| Batch 4 · `batch-4-e9a7e9c` | Composed work bounds and cooperative deadlines. Deadline artifacts require host ABI 3. |
| Batch 3 · `batch-3-f193250` | Approved Darwin C-library calls and opaque handle ownership. C bridge artifacts require host ABI 2. |
| Batch 2 · `batch-2-77d9be6` | Checked signed fixed-width integers and exhaustive typed `Result<T,E>` handling. These operations introduced ABF format 2. |
| Batch 1 | Bounded JSON, semantic report selection, bounded subprocesses, and compile-time scope reports with runtime tracing. |

## Earlier milestones

- M20 introduced executable scope policies and restricted function groups. M21 added aliases and generic functions. M22 introduced the managed-reference `interface` carrier and kept `any` available for values of different types. M23 added structural bounds and side-by-side dependency releases. M24 added propagation of `(T, bool)` pairs. M25 added checked capability requirements at function entry.
- M9 released package inspection after the E01 prototype at `e849c11`. M10–M15 added reviewed declaration identity mappings, semantic diffs, declaration freezes, manifest editing, and locked API-view enforcement for split-source packages.
- M4.1 and M4.2 standardized primitive names and executable entry declarations. For current programs use lowercase primitive names and `module main` for the entry file. M6.8 repaired archived handbook examples that showed unsupported forms such as `value.(i32)`, `interface{}`, `switch`, `fallthrough`, `goto`, and `for ... range`. These examples are historical documentation, so their presence in the archive does not establish support in an earlier compiler.
- M6.2 delivered the zero-Go Axiom-hosted toolchain on Darwin arm64. M16–M18 moved regression checks into fixture-driven Axiom tests and reduced rebuild time. The M18 distribution at `e63f51f` remains the checked-in bootstrap seed, with ABF format 1 and host ABI 1.

The M18-era syntax audit also recorded permissive parsing of some unsupported
spellings. For example, `0x2a` evaluated to `0`, `4_2` evaluated to `4`, and
the runner rejected `&^` even when the parser recognized it. Use decimal
integers and supported bitwise operators in source.

### Replay the M18 stock verification

The stock archive verifier uses the source revision that shipped the archive.
To replay it, run these commands from the Axiom checkout.

```sh
stock=$(mktemp -d)
mkdir "$stock/source"
git archive e63f51f | tar -x -C "$stock/source"
(
    cd "$stock/source"
    release/darwin-arm64/axiom verify release --evidence "$stock/evidence"
    ./scripts/package-m62.sh "$stock/axiom-m62-darwin-arm64.tar.gz"
)
```
