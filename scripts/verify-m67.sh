#!/bin/sh
set -eu
export LC_ALL=C LANG=C

if [ "$#" -ne 3 ]; then
    echo 'usage: sh scripts/verify-m67.sh CANDIDATE_AXIOM M64_AXIOM EMPTY_EVIDENCE_DIR' >&2
    exit 2
fi
candidate=$1
baseline=$2
mkdir -p "$3"
evidence=$(cd "$3" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd -P)
fixtures=$root/testdata/m67
scratch=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m67-verify.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' HUP INT TERM
unset AXIOM_COMPILER_CACHE AXIOM_COMPILER_TRACE AXIOM_STDLIB

fail() { echo "FAIL M6.7: $*" >&2; exit 1; }
reject() {
    label=$1
    expected=$2
    source=$3
    result=0
    "$candidate" check "$source" >"$evidence/$label.out" 2>"$evidence/$label.err" || result=$?
    [ "$result" -eq 1 ] && [ ! -s "$evidence/$label.out" ] || fail "$label returned $result"
    grep -Eq ':[0-9]+:[0-9]+: AX102:' "$evidence/$label.err" || fail "$label missing source span"
    grep -Fq "$expected" "$evidence/$label.err" || fail "$label wrong diagnostic"
}

presence=$fixtures/650-map-presence/main.ax
"$candidate" build -o "$scratch/presence.axb" "$presence"
"$candidate" build -o "$scratch/presence.repeat.axb" "$presence"
cmp "$scratch/presence.axb" "$scratch/presence.repeat.axb"
"$candidate" run "$scratch/presence.axb" >"$evidence/presence.out"
"$baseline" run "$scratch/presence.axb" >"$evidence/presence.m64.out"
grep -Fxq 42 "$evidence/presence.out"
cmp "$evidence/presence.out" "$evidence/presence.m64.out"
grep -ao '"token":"comma-ok"' "$scratch/presence.axb" >"$evidence/presence.markers"
[ "$(wc -l <"$evidence/presence.markers" | tr -d ' ')" -eq 6 ] || fail 'presence has the wrong comma-ok marker count'
shasum -a 256 "$scratch/presence.axb" | awk '{ print $1 }' >"$evidence/presence.sha256"

invalid=$fixtures/651-invalid
reject wrong-key 'cannot use number as text map key' "$invalid/wrong-key.ax"
reject slice 'two-result index requires a map' "$invalid/slice.ax"
reject too-many 'assignment count mismatch' "$invalid/too-many.ax"
reject wrong-flag 'assignment type mismatch' "$invalid/wrong-flag.ax"

portable=$fixtures/652-portable
"$candidate" build -o "$scratch/evaluate-once.axb" "$portable/evaluate-once.ax"
"$candidate" build -o "$scratch/evaluate-once.repeat.axb" "$portable/evaluate-once.ax"
cmp "$scratch/evaluate-once.axb" "$scratch/evaluate-once.repeat.axb"
AXIOM_COMPILER_CACHE="$scratch/cache" "$candidate" build -o "$scratch/evaluate-once.cached.axb" "$portable/evaluate-once.ax"
AXIOM_COMPILER_CACHE="$scratch/cache" "$candidate" build -o "$scratch/evaluate-once.warm.axb" "$portable/evaluate-once.ax"
cmp "$scratch/evaluate-once.axb" "$scratch/evaluate-once.cached.axb"
cmp "$scratch/evaluate-once.axb" "$scratch/evaluate-once.warm.axb"
grep -ao '"token":"comma-ok"' "$scratch/evaluate-once.axb" >"$evidence/evaluate-once.markers"
[ "$(wc -l <"$evidence/evaluate-once.markers" | tr -d ' ')" -eq 1 ] || fail 'evaluate-once has the wrong comma-ok marker count'
"$candidate" run "$scratch/evaluate-once.axb" >"$evidence/evaluate-once.out"
"$baseline" run "$scratch/evaluate-once.axb" >"$evidence/evaluate-once.m64.out"
grep -Fxq 42 "$evidence/evaluate-once.out"
cmp "$evidence/evaluate-once.out" "$evidence/evaluate-once.m64.out"
shasum -a 256 "$scratch/evaluate-once.axb" | awk '{ print $1 }' >"$evidence/evaluate-once.sha256"

"$candidate" build -o "$scratch/scalar.axb" "$portable/scalar.ax"
"$baseline" build -o "$scratch/scalar.m64.axb" "$portable/scalar.ax"
cmp "$scratch/scalar.m64.axb" "$scratch/scalar.axb"
"$candidate" run "$scratch/scalar.axb" >"$evidence/scalar.out"
"$baseline" run "$scratch/scalar.axb" >"$evidence/scalar.m64.out"
cmp "$evidence/scalar.out" "$evidence/scalar.m64.out"
shasum -a 256 "$scratch/scalar.axb" | awk '{ print $1 }' >"$evidence/scalar.sha256"

printf 'PASS M6.7 map presence, diagnostics, portable lowering, and scalar compatibility\n'
