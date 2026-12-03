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
(cd "$work/a" && "$axiom" inspect --workspace . --format json) > "$work/dot.json"
cmp "$work/a.json" "$work/b.json"
cmp "$work/a.json" "$work/dot.json"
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
"$axiom" inspect "$work/a/src/main.ax" --format json > "$work/file-explicit-json.json"
cmp "$work/file-summary.json" "$work/file-explicit-json.json"
"$axiom" inspect "$work/a/src/main.ax" --format pretty > "$work/file-pretty.json"
grep -Fx '  "module": "main",' "$work/file-pretty.json" >/dev/null
"$axiom" inspect --workspace "$work/a" --format pretty > "$work/workspace-pretty.json"
grep -Fx '  "status": "complete"' "$work/workspace-pretty.json" >/dev/null
json_equivalent() {
  LC_ALL=C perl -MJSON::PP -e '
  sub canonical { open my $source, "<", shift or die $!; local $/; return JSON::PP->new->canonical->encode(decode_json(<$source>)); }
  die "pretty JSON changed values\n" unless canonical($ARGV[0]) eq canonical($ARGV[1]);
  ' "$1" "$2"
}
json_equivalent "$work/file-summary.json" "$work/file-pretty.json"
json_equivalent "$work/a.json" "$work/workspace-pretty.json"

"$axiom" inspect "$work/a/src/main.ax" --show functions --detail simple > "$work/functions.json"
grep -Fx '{"functions":["main.main","quote.Quote","quote.seed"]}' "$work/functions.json" >/dev/null
(cd "$work/a" && "$axiom" inspect --workspace . --show modules --detail simple --format pretty) > "$work/modules.json"
grep -Fx '    "main",' "$work/modules.json" >/dev/null
grep -Fx '    "quote"' "$work/modules.json" >/dev/null
"$axiom" inspect --workspace "$work/a" --show symbols --detail simple > "$work/symbols.json"
grep -F '{"kind":"function","module":"quote","name":"Quote"}' "$work/symbols.json" >/dev/null

cat > "$work/inspect-types.ax" <<'EOF'
module main

type Pair struct {
    First i32
    Second i32
}

type State enum {
    Ready
    Done
}

fn main() -> i32 {
    return 0
}
EOF
"$axiom" inspect "$work/inspect-types.ax" --show symbols --detail simple > "$work/types.json"
grep -F '{"kind":"record","module":"main","name":"Pair"}' "$work/types.json" >/dev/null
grep -F '{"kind":"enum","module":"main","name":"State"}' "$work/types.json" >/dev/null

"$axiom" inspect --workspace "$work/a" --show functions > "$work/detailed-functions.json"
"$axiom" inspect --workspace "$work/a" --show functions --detail detailed > "$work/explicit-detailed.json"
cmp "$work/detailed-functions.json" "$work/explicit-detailed.json"
grep -F '{"kind":"function","module":"main","name":"main","path":"src/main.ax","startLine":4,"endLine":6}' "$work/detailed-functions.json" >/dev/null
grep -F '{"kind":"function","module":"quote","name":"Quote","path":"src/quote.ax","startLine":3,"endLine":5}' "$work/detailed-functions.json" >/dev/null
grep -F '{"kind":"function","module":"quote","name":"seed","path":"src/quote.ax","startLine":7,"endLine":9}' "$work/detailed-functions.json" >/dev/null
"$axiom" inspect "$work/inspect-types.ax" --show symbols > "$work/detailed-types.json"
grep -F '"name":"Pair","path":' "$work/detailed-types.json" | grep -F '"startLine":3,"endLine":6' >/dev/null
grep -F '"name":"State","path":' "$work/detailed-types.json" | grep -F '"startLine":8,"endLine":11' >/dev/null
"$axiom" inspect "$root/testdata/m8/expansion/main.ax" --show symbols > "$work/detailed-macro.json"
grep -F '"kind":"macro","module":"rule","name":"Twice","path":' "$work/detailed-macro.json" | grep -F '"startLine":7,"endLine":9' >/dev/null

"$axiom" inspect --workspace "$work/a" --show modules > "$work/detailed-modules.json"
grep -F '{"module":"main","path":"src/main.ax","startLine":1,"endLine":6}' "$work/detailed-modules.json" >/dev/null
grep -F '{"module":"quote","path":"src/quote.ax","startLine":1,"endLine":9}' "$work/detailed-modules.json" >/dev/null
"$axiom" inspect "$root/lang-examples/capitalize-file/main.ax" --show modules > "$work/imported-modules.json"
grep -F '{"module":"cli","path":"std.cli","startLine":1,' "$work/imported-modules.json" >/dev/null
printf '// café\r\nmodule main\r\n\rfn main() -> i32 {\r\n    return 0\r}\r\n' > "$work/mixed-lines.ax"
"$axiom" inspect "$work/mixed-lines.ax" --show functions > "$work/mixed-functions.json"
grep -F '"startLine":4,"endLine":6' "$work/mixed-functions.json" >/dev/null
"$axiom" inspect "$work/mixed-lines.ax" --show modules > "$work/mixed-modules.json"
grep -F '"startLine":2,"endLine":6' "$work/mixed-modules.json" >/dev/null

assert_colors() {
  LC_ALL=C perl -pe 's/\e\[[0-9;]+m//g' "$1" > "$work/stripped.json"
  cmp "$work/stripped.json" "$2"
  if cmp -s "$1" "$2"; then
    echo 'expected pretty-colored to emit ANSI styling' >&2
    exit 1
  fi
}
"$axiom" inspect "$work/a/src/main.ax" --format pretty-colored > "$work/file-color.json"
assert_colors "$work/file-color.json" "$work/file-pretty.json"
for color in 32 35 36; do
  grep -F "$(printf '\033[%sm' "$color")" "$work/file-color.json" >/dev/null
done
quoted_path="$work/braces-{x},[y]-\".ax"
cp "$work/a/src/quote.ax" "$quoted_path"
"$axiom" inspect "$quoted_path" --format json > "$work/quoted-path.json"
"$axiom" inspect "$quoted_path" --format pretty > "$work/quoted-path-pretty.json"
"$axiom" inspect "$quoted_path" --format pretty-colored > "$work/quoted-path-color.json"
json_equivalent "$work/quoted-path.json" "$work/quoted-path-pretty.json"
assert_colors "$work/quoted-path-color.json" "$work/quoted-path-pretty.json"
"$axiom" inspect --workspace "$work/a" --format pretty-colored > "$work/workspace-color.json"
assert_colors "$work/workspace-color.json" "$work/workspace-pretty.json"
"$axiom" inspect --workspace "$work/a" --show symbols --format pretty > "$work/symbols-pretty.json"
"$axiom" inspect --workspace "$work/a" --show symbols --format pretty-colored > "$work/symbols-color.json"
assert_colors "$work/symbols-color.json" "$work/symbols-pretty.json"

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
inventory_status=0
"$axiom" inspect --workspace "$work/unresolved" --show functions --detail simple --format pretty \
  > "$work/unresolved-functions.json" || inventory_status=$?
[ "$inventory_status" -eq 1 ]
grep -F '"status": "partial"' "$work/unresolved-functions.json" >/dev/null
grep -F '"quote.Quote"' "$work/unresolved-functions.json" >/dev/null
pretty_status=0
"$axiom" inspect --workspace "$work/unresolved" --format pretty > "$work/unresolved-pretty.json" || pretty_status=$?
[ "$pretty_status" -eq 1 ]
json_equivalent "$work/unresolved.json" "$work/unresolved-pretty.json"
color_status=0
"$axiom" inspect --workspace "$work/unresolved" --format pretty-colored > "$work/unresolved-color.json" || color_status=$?
[ "$color_status" -eq "$pretty_status" ]
assert_colors "$work/unresolved-color.json" "$work/unresolved-pretty.json"

cp -R "$work/a" "$work/dependency"
LC_ALL=C perl -0pi -e 's/"dependencies": \{\}/"dependencies": {"dep":{"package":"example.axiom\/dep","release":"1.0.0","api":"1"}}/' "$work/dependency/axiom.json"
set +e
"$axiom" inspect --format json > "$work/usage.out" 2> "$work/usage.err"
usage_status=$?
"$axiom" inspect --workspace "$work/missing" --format json > "$work/missing.out" 2> "$work/missing.err"
missing_status=$?
"$axiom" inspect --workspace "$work/dependency" --format json > "$work/dependency.out" 2> "$work/dependency.err"
dependency_status=$?
"$axiom" inspect "$work/a/src/main.ax" --show locals > "$work/selection.out" 2> "$work/selection.err"
selection_status=$?
set -e
[ "$usage_status" -eq 2 ] && [ "$missing_status" -eq 2 ] && [ "$dependency_status" -eq 2 ]
[ ! -s "$work/usage.out" ] && [ ! -s "$work/missing.out" ] && [ ! -s "$work/dependency.out" ]
[ "$selection_status" -eq 2 ] && [ ! -s "$work/selection.out" ] && [ -s "$work/selection.err" ]
check_detail_usage() {
  result=0
  "$axiom" inspect "$work/a/src/main.ax" "$@" > "$work/detail.out" 2> "$work/detail.err" || result=$?
  [ "$result" -eq 2 ] && [ ! -s "$work/detail.out" ] && [ -s "$work/detail.err" ]
}
check_detail_usage --detail simple
check_detail_usage --show functions --detail unknown
check_detail_usage --show functions --detail simple --detail detailed

cp "$work/a.json" "$evidence/case-901-snapshot.json"
cp "$work/parse.json" "$evidence/case-903-failed.json"
cp "$work/unresolved.json" "$evidence/case-904-partial.json"
printf '901 complete and run=42\n902 deterministic roots and UTF-8 offsets\n903 failed parser report matches AX101 span\n904 partial unresolved-call coverage\n905 usage, manifest, and dependency controls exit 2\n907–910 pretty JSON and inventory views preserved data and partial status\n912–915 detailed ranges, simple compatibility, and colored JSON equivalence verified\n' > "$evidence/summary.txt"
echo 'PASS M9 package inspection, deterministic snapshots, diagnostics, and command controls'
