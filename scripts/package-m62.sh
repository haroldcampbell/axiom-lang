#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/package-m62.sh OUTPUT.tar.gz' >&2
  exit 2
fi

export LC_ALL=C TZ=UTC COPYFILE_DISABLE=1
cd "$(dirname "$0")/.."
case "$1" in
  /*) output=$1 ;;
  *) output=$PWD/$1 ;;
esac
test ! -e "$output"
work=$(mktemp -d "$(dirname "$output")/.axiom-package.XXXXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' HUP INT TERM
cp -Rp release/darwin-arm64 "$work/"
(cd "$work/darwin-arm64" && shasum -a 256 -c SHA256SUMS >/dev/null)
(cd "$work" && find darwin-arm64 -print > members && sort members -o members &&
  find darwin-arm64 -exec touch -h -t 197001010000.00 {} + &&
  tar --format ustar --no-recursion --uid 0 --gid 0 --uname root --gname wheel -cf candidate.tar -T members)
gzip -n -c "$work/candidate.tar" > "$work/candidate.tar.gz"
ln "$work/candidate.tar.gz" "$output"
