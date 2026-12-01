#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m2.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
artifacts=$(cd "$1" && pwd)
if [ -n "$(ls -A "$artifacts")" ]; then
  echo 'artifact directory must be empty' >&2
  exit 2
fi

cd "$(dirname "$0")/.."
export GOEXPERIMENT=enums GOTOOLCHAIN=local
AXIOM_M2_ARTIFACTS= ./scripts/test.sh
./scripts/build-seed.sh --test-host "$artifacts/seed"
"$artifacts/seed" build -o "$artifacts/a1" bootstrap/compiler.ax
"$artifacts/a1" build -o "$artifacts/a2" bootstrap/compiler.ax
AXIOM_M2_ARTIFACTS="$artifacts" "$AXIOM_GO" test -count=1 -v ./bootstrap/conformance
shasum -a 256 "$artifacts/seed" "$artifacts/a1" "$artifacts/a2"
