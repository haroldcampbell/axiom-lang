#!/bin/sh
set -eu
export LC_ALL=C LANG=C

if [ "$#" -ne 1 ]; then
    echo 'usage: sh scripts/verify-m8.sh AXIOM' >&2
    exit 2
fi
axiom=$1
root=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d /tmp/axiom-m8.XXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT TERM HUP

compile() {
    if [ -n "${AXIOM_TEST_COMPILER:-}" ]; then
        "$axiom" run "$AXIOM_TEST_COMPILER" -- "$@"
    else
        "$axiom" "$@"
    fi
}

for example in quote expansion/main; do
    source=$root/testdata/m8/$example.ax
    compile build -o "$scratch/check.axb" "$source"
    compile build -o "$scratch/repeat.axb" "$source"
    cmp "$scratch/check.axb" "$scratch/repeat.axb"
    [ "$("$axiom" run "$scratch/check.axb")" = 42 ]
    mv "$scratch/check.axb" "$scratch/$(basename "$example").axb"
    rm "$scratch/repeat.axb"
done

reject() {
    result=0
    AXIOM_COMPILER_CACHE="$scratch/cache" compile check "$root/testdata/m8/$1.ax" >"$scratch/out" 2>"$scratch/err" || result=$?
    if [ "$result" -ne 1 ] || ! grep -Fq "$2" "$scratch/err"; then
        cat "$scratch/out" "$scratch/err" >&2
        return 1
    fi
}
reject invalid 'logical operator requires bool'
reject misplaced-splice 'splice expects a macro template parameter'
reject bad-splice 'macro result requires bool'
reject bad-argument 'macro argument requires i32'
reject recursive 'macro expansion limit exceeded'
printf 'PASS M8 typed quotation and bounded hygienic expansion\n'
