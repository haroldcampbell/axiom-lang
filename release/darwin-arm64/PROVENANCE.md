# Axiom M6.1B seed provenance

The native `axiom` VM/launcher is the trusted `darwin/arm64` stage-0 runner.
The portable `compiler.axb` is built from `bootstrap/compiler.ax`. The
portable `toolchain.axb` is built from `bootstrap/toolchain.ax`, the
`bootstrap/tooling.*.ax` command modules and the same compiler source. Shipped
standard-library sources are under `src/stdlib/` and are compiled into user
artifacts on demand. `ACTIVE-SOURCES.txt` declares the complete portable
closure and `HOST-ABI.json` declares every native primitive. All portable
components rebuild with the stage-0 runner. The compiler's lexer, parser,
module resolver, semantic checker, diagnostic selection and direct ABF IR are
maintained Axiom modules declared in that closure.

The native runner verifies and executes ABF and supplies the versioned host
ABI, including atomic artifact publication. Command parsing, initialization,
formatting, test discovery, package resolution, API compatibility, compiler
coordination, frontend checking, direct ABF generation and standard-library
policy are portable Axiom source. M6.1B proves the fixed M1–M6 semantic and
artifact corpus before historical relocation. It does not claim
bootstrap-source quarantine or a seedless rebuild of the runner; those remain
M6.1C and M6.2 work. Stock installation, portable-toolchain rebuild and
ordinary workflows invoke no external compiler, interpreter, assembler,
linker, Go toolchain, Python runtime or Apple SDK.
