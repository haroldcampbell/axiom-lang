#!/bin/sh
set -eu

: "${AXIOM_GO:?set AXIOM_GO to the absolute private Go executable path}"
case "$AXIOM_GO" in
  /*) ;;
  *) echo "AXIOM_GO must be absolute" >&2; exit 2 ;;
esac

export GOEXPERIMENT=enums
export GOTOOLCHAIN=local

version=$("$AXIOM_GO" version)
case "$version" in
  *go1.28-devel_20481875f68*X:enums*darwin/arm64*) ;;
  *) echo "unexpected private Go version: $version" >&2; exit 2 ;;
esac

goroot=$("$AXIOM_GO" env GOROOT)
experiment=$("$AXIOM_GO" env GOEXPERIMENT)
selection=$("$AXIOM_GO" env GOTOOLCHAIN)
test "$experiment" = enums
test "$selection" = local

source_revision=$(git -C "$goroot" rev-parse HEAD)
test "$source_revision" = 20481875f68f3e40b8105d75be3f61b5cba824a1
test -z "$(git -C "$goroot" status --short)"

printf '%s\n' "$version"
printf 'GOROOT=%s\nsource=%s\nGOEXPERIMENT=%s\nGOTOOLCHAIN=%s\n' \
  "$goroot" "$source_revision" "$experiment" "$selection"
