#!/bin/sh
set -eu
export LC_ALL=C LANG=C
axiom=$1
root=$(cd "$(dirname "$0")/.." && pwd)
fixtures=$root/testdata/m82
scratch=$(mktemp -d /tmp/axiom-m82.XXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT TERM HUP

status() {
    expected=$1
    shift
    result=0
    "$@" >"$scratch/out" 2>"$scratch/err" || result=$?
    if [ "$result" -ne "$expected" ]; then
        cat "$scratch/out" "$scratch/err" >&2
        printf 'Expected exit %s, got %s\n' "$expected" "$result" >&2
        return 1
    fi
}

for mode in json-v1 json rich; do
    status 1 env AXIOM_DIAGNOSTIC_FORMAT=$mode "$axiom" check "$fixtures/820-formats/syntax.ax"
    test ! -s "$scratch/out"
    status 0 env AXIOM_DIAGNOSTIC_FORMAT=$mode "$axiom" build -o "$scratch/$mode.axb" "$fixtures/820-formats/valid.ax"
    test ! -s "$scratch/err"
done
cmp "$scratch/json-v1.axb" "$scratch/json.axb"
cmp "$scratch/json-v1.axb" "$scratch/rich.axb"
status 1 env AXIOM_DIAGNOSTIC_FORMAT=json-v1 "$axiom" build -o "$scratch/rejected.axb" "$fixtures/820-formats/syntax.ax"
grep -Fq '"kind":"source.error"' "$scratch/err"
test ! -e "$scratch/rejected.axb"
printf 'existing output\n' >"$scratch/existing.axb"
status 1 env AXIOM_DIAGNOSTIC_FORMAT=json-v1 "$axiom" build -o "$scratch/existing.axb" "$fixtures/820-formats/syntax.ax"
grep -Fxq 'existing output' "$scratch/existing.axb"
status 2 env AXIOM_DIAGNOSTIC_FORMAT=json-v1 "$axiom" build

argument=$fixtures/821-argument
status 1 env AXIOM_DIAGNOSTIC_FORMAT=json-v1 "$axiom" check "$argument/main.ax"
grep -Fq '"kind":"type.argument"' "$scratch/err"
grep -Fq '"expectedType":"text","actualType":"i32","argumentIndex":1' "$scratch/err"
grep -Eq '"path":"[^"]+/labels.ax","start":[0-9]+,"end":[0-9]+' "$scratch/err"
cp "$scratch/err" "$scratch/first"
status 1 env AXIOM_DIAGNOSTIC_FORMAT=json-v1 "$axiom" check "$argument/main.ax"
cmp "$scratch/first" "$scratch/err"
status 1 env AXIOM_DIAGNOSTIC_FORMAT=rich "$axiom" check "$argument/main.ax"
grep -Fq 'parameter value declared here' "$scratch/err"
grep -Fq '^^^^^' "$scratch/err"
mkdir "$scratch/crlf"
awk '{printf "%s\r\n",$0}' "$argument/main.ax" >"$scratch/crlf/main.ax"
cp "$argument/labels.ax" "$scratch/crlf/"
status 1 env AXIOM_DIAGNOSTIC_FORMAT=json-v1 "$axiom" check "$scratch/crlf/main.ax"
grep -Fq '"start":130,"end":135' "$scratch/err"
status 0 "$axiom" build -o "$scratch/fixed.axb" "$argument/fixed.ax"
[ "$("$axiom" run "$scratch/fixed.axb")" = 42 ]

for kind in return condition; do
    status 1 env AXIOM_DIAGNOSTIC_FORMAT=json-v1 "$axiom" check "$fixtures/822-guidance/wrong-$kind.ax"
    grep -Fq "\"kind\":\"type.$kind\"" "$scratch/err"
done
grep -Fq '"hints":["Use an explicit comparison to produce a bool."]' "$scratch/err"

"$axiom" test "$fixtures/823-parse"
"$axiom" build -o "$scratch/read-count.axb" "$fixtures/824-cli/read-count.ax"
status 0 "$axiom" run "$scratch/read-count.axb" -- 0
grep -Fxq 'count = 0' "$scratch/out"
status 1 "$axiom" run "$scratch/read-count.axb" -- abc
grep -Fxq 'expected a decimal integer' "$scratch/err"
test ! -s "$scratch/out"
status 1 "$axiom" run "$scratch/read-count.axb" -- 2147483648
grep -Fxq 'integer out of i32 range' "$scratch/err"
test ! -s "$scratch/out"
status 2 "$axiom" run "$scratch/read-count.axb"
printf 'PASS M8.2 structured diagnostics and explicit runtime failures\n'
