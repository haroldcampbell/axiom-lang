# M6.1 public conformance fixtures

Cases 614–617 and 622 are owned by M6.1B. Historical M1–M6 inputs remain in
their original `testdata` directories. The verifier stages current-language
copies with provenance and never edits those fixtures in place.

The case-622 reference is child revision
`21487c1102476acdb93eeb49e881cf757daca2f6`. M6.1B intentionally closes the
transition frontend's known semantic gaps; those approved differences are
reported explicitly while unchanged portable ABF outputs remain byte exact.

Cases 613, 621, 623 and 624 are owned by M6.1C. Their fixtures define the
trust-anchor, complete rebuild, historical-classification and clean-copy
evidence schemas. Use `axiom test --fixtures testdata --run TestM61 test/toolchain` for the
fixture regressions. The `axiom verify release --evidence DIR` command checks
the remaining release evidence with Git and `historical/` absent. The original
shell verifier is available at revision `1a4d9829aea4ba93e728e93eb958ed252b017b77`.
