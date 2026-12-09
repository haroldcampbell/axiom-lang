#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/install.sh PREFIX' >&2
  exit 2
fi
mkdir -p "$1/bin"
prefix=$(CDPATH= cd -- "$1" && pwd -P)
release=
if [ -n "${AXIOM_RELEASE_DIR:-}" ]; then
  release=$(CDPATH= cd -- "$AXIOM_RELEASE_DIR" && pwd -P)
fi
CDPATH= cd -- "$(dirname "$0")/.."
release=${release:-$PWD/release/darwin-arm64}
if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
  echo 'install: the M6 prebuilt distribution supports darwin/arm64' >&2
  exit 2
fi
(cd "$release" && shasum -a 256 -c SHA256SUMS >/dev/null)
runner_source=${AXIOM_INSTALL_RUNNER:-$release/axiom}
test -x "$runner_source"
mkdir -p "$prefix/lib/axiom/src/stdlib" "$prefix/share/axiom"
cp "$runner_source" "$prefix/bin/axiom"
cp "$release/compiler.axb" "$prefix/lib/axiom/compiler.axb"
cp "$release/toolchain.axb" "$prefix/lib/axiom/toolchain.axb"
cp "$release/src/stdlib/"*.ax "$prefix/lib/axiom/src/stdlib/"
cp "$release/VERSION.json" "$release/PROVENANCE.md" "$release/PROVENANCE.json" "$release/LICENSE-NOTICE" "$release/ACTIVE-SOURCES.txt" "$release/HOST-ABI.json" "$prefix/share/axiom/"
cp -R "$release/bootstrap" "$release/scripts" "$release/toolchain" "$prefix/share/axiom/"
chmod 755 "$prefix/bin/axiom"
chmod 755 "$prefix/share/axiom/scripts/rebuild-m61.sh"
chmod 755 "$prefix/share/axiom/scripts/rebuild-m62.sh"
