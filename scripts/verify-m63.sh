#!/bin/sh
set -eu
export LC_ALL=C LANG=C

if [ "$#" -ne 1 ]; then
  echo 'usage: sh scripts/verify-m63.sh EMPTY_EVIDENCE_DIR' >&2
  exit 2
fi
mkdir -p "$1"
evidence=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
cd "$(dirname "$0")/.."
root=$PWD
scratch=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m63-verify.XXXXXX")
scratch=$(cd "$scratch" && pwd -P)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT TERM HUP
unset AXIOM_COMPILER_CACHE AXIOM_COMPILER_TRACE AXIOM_STDLIB

if [ -n "${AXIOM_M63_RUNNER:-}" ]; then
  axiom=$AXIOM_M63_RUNNER
  compiler=$(dirname "$axiom")/compiler.axb
else
  ./scripts/install.sh "$scratch/prefix"
  axiom=$scratch/prefix/bin/axiom
  compiler=$scratch/prefix/lib/axiom/compiler.axb
fi
base=$root/testdata/m63/636-incremental/base
fixtures=$root/testdata/m63/636-incremental
work=$scratch/source
cp -R "$base" "$work"
cache=$scratch/cache
entry=$work/main.ax

fail() { echo "FAIL M6.3 $*" >&2; exit 1; }
compiled() {
  label=$1
  "$axiom" build -o "$scratch/$label.clean.axb" "$entry"
  AXIOM_COMPILER_CACHE="$cache" AXIOM_COMPILER_TRACE="$evidence/$label.jsonl" \
    "$axiom" build -o "$scratch/$label.reuse.axb" "$entry"
  cmp "$scratch/$label.clean.axb" "$scratch/$label.reuse.axb"
  "$axiom" run "$scratch/$label.reuse.axb" >"$evidence/$label.out"
}
summary() {
  tail -1 "$evidence/$1.jsonl" | grep -Fq "$2" || fail "$1 omitted $2"
}
unit_action() {
  grep -Fq "/$2.ax\",\"analysis\":\"$3\"}" "$evidence/$1.jsonl" || fail "$1 $2 $3"
}
reject_signature() {
  label=$1
  clean_status=0
  reuse_status=0
  AXIOM_DIAGNOSTIC_FORMAT=json "$axiom" build -o "$scratch/$label.clean.axb" "$entry" \
    2>"$evidence/$label.clean.err" || clean_status=$?
  AXIOM_DIAGNOSTIC_FORMAT=json AXIOM_COMPILER_CACHE="$cache" AXIOM_COMPILER_TRACE="$evidence/$label.jsonl" \
    "$axiom" build -o "$scratch/$label.reuse.axb" "$entry" \
    2>"$evidence/$label.reuse.err" || reuse_status=$?
  [ "$clean_status:$reuse_status" = 1:1 ] || fail "$label must reject both builds"
  cmp "$evidence/$label.clean.err" "$evidence/$label.reuse.err"
  [ ! -e "$scratch/$label.clean.axb" ] && [ ! -e "$scratch/$label.reuse.axb" ] || fail "$label published output"
}

compiled first
[ "$(cat "$evidence/first.out")" = 42 ] || fail 'baseline result'
summary first '"loaded":5,"parsed":5,"checked":5,"reused":0,"lowered":5'
summary first '"import_source_reads":4,"import_source_hits":1'
summary first '"reverse_edges":5'
[ "$(grep -Fc '/leaf.ax","analysis":' "$evidence/first.jsonl")" = 1 ] || fail 'shared leaf appeared twice'
grep -Eq '/left\.ax","to":"[^"]*/leaf\.ax"}$' "$evidence/first.jsonl" || fail 'missing left → leaf edge'
grep -Eq '/right\.ax","to":"[^"]*/leaf\.ax"}$' "$evidence/first.jsonl" || fail 'missing right → leaf edge'
compiled noop
summary noop '"checked":0,"reused":5'
summary first '"body_parses":6,'
summary noop '"body_parses":6,'

cp "$fixtures/private-body.ax" "$work/leaf.ax"
compiled private-edit
[ "$(cat "$evidence/private-edit.out")" = 44 ] || fail 'private edit result'
summary private-edit '"checked":1,"reused":4'
unit_action private-edit leaf checked
unit_action private-edit left reused
unit_action private-edit right reused
unit_action private-edit sibling reused

cp "$fixtures/exported-signature.ax" "$work/leaf.ax"
reject_signature signature
unit_action signature left checked
unit_action signature right unvisited
unit_action signature sibling reused

sed 's/leaf.Value()/leaf.Value(0)/' "$base/left.ax" > "$work/left.ax"
reject_signature signature-right
unit_action signature-right right checked
unit_action signature-right sibling reused

cp "$base/leaf.ax" "$work/leaf.ax"
cp "$fixtures/import-edge.ax" "$work/left.ax"
compiled import-edge
[ "$(cat "$evidence/import-edge.out")" = 54 ] || fail 'import edge result'
summary import-edge '"checked":1,"reused":4'
grep -Eq '/left\.ax","to":"[^"]*/sibling\.ax"}$' "$evidence/import-edge.jsonl" || fail 'missing left → sibling edge'

for marker in "$cache"/*; do printf 'invalid\n' >"$marker"; done
compiled corrupt-cache
summary corrupt-cache '"checked":5,"reused":0'
AXIOM_STDLIB="$scratch/options-changed" AXIOM_COMPILER_CACHE="$cache" \
  AXIOM_COMPILER_TRACE="$evidence/options.jsonl" "$axiom" build -o "$scratch/options.axb" "$entry"
summary options '"checked":5,"reused":0'
cmp "$scratch/options.axb" "$scratch/import-edge.clean.axb"

AXIOM_COMPILER_TRACE="$evidence/full-check.jsonl" "$axiom" check "$entry"
summary full-check '"checked":5,"reused":0'
empty_status=0
"$axiom" run "$compiler" -- build -o '' "$entry" || empty_status=$?
[ "$empty_status" -eq 2 ] || fail 'compiler build with an empty destination is an operational error'

bodies=$root/testdata/m63/634-shared-bodies
"$axiom" build -o "$scratch/braces.axb" "$bodies/main.ax"
[ "$(shasum -a 256 "$scratch/braces.axb" | cut -d' ' -f1)" = \
  'b7937e8942d89b4ac132790f038f6014a53f20f06962294121c010ac60e479b1' ] || fail 'record and block fixture changed ABF bytes'
[ "$("$axiom" run "$scratch/braces.axb")" = 42 ] || fail 'record and block fixture result'
AXIOM_COMPILER_TRACE="$evidence/closure.jsonl" "$axiom" build -o "$scratch/closure.axb" "$bodies/closure.ax"
summary closure '"body_parses":2,'
[ "$("$axiom" run "$scratch/closure.axb")" = 42 ] || fail 'closure result'

resolved=$bodies/resolved-braces/main.ax
"$axiom" check "$resolved"
AXIOM_COMPILER_TRACE="$evidence/resolved-braces.jsonl" "$axiom" build -o "$scratch/resolved.axb" "$resolved"
"$axiom" build -o "$scratch/resolved-repeat.axb" "$resolved"
summary resolved-braces '"body_parses":1,'
cmp "$scratch/resolved.axb" "$scratch/resolved-repeat.axb"
[ "$("$axiom" run "$scratch/resolved.axb")" = 42 ] || fail 'resolved braces result'

rejected_body() {
  name=$1
  diagnostic=$2
  check_result=0
  build_result=0
  AXIOM_DIAGNOSTIC_STAGE=1 "$axiom" check "$bodies/$name.ax" 2>"$evidence/$name.check.err" || check_result=$?
  AXIOM_DIAGNOSTIC_STAGE=1 "$axiom" build -o "$scratch/$name.axb" "$bodies/$name.ax" \
    2>"$evidence/$name.build.err" || build_result=$?
  [ "$check_result:$build_result" = 1:1 ] || fail "$name must reject check and build"
  [ ! -e "$scratch/$name.axb" ] || fail "$name published an artifact"
  cmp "$evidence/$name.check.err" "$evidence/$name.build.err"
  printf '%s:%s\n' "$bodies/$name.ax" "$diagnostic" >"$scratch/$name.expected.err"
  cmp "$scratch/$name.expected.err" "$evidence/$name.check.err"
}
rejected_body type-before-syntax '4:21: AX102: checker: cannot use bool as i32'
rejected_body nested-type-before-syntax '5:25: AX102: checker: cannot use bool as i32'
rejected_body bare-return '5:1: AX101: parser: expected expression'
printf 'PASS M6.3 shared bodies, graph, incremental analysis and ABF equivalence\n'
