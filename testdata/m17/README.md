# M17 fixture ports

Run the split-source namespace cases from the child checkout with an
installed Axiom that supports M16 fixture tests.

```sh
axiom test --fixtures testdata --run TestM15 test/toolchain
```

The `m15/` variants preserve the bytes produced by cases 1502–1506 of
`scripts/verify-m15.sh` at revision
`1a4d9829aea4ba93e728e93eb958ed252b017b77`. The unmodified package inputs
come from `testdata/m15/local/`, `testdata/m14/`, and `testdata/m16/`.
The test stages each file in the original order for the local and reversed
layout and uses case-local copies for every mutation.

## Installed runner checks

Use a stock M17 installation from the child checkout.

```sh
"$prefix/bin/axiom" test --fixtures testdata test/toolchain
"$prefix/bin/axiom" test --fixtures . test/examples
"$prefix/bin/axiom" test --fixtures release test/release
```

The first command covers environment overrides, stdin, concurrent publication,
and compiler controls. The second uses the maintained example sources.
The third checks the stock bundle checksums, source inventory, and provenance.

Run a publication race by name with JSON output from the child checkout.

```sh
"$prefix/bin/axiom" test --fixtures testdata --run TestManifestPublicationRace --json test/toolchain
```

The case starts two manifest edits in the same workspace. It checks both
results, retries the conflicting edit if needed, and verifies the final
manifest and absence of temporary publication files. Select
`TestCompetingArtifactPublishers` for two builds targeting one artifact.

From the child checkout that produced the candidate archive, run release
qualification with a new or empty evidence directory.

```sh
"$prefix/bin/axiom" verify release --evidence "$evidence"
```

Each job retains its output streams and a status file. For example, the stock
compiler token-limit check passes when its child exits 1 with the retained
lexer diagnostic. Case output during a controlled nested assertion failure
includes the failing case and the later passing case. A deliberately high
`AXIOM_VERIFY_MEMORY_FLOOR=100` is available for testing the resource guard
in a disposable run.
