# Axiom M6.1C seed provenance

The checked-in `darwin/arm64` `axiom` executable is the sole stage-0 native
runner. It verifies and executes ABF version 1, supplies host ABI version 1
and embeds the accepted portable compiler and toolchain payloads. Its exact
target, last active implementation revision and SHA-256 are recorded in
`toolchain/stage0.json` and the release `PROVENANCE.json`. The runner's
callable operation inventory is `toolchain/runner-dispatch.txt`; its digest is
recorded beside the runner digest and equals the declared host ABI operation
set exactly.

All active compiler, command, package, API and standard-library policy is
maintained in the Axiom sources declared by `ACTIVE-SOURCES.txt`. Running
`scripts/rebuild-m61.sh` with the stage-0 runner and a declared compiler
payload creates a complete portable release tree. Repeating that command with
the rebuilt compiler produces byte-identical T1 and T2 trees without Go,
Python, an Apple SDK, a compiler, assembler, linker or network access.

Superseded Go bootstrap implementation is retained only under
`historical/go-bootstrap/` and is not read by installation, rebuilding,
verification, examples or packaging. M6.2 is the separate approved milestone
that replaces the Go-origin runner itself with an Axiom-source native runner.
