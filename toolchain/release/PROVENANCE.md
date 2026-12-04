# Axiom M18 release provenance

The checked-in `darwin/arm64` `axiom` executable is the sole Axiom-native
runner seed. It verifies and executes ABF version 1 and supplies host ABI
version 1. Its exact target, source provenance and SHA-256 are recorded in
`toolchain/stage0.json` and the release `PROVENANCE.json`. For a working-tree
bundle, the revision identifies the base checkout and the implementation
snapshot digest identifies the ordered SHA-256 inventory of the declared
bootstrap sources and rebuild scripts. The
runner's callable operation inventory is `toolchain/runner-dispatch.txt`; its
digest is recorded beside the runner digest and equals the declared host ABI
operation set exactly.

M6.3 retains the ABF and host ABI version 1 encodings. The runner supplies
the monotonic clock and verified artifact fingerprint primitives used by
opt-in compiler measurements and analysis reuse.

M6.4 maintains the same seed bytes and separates AArch64 encoding, final
instruction listings and Mach-O layout into declared Axiom source modules.
The native backend can write an optional listing from the resolved machine
words with `AXIOM_NATIVE_LISTING`.

M6.5 adds plain and value-backed enums in the portable compiler. It lowers
checked enum operations to existing ABF instructions and retains the M6.4
runner and host ABI.

M6.7 adds map lookup presence to multiple-result assignment. M8 adds typed
quotation and hygienic expression templates. M8.1 adds typed pipelines and
collection callbacks, and M8.2 adds structured diagnostic modes and status
values for integer parsing. M8.3 and M8.4 extend testing and formatting in
the Axiom-written toolchain. M9 through M12 add deterministic package semantic
snapshots, reviewed declaration identity continuity, semantic change reports
and independently pinned declaration freezes. The M12 implementation source
is child revision `a013663c6d0c2411deff5e9e03c5df6a2861b92e`. These features
retain ABF and host ABI version 1.

The later M9 inspection specs add function, module, and symbol inventories,
inclusive declaration and module line ranges, and plain and colored pretty
JSON. The native runner is retained. The portable compiler and toolchain
rebuild from the updated Axiom source.

M13 adds schema-1 package manifest inspection, validation, previews, and
atomic edits to the portable toolchain payload. The manifest editor uses the
existing package parser, API export checks, and host filesystem primitives.

M14 carries verified package identities, dependency edges, selected API views,
and complete view surfaces into compiler lookup. Locked builds filter functions,
records, and enums before ambiguity and type checking while retaining the full
producer implementation for same-package calls.

M15 loads every contributing file in a package namespace, including sibling
files in locked dependency namespaces. The compiler rejects unresolved calls
through imported locked dependency aliases before publishing a portable artifact.

M16 adds fixture staging and bounded command capture to the installed test
runner. The native runner adds test-context operations to host ABI version 1.
The portable artifact format and existing host operations retain their
encodings. The runner can execute artifacts built with M15.

M17 adds isolated environment and stdin for test commands, concurrent
fixture invocations, and first-party release qualification. The archived
Axiom command records the guarded native and portable rebuilds and checks
the exact installed source closure. The retained operational installation,
packaging, and rebuild scripts remain part of the release.

M18 splits development, native proof, and distribution build targets.
The portable sidecars retain independent entry points and share lexed source
in the paired rebuild. The native runner and backend reuse structured lookup
work while preserving ABF and host ABI version 1. Release qualification
retains the exact checked archive and its digest.

All active compiler, command, package, API, native-runner and standard-library
policy is maintained in the Axiom sources declared by `ACTIVE-SOURCES.txt`.
Running `scripts/rebuild-m62.sh` creates byte-identical native R1/R2 runners
and a complete portable release tree. Repeating the portable rebuild with the
rebuilt compiler produces byte-identical T1 and T2 trees without Go, Python,
an Apple SDK, a compiler, assembler, linker or network access.

The accepted M6.1 transition runner R0 is identified by revision and SHA-256
in `toolchain/stage0.json` but is not retained in the maintained checkout or
stock distribution. Git history preserves its implementation provenance.
