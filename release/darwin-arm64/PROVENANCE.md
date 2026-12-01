# Axiom M6 seed provenance

The native `axiom` VM/launcher is built from this repository's accepted M6
child revision for `darwin/arm64`. The portable `compiler.axb` is built from
`bootstrap/compiler.ax` by that VM and reproduces byte-for-byte as A1 and A2.

The native VM is a trusted platform seed. M6 does not claim a seedless rebuild
of that native executable. Installation and ordinary Axiom workflows invoke no
external compiler, interpreter, assembler, linker, Go toolchain, Python
runtime, or Apple SDK.
