#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/rebuild-m61.sh EMPTY_OUTPUT_DIRECTORY' >&2
  exit 2
fi
mkdir -p "$1"
output=$(cd "$1" && pwd)
[ -z "$(ls -A "$output")" ] || { echo 'output directory must be empty' >&2; exit 2; }

cd "$(dirname "$0")/.."
runner=$PWD/release/darwin-arm64/axiom
test -x "$runner"
mkdir -p "$output/src/stdlib"
"$runner" build -o "$output/compiler.axb" bootstrap/compiler.ax
"$runner" build -o "$output/toolchain.axb" bootstrap/toolchain.ax
for source in bootstrap/stdlib.*.ax; do
  name=${source#bootstrap/stdlib.}
  cp "$source" "$output/src/stdlib/$name"
done
cp toolchain/active-sources.txt "$output/active-sources.txt"

echo 'rebuilt M6.1 portable toolchain'
