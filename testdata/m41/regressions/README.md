# M4.1 regression adaptations of earlier fixtures

This directory supplies M1–M4 regression inputs for the lowercase-only
M4.1 compiler. The original suites, repository indexes and golden locks
remain under the earlier `testdata/` directories. The original compiler
revisions continue to serve as the reference for those historical cases.

The copies here change source spelling where needed and retain each case's
behavior. In M2 case 218, `text("wrong")` replaces `Bool(false)` to keep
testing an actual lowered token and the same original byte span.

The adapted M4 producer bytes have new payload digests. This directory has
its own fixture snapshot indexes and locks. Its release-1 API baseline and
trusted digest are copied byte-for-byte from the published M4 baseline.
The M4.1 release can compare the new source with that baseline without
changing the canonical API signatures.
