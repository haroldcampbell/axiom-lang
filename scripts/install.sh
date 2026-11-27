#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/install.sh PREFIX' >&2
  exit 2
fi
mkdir -p "$1/bin"
prefix=$(cd "$1" && pwd)
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 2' HUP INT TERM
export GOEXPERIMENT=enums GOTOOLCHAIN=local
./scripts/build-seed.sh "$scratch/seed"
"$scratch/seed" build -o "$prefix/bin/axiom" bootstrap/compiler.ax
