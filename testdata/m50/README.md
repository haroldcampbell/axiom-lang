# M50 compiler cache fixtures

Each directory backs one or more tests in
`test/toolchain/m50_incremental_test.ax`. Every test compares a cached build
with a reuse-disabled build of the same input and requires identical artifact
bytes, runtime output, or structured diagnostics.

| Directory | Test | What the edit exercises |
| --- | --- | --- |
| `incremental/` | Equivalence, negative control, integrity, renamed root, concurrency, bundle | Five-unit diamond adapted from M6.3 case 636. See its README. |
| `driver-marker/` | Driver marker | A driver marker inside imported string data must not mark the root. |
| `types/` | Record and enum through an intermediate | `shape` changes record field order, then an enum backing value. `mid` is unchanged and must be rechecked. |
| `namespace/` | Namespace contribution | Files added to the M46 package's `views` namespace: a new declaration, then a duplicate. |
| `contracts/` | Body change rechecks contract | A callee body adds a loop under `@complexity("constant")` while its signature is unchanged. |
| `stdlib/` | Stdlib closure and trace independence | A minimal `AXIOM_STDLIB` root whose private body changes. Every key must change. |
