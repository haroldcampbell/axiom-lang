#!/bin/sh
set -eu

test_host=false
if [ "${1:-}" = "--test-host" ]; then
  test_host=true
  shift
fi
if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/build-seed.sh [--test-host] OUTPUT' >&2
  exit 2
fi

case "$1" in
  /*) output=$1 ;;
  *) output=$PWD/$1 ;;
esac
export GOEXPERIMENT= GOTOOLCHAIN=local GOWORK=off
export GOOS=darwin GOARCH=arm64 CGO_ENABLED=1 GOFLAGS=
cd "$(dirname "$0")/.."
host_test_source=$PWD/bootstrap/runtime_test.go.txt
if [ "${AXIOM_TRANSITION_SEED:-0}" != 1 ]; then
  ./scripts/verify-toolchain.sh
fi
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 2' HUP INT TERM
mkdir -p "$scratch/payload/compiler" "$scratch/internal/compiler" "$scratch/payload/portable" "$scratch/internal/portable" "$scratch/payload/src/stdlib" "$scratch/modules/syntax"
cp bootstrap/runtime.go.txt "$scratch/main.go"
cp bootstrap/runtime.go.txt "$scratch/payload/runtime.go.txt"
cp bootstrap/legacy_frontend.go.txt "$scratch/legacy_frontend.go"
"${AXIOM_BOOTSTRAP_RUNNER:-release/darwin-arm64/axiom}" build -o "$scratch/payload/compiler.axb" bootstrap/compiler.ax
"${AXIOM_BOOTSTRAP_RUNNER:-release/darwin-arm64/axiom}" build -o "$scratch/payload/toolchain.axb" bootstrap/toolchain.ax
for source in bootstrap/stdlib.*.ax; do
  name=${source#bootstrap/stdlib.}
  cp "$source" "$scratch/payload/src/stdlib/$name"
done
for component in format testing packages package_source package_api ergonomics init portable_host; do
  cp "bootstrap/$component.go.txt" "$scratch/$component.go"
  cp "bootstrap/$component.go.txt" "$scratch/payload/$component.go.txt"
done
for file in internal/portable/*.go; do
  case "$file" in
    *_test.go) continue ;;
  esac
  cp "$file" "$scratch/payload/portable/"
  cp "$file" "$scratch/internal/portable/"
done
cp -R stdlib "$scratch/payload/stdlib"
cp -R stdlib "$scratch/stdlib"
cp go.mod "$scratch/"
for file in internal/compiler/*.go; do
  case "$file" in
    *_test.go) continue ;;
  esac
  cp "$file" "$scratch/payload/compiler/"
  cp "$file" "$scratch/internal/compiler/"
done
"$AXIOM_GO" build -o "$scratch/bridge" ./bootstrap/bridge
"$scratch/bridge" syntax bootstrap/syntax.ax "$scratch/modules/syntax/source.go"
cd "$scratch"
"$AXIOM_GO" build -o "$output" .
if "$test_host"; then
  cp "$host_test_source" runtime_test.go
  "$AXIOM_GO" test -v
fi
