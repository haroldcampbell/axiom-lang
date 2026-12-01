#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/package-m61.sh OUTPUT.tar.gz' >&2
  exit 2
fi

cd "$(dirname "$0")/.."
(cd release/darwin-arm64 && shasum -a 256 -c SHA256SUMS >/dev/null)
case "$1" in
  /*) output=$1 ;;
  *) output=$PWD/$1 ;;
esac
test ! -e "$output"
COPYFILE_DISABLE=1 tar -czf "$output" -C release darwin-arm64
