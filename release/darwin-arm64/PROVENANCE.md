# Axiom M6.1 seed provenance

The native `axiom` VM/launcher is the trusted `darwin/arm64` stage-0 runner.
The portable `compiler.axb` is built from `bootstrap/compiler.ax`. The
portable `toolchain.axb` is built from `bootstrap/toolchain.ax`, the
`bootstrap/tooling.*.ax` command modules and the same compiler source. Shipped
standard-library sources are under `src/stdlib/` and are compiled into user
artifacts on demand. All portable components rebuild with the stage-0 runner.

The native runner verifies and executes ABF and supplies the versioned host
ABI, including atomic artifact publication. Command parsing, initialization,
formatting, test discovery, compiler coordination and standard-library policy
are portable Axiom source. M6.1 does not claim a seedless rebuild of the
runner. Stock installation, development, self-rebuild and ordinary workflows
invoke no external compiler, interpreter, assembler, linker, Go toolchain,
Python runtime or Apple SDK.
