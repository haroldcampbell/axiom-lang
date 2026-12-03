#!/bin/sh
set -eu
export LC_ALL=C LANG=C

if [ "$#" -ne 3 ]; then
    echo 'usage: sh scripts/verify-m65.sh CANDIDATE_AXIOM M64_AXIOM EMPTY_EVIDENCE_DIR' >&2
    exit 2
fi
candidate=$1
baseline=$2
mkdir -p "$3"
evidence=$(cd "$3" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
root=$(cd "$(dirname "$0")/.." && pwd -P)
fixtures=$root/testdata/m65
scratch=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m65-verify.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' HUP INT TERM
unset AXIOM_COMPILER_CACHE AXIOM_COMPILER_TRACE AXIOM_STDLIB

fail() { echo "FAIL M6.5: $*" >&2; exit 1; }
reject() {
    label=$1
    expected=$2
    source=$3
    status=0
    "$candidate" check "$source" >"$evidence/$label.out" 2>"$evidence/$label.err" || status=$?
    [ "$status" -eq 1 ] && [ ! -s "$evidence/$label.out" ] || fail "$label returned $status"
    grep -Eq ':[0-9]+:[0-9]+: AX10[12]:' "$evidence/$label.err" || fail "$label missing source span"
    grep -Fq "$expected" "$evidence/$label.err" || fail "$label wrong diagnostic"
}

for case_name in 642-enums 646-backed; do
    input=$fixtures/$case_name/main.ax
    "$candidate" build -o "$scratch/$case_name.axb" "$input"
    "$candidate" build -o "$scratch/$case_name.repeat.axb" "$input"
    cmp "$scratch/$case_name.axb" "$scratch/$case_name.repeat.axb"
    "$candidate" run "$scratch/$case_name.axb" >"$evidence/$case_name.out"
    "$baseline" run "$scratch/$case_name.axb" >"$evidence/$case_name.m64.out"
    grep -Fxq 42 "$evidence/$case_name.out"
    cmp "$evidence/$case_name.out" "$evidence/$case_name.m64.out"
    shasum -a 256 "$scratch/$case_name.axb" | awk '{ print $1 }' >"$evidence/$case_name.sha256"
done

invalid=$fixtures/643-invalid
reject duplicate 'duplicate enum variant' "$invalid/duplicate.ax"
reject integer 'cannot use number' "$invalid/integer.ax"
reject unknown 'unknown enum variant' "$invalid/unknown.ax"
reject wrong-type 'argument' "$invalid/wrong-type.ax"
invalid=$fixtures/647-invalid-backed
reject duplicate-value 'duplicate enum backing value' "$invalid/duplicate-value.ax"
reject raw-variable 'cannot use i32' "$invalid/raw-variable.ax"
reject unknown-literal 'assignment type mismatch' "$invalid/unknown-literal.ax"
reject range 'expected an in-range' "$invalid/range.ax"
reject cross-comparison 'invalid enum comparison' "$invalid/cross-comparison.ax"
reject public-name 'public enum variant must start with uppercase' "$invalid/public-name.ax"
reject private-visibility 'private enum' "$invalid/private/main.ax"
reject plain-parse 'invalid arguments to enums.TryParse' "$invalid/plain-parse.ax"
reject wrong-backing 'invalid arguments to enums.IsDefined' "$invalid/wrong-backing.ax"

for program in lang-examples/fibonacci/main.ax lang-examples/wire-interchange/main.ax testdata/m63/634-shared-bodies/main.ax; do
    label=$(basename "$(dirname "$program")")
    "$baseline" build -o "$scratch/$label.m64.axb" "$root/$program"
    "$candidate" build -o "$scratch/$label.axb" "$root/$program"
    cmp "$scratch/$label.m64.axb" "$scratch/$label.axb"
    set --
    if [ "$label" = fibonacci ]; then set -- -- 10; fi
    "$baseline" run "$scratch/$label.m64.axb" "$@" >"$evidence/$label.m64.out"
    "$candidate" run "$scratch/$label.m64.axb" "$@" >"$evidence/$label.out"
    cmp "$evidence/$label.m64.out" "$evidence/$label.out"
    shasum -a 256 "$scratch/$label.axb" | awk '{ print $1 }' >"$evidence/$label.sha256"
done

for change in variant backing transitive; do
    graph=$scratch/$change
    cp -R "$fixtures/644-cache/$change" "$graph"
    AXIOM_COMPILER_CACHE="$graph/cache" "$candidate" check "$graph/main.ax"
    AXIOM_COMPILER_CACHE="$graph/cache" AXIOM_COMPILER_TRACE="$evidence/$change.warm.jsonl" \
        "$candidate" check "$graph/main.ax"
    grep -Fq '/main.ax","analysis":"reused"}' "$evidence/$change.warm.jsonl"
    cp "$graph/changed.ax" "$graph/kinds.ax"
    status=0
    AXIOM_COMPILER_CACHE="$graph/cache" AXIOM_COMPILER_TRACE="$evidence/$change.changed.jsonl" \
        "$candidate" check "$graph/main.ax" 2>"$evidence/$change.changed.err" || status=$?
    [ "$status" -eq 1 ] || fail "cache accepted changed enum $change"
    grep -Fq '/main.ax","analysis":"checked"}' "$evidence/$change.changed.jsonl"
done

project=$scratch/project
cp -R "$fixtures/644-api" "$project"
"$candidate" api emit --view 1 "$project" >"$evidence/api.m65.json"
digest=$(shasum -a 256 "$evidence/api.m65.json" | awk '{ print $1 }')
"$candidate" api check --baseline "$evidence/api.m65.json" --digest "$digest" "$project" \
    >"$evidence/api.same.json"
sed 's/Medium: 10/Medium: 11/' "$project/src/sizing.ax" >"$scratch/changed-sizing.ax"
cp "$scratch/changed-sizing.ax" "$project/src/sizing.ax"
status=0
"$candidate" api check --baseline "$evidence/api.m65.json" --digest "$digest" "$project" \
    >"$evidence/api.changed.json" || status=$?
[ "$status" -eq 1 ] && grep -Fq '"signature-changed"' "$evidence/api.changed.json" || fail 'API allowed a backing-value change'
printf 'PASS M6.5 declarations, backing operations, deterministic ABF, cache, and public API\n'
