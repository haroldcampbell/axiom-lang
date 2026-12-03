#!/bin/sh
set -eu
axiom=$1
root=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d /tmp/axiom-m81.XXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT TERM HUP
"$axiom" build -o "$scratch/pipeline.axb" "$root/testdata/m81/pipeline.ax"
[ "$("$axiom" run "$scratch/pipeline.axb")" = 42 ]
result=0
"$axiom" check "$root/testdata/m81/incompatible.ax" >"$scratch/out" 2>"$scratch/err" || result=$?
[ "$result" -eq 1 ]
grep -Fq 'cannot use i32 as text argument' "$scratch/err"
"$axiom" test --run TestCollectionStages "$root/testdata/regression"
printf 'PASS M8.1 typed collection pipelines\n'
