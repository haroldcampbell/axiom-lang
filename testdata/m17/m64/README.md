# M6.4 compatibility baseline

The stock Darwin arm64 archive from child revision
`3d1d74a140d7b69d006a9af8e24db8fed6aff5a7` installed with runner hash
`d5c6b3b0760db0e802bc5bca23cb6ce178e82ddaeff030ac65d4b1a1fe2cf78e`
and compiler hash
`32eb149178402639945f7f42a622acb415072abfd4ef6829fcc8a8a00cffabfb`.

On 2026-12-04, that runner and the M17 development runner passed the M6.5
and M6.7 shell comparisons. M6.4 executed the candidate's enum and
map-presence artifacts. For Fibonacci, wire interchange, shared bodies,
and scalar maps, both toolchains also produced identical artifacts.
`compatibility.tsv` records the exact artifact hashes and the stdout and
argument needed for each case. The fixture tests rebuild those same bytes
and compare runtime output on the current runner. This keeps the fixed
cross-version observations usable from a stock install and a history-free
tree.
