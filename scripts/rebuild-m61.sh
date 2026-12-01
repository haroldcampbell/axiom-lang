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
manifest=$PWD/toolchain/active-sources.txt
while IFS= read -r record; do
  source=${record%% ->*}
  case "$source" in
    *.ax|toolchain/host-abi.json) ;;
    *) echo "active source has forbidden implementation type: $source" >&2; exit 1 ;;
  esac
  test -f "$source" || { echo "missing active source: $source" >&2; exit 1; }
done < "$manifest"
for required in bootstrap/compiler.ax bootstrap/toolchain.ax bootstrap/tooling.json.ax toolchain/host-abi.json; do
  grep -Fq "$required ->" "$manifest" || { echo "undeclared active source: $required" >&2; exit 1; }
done
mkdir -p "$output/src/stdlib"
"$runner" build -o "$output/compiler.axb" bootstrap/compiler.ax
"$runner" build -o "$output/toolchain.axb" bootstrap/toolchain.ax
sed -n 's/^\(bootstrap\/stdlib\.[^ ]*\.ax\) ->.*/\1/p' "$manifest" | while IFS= read -r source; do
  name=${source#bootstrap/stdlib.}
  cp "$source" "$output/src/stdlib/$name"
done
cp "$manifest" "$output/ACTIVE-SOURCES.txt"
cp toolchain/host-abi.json "$output/HOST-ABI.json"

echo 'rebuilt M6.1 portable toolchain'
