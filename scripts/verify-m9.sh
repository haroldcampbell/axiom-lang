#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo 'usage: scripts/verify-m9.sh AXIOM EMPTY_EVIDENCE_DIRECTORY' >&2
  exit 2
fi

axiom=$1
mkdir -p "$2"
evidence=$(cd "$2" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
fixture=$root/testdata/m9/base
work=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m9.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM

cp -R "$fixture" "$work/a"
mkdir -p "$work/b/src"
cp "$fixture/src/quote.ax" "$work/b/src/quote.ax"
cp "$fixture/axiom.json" "$work/b/axiom.json"
cp "$fixture/src/main.ax" "$work/b/src/main.ax"
(cd "$work/a" && find . -type f -print | LC_ALL=C sort | while IFS= read -r path; do shasum -a 256 "$path"; stat -f '%Lp %N' "$path"; done) > "$work/before.tree"

"$axiom" inspect --workspace "$work/a" --format json > "$work/a.json"
"$axiom" inspect --workspace "$work/b" --format json > "$work/b.json"
cmp "$work/a.json" "$work/b.json"
grep -F '"status":"complete"' "$work/a.json" >/dev/null
grep -F '["example.axiom/quote","main","function","main"]' "$work/a.json" >/dev/null
grep -F '["example.axiom/quote","quote","function","Quote"]' "$work/a.json" >/dev/null
grep -F '["example.axiom/quote","quote","function","seed"]' "$work/a.json" >/dev/null
[ "$(dd if="$work/a/src/main.ax" bs=1 skip=53 count=11 2>/dev/null)" = 'quote.Quote' ]
[ "$(dd if="$work/a/src/quote.ax" bs=1 skip=64 count=4 2>/dev/null)" = 'seed' ]
(cd "$work/a" && find . -type f -print | LC_ALL=C sort | while IFS= read -r path; do shasum -a 256 "$path"; stat -f '%Lp %N' "$path"; done) > "$work/after.tree"
cmp "$work/before.tree" "$work/after.tree"

"$axiom" build -o "$work/base.axb" "$work/a"
[ "$("$axiom" run "$work/base.axb")" = 42 ]
"$axiom" api emit --view 1 "$work/a" > "$work/api.json"
grep -F '["example.axiom/quote","quote","function","Quote"]' "$work/api.json" >/dev/null
"$axiom" inspect "$work/a/src/main.ax" > "$work/file-summary.json"
grep -F '"module":"main"' "$work/file-summary.json" >/dev/null

cp -R "$work/a" "$work/utf8"
LC_ALL=C perl -0pi -e 's/module main/module main\n\/\/ café/' "$work/utf8/src/main.ax"
"$axiom" inspect --workspace "$work/utf8" --format json > "$work/utf8.json"
cmp -s "$work/a.json" "$work/utf8.json" && { echo 'UTF-8 edit did not change snapshot' >&2; exit 1; }
grep -F '"path":"src/main.ax"' "$work/utf8.json" >/dev/null

cp -R "$work/a" "$work/parse"
LC_ALL=C perl -0pi -e 's/\) -> i32/\) i32/' "$work/parse/src/main.ax"
set +e
"$axiom" inspect --workspace "$work/parse" --format json > "$work/parse.json" 2> "$work/parse.err"
parse_status=$?
AXIOM_DIAGNOSTIC_FORMAT=json "$axiom" check "$work/parse/src/main.ax" > "$work/check.out" 2> "$work/check.err"
check_status=$?
set -e
[ "$parse_status" -eq 1 ] && [ "$check_status" -eq 1 ]
[ ! -s "$work/parse.err" ] && [ ! -s "$work/check.out" ]
grep -F '"status":"failed"' "$work/parse.json" >/dev/null
grep -F '"directReferences":"unavailable"' "$work/parse.json" >/dev/null
grep -F '"code":"AX101"' "$work/parse.json" >/dev/null
grep -F '"code":"AX101"' "$work/check.err" >/dev/null
grep -F '"start":33' "$work/parse.json" >/dev/null
grep -F '"start":33' "$work/check.err" >/dev/null

cp -R "$work/a" "$work/unresolved"
LC_ALL=C perl -0pi -e 's/return amount \+ seed\(\)/return Missing(seed())/' "$work/unresolved/src/quote.ax"
set +e
"$axiom" inspect --workspace "$work/unresolved" --format json > "$work/unresolved.json" 2> "$work/unresolved.err"
unresolved_status=$?
"$axiom" check "$work/unresolved/src/main.ax" > "$work/unresolved-check.out" 2> "$work/unresolved-check.err"
unresolved_check_status=$?
set -e
[ "$unresolved_status" -eq 1 ] && [ "$unresolved_check_status" -eq 1 ]
[ ! -s "$work/unresolved.err" ] && [ ! -s "$work/unresolved-check.out" ]
grep -F '"status":"partial"' "$work/unresolved.json" >/dev/null
grep -F '"directReferences":"partial"' "$work/unresolved.json" >/dev/null
grep -F '"kind":"unresolved"' "$work/unresolved.json" >/dev/null
grep -F 'unresolved call Missing' "$work/unresolved-check.err" >/dev/null

cp -R "$work/a" "$work/dependency"
LC_ALL=C perl -0pi -e 's/"dependencies": \{\}/"dependencies": {"dep":{"package":"example.axiom\/dep","release":"1.0.0","api":"1"}}/' "$work/dependency/axiom.json"
set +e
"$axiom" inspect --format json > "$work/usage.out" 2> "$work/usage.err"
usage_status=$?
"$axiom" inspect --workspace "$work/missing" --format json > "$work/missing.out" 2> "$work/missing.err"
missing_status=$?
"$axiom" inspect --workspace "$work/dependency" --format json > "$work/dependency.out" 2> "$work/dependency.err"
dependency_status=$?
set -e
[ "$usage_status" -eq 2 ] && [ "$missing_status" -eq 2 ] && [ "$dependency_status" -eq 2 ]
[ ! -s "$work/usage.out" ] && [ ! -s "$work/missing.out" ] && [ ! -s "$work/dependency.out" ]

cp "$work/a.json" "$evidence/case-901-snapshot.json"
cp "$work/parse.json" "$evidence/case-903-failed.json"
cp "$work/unresolved.json" "$evidence/case-904-partial.json"
printf '901 complete and run=42\n902 deterministic roots and UTF-8 offsets\n903 failed parser report matches AX101 span\n904 partial unresolved-call coverage\n905 usage, manifest, and dependency controls exit 2\n' > "$evidence/summary.txt"
echo 'PASS M9 package inspection, deterministic snapshots, diagnostics, and command controls'
