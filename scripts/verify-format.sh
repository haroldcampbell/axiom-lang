#!/bin/sh
set -eu
export LC_ALL=C LANG=C
axiom=$1
root=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d /tmp/axiom-format.XXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT TERM HUP
mkdir "$scratch/project" "$scratch/project/nested"
cp "$root/testdata/m84/compact.ax" "$scratch/project/main.ax"
cp "$root/testdata/m84/compact.ax" "$scratch/project/nested/another.ax"
cp "$scratch/project/main.ax" "$scratch/original"
"$axiom" fmt --stdout "$scratch/project/main.ax" >"$scratch/preview"
cmp "$scratch/original" "$scratch/project/main.ax"
grep -Fq 'return Bump!(41) |> identity' "$scratch/preview"
"$axiom" build -o "$scratch/before.axb" "$scratch/project/main.ax"
result=0
"$axiom" fmt --check "$scratch/project" "$scratch/project/main.ax" >"$scratch/changes" || result=$?
[ "$result" -eq 1 ]
[ "$(wc -l <"$scratch/changes" | tr -d ' ')" -eq 2 ]
"$axiom" fmt "$scratch/project"
cmp "$scratch/preview" "$scratch/project/main.ax"
"$axiom" fmt --check "$scratch/project"
"$axiom" build -o "$scratch/after.axb" "$scratch/project/main.ax"
cmp "$scratch/before.axb" "$scratch/after.axb"
[ "$("$axiom" run "$scratch/after.axb")" = 42 ]

cp "$scratch/original" "$scratch/project/main.ax"
printf 'module main\nfn main() -> i32 { return ) }\n' >"$scratch/project/nested/bad.ax"
result=0
"$axiom" fmt "$scratch/project" >"$scratch/out" 2>"$scratch/err" || result=$?
[ "$result" -eq 2 ]
cmp "$scratch/original" "$scratch/project/main.ax"
printf 'PASS M8.4 directory formatting, preview, idempotence and parity\n'
