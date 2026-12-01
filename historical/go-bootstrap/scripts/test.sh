#!/bin/sh
set -eu

: "${AXIOM_GO:?set AXIOM_GO to the absolute private Go executable path}"
case "$AXIOM_GO" in
  /*) ;;
  *) echo "AXIOM_GO must be absolute" >&2; exit 2 ;;
esac

export GOEXPERIMENT="${GOEXPERIMENT:-enums}"
export GOTOOLCHAIN=local

"$(dirname "$0")/verify-toolchain.sh"
"$AXIOM_GO" test ./...
