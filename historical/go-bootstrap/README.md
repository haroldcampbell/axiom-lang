# Historical Go bootstrap

This tree preserves the superseded Go bootstrap implementation at its last
active child revision
`0399a3dee3662e8effd20f585a1af4c71195979c`. Its original module layout,
seed builder, tests and Go-dependent M1–M5 verification scripts are retained
for provenance and reference only.

Nothing under this directory is read by default installation, rebuilding,
testing, examples or release packaging. Active compiler, toolchain and
standard-library implementation is maintained in the repository's Axiom
sources. The checked-in native runner remains the M6.1 stage-0 executable;
M6.2 owns replacing that runner and deleting maintained Go implementation.

`LEGACY-WORKFLOWS.md` is the pre-quarantine README and documents the earlier
milestone workflows in their historical context.
