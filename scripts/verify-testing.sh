#!/bin/sh
set -eu
export LC_ALL=C LANG=C
axiom=$1
root=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d /tmp/axiom-testing.XXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT TERM HUP

"$axiom" test "$root/testdata/regression" >"$scratch/all"
grep -Fx '4 tests, 0 failures' "$scratch/all"
"$axiom" test "$root/testdata/regression/language_test.ax" --run TestQuot --json >"$scratch/json"
grep -F '"test":"regression/language_test.ax:TestQuotation","outcome":"pass"' "$scratch/json"
grep -Fx '{"event":"summary","tests":1,"failures":0}' "$scratch/json"
(cd "$root/testdata/regression" && "$axiom" test ./...) >"$scratch/default"
cmp "$scratch/all" "$scratch/default"
(cd "$root/testdata/regression" && "$axiom" test) >"$scratch/default"
cmp "$scratch/all" "$scratch/default"
"$axiom" test "$root/testdata/m41/regressions/m3/passing" >"$scratch/old"
grep -Fx '3 tests, 0 failures' "$scratch/old"
result=0
"$axiom" test --json "$root/testdata/m41/regressions/m3/failing" >"$scratch/fail" || result=$?
[ "$result" -eq 1 ]
grep -F '"outcome":"fail"' "$scratch/fail"
printf 'PASS Axiom regression command\n'
