#!/bin/sh
set -eu

usage() {
  echo 'usage: sh scripts/local-release.sh retain ID QUALIFIED_DISTRIBUTION [PRIVATE_VSIX]' >&2
  echo '       sh scripts/local-release.sh activate ID' >&2
  exit 2
}

fail() { printf 'local-release: %s\n' "$*" >&2; exit 1; }

case "${1:-}" in
  retain) [ "$#" -eq 3 ] || [ "$#" -eq 4 ] || usage ;;
  activate) [ "$#" -eq 2 ] || usage ;;
  *) usage ;;
esac
action=$1
id=$2
case "$id" in
  ''|[!a-z0-9]*|*[!a-z0-9._-]*) usage ;;
esac
[ "${#id}" -le 128 ] || usage

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
release=$root/release
versions=$release/versions
version=$versions/$id
current=$release/current
[ ! -L "$release" ] && [ ! -L "$versions" ] || fail 'release and versions must be local directories'
mkdir -p "$versions"
lock=$versions/.local-release.lock
mkdir "$lock" || fail 'another local-release operation holds the lock'

work=
cleanup() {
  if [ -n "$work" ]; then rm -rf "$work"; fi
  rmdir "$lock"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
work=$(mktemp -d "$versions/.stage.XXXXXX")
export LC_ALL=C

smoke() {
  runner=$1
  status=0
  "$runner" --native-self-test || status=$?
  [ "$status" -eq 42 ] || fail "native self-test returned $status"
  "$runner" build -o "$work/smoke.axb" "$root/testdata/m33/direct.ax"
  result=$("$runner" run "$work/smoke.axb")
  [ "$result" = 42 ] || fail "build/run smoke check returned: $result"
}

if [ "$action" = retain ]; then
  [ ! -e "$version" ] && [ ! -L "$version" ] || fail "release $id already exists"
  dist=$(CDPATH= cd -- "$3" && pwd -P) || fail "distribution not found: $3"
  AXIOM_RELEASE_DIR="$dist" AXIOM_INSTALL_RUNNER="$dist/axiom" \
    sh "$root/scripts/install.sh" "$work/install"
  printf '%s' "$id" > "$work/install/share/axiom/RELEASE-ID"
  if [ "$#" -eq 4 ]; then
    vsix_name=${4##*/}
    case "$vsix_name" in
      [!a-zA-Z0-9]*|*[!a-zA-Z0-9._-]*) fail "invalid VSIX filename: $vsix_name" ;;
      *.vsix) ;;
      *) fail 'expected a .vsix file' ;;
    esac
    vsix_dir=$(CDPATH= cd -- "$(dirname "$4")" && pwd -P) || fail "VSIX not found: $4"
    [ -f "$vsix_dir/$vsix_name" ] || fail "VSIX not found: $4"
    mkdir -p "$work/install/share/axiom/editors"
    cp "$vsix_dir/$vsix_name" "$work/install/share/axiom/editors/$vsix_name"
  fi
  smoke "$work/install/bin/axiom"
  (
    cd "$work/install"
    find bin lib share -type f -print > "$work/files"
    sort "$work/files" > "$work/sorted"
    while IFS= read -r file; do shasum -a 256 "$file"; done < "$work/sorted" > SHA256SUMS
  )
  mv -h "$work/install" "$version"
  printf 'Retained %s\n' "$version"
else
  [ -d "$version" ] && [ ! -L "$version" ] || fail "release $id is missing"
  [ ! -e "$current" ] || [ -L "$current" ] || fail 'release/current is occupied by a file or directory'
  (cd "$version" && shasum -a 256 -c SHA256SUMS >/dev/null)
  ln -s "$version" "$work/probe"
  smoke "$work/probe/bin/axiom"
  ln -s "versions/$id" "$work/current"
  mv -fh "$work/current" "$current"
  printf '%s -> versions/%s\n' "$current" "$id"
fi
