# M67 read-only slice parameter inputs

The enforcement cases run through
`test/toolchain/m67_slice_permissions_test.ax`. The S00 inputs, report
command, and test harness are preserved in the branch-only
`Refine slice parameter audit census` checkpoint.

The `adapted/` directory contains modernized source inputs for existing
regressions. Paths mirror the original files under `testdata/` except for
the following inputs.

- `adapted/m3/library_test.ax` and `adapted/m3/helpers` come from
  `m46-adapted/m3/passing/`.
- `adapted/m61/main.ax` comes from `m61/619-library/main.ax`.
- `adapted/m61/interface.json` is the schema-2 expectation for
  `m61/618-tooling`.

These inputs make write grants and independent slice copies explicit.
The regression tests still compare with the historical runtime goldens.
