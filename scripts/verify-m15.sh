#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo 'usage: scripts/verify-m15.sh AXIOM EMPTY_EVIDENCE_DIRECTORY' >&2
  exit 2
fi

axiom=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
mkdir -p "$2"
evidence=$(cd "$2" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
fixtures=$root/testdata/m15
m14=$root/testdata/m14
m4=$root/testdata/m41/regressions/m4
work=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m15-cases.XXXXXX")
cleanup() { rm -rf "$work"; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

fail() { echo "FAIL M15 $*" >&2; exit 1; }

build_rejection() {
  label=$1
  diagnostic=$2
  shift 2
  status=0
  "$axiom" build -o "$work/$label.axb" "$@" > "$evidence/$label.out" 2> "$evidence/$label.err" || status=$?
  [ "$status" = 1 ] && [ ! -e "$work/$label.axb" ] &&
    grep -Fq "$diagnostic" "$evidence/$label.err" || {
      sed -n '1,40p' "$evidence/$label.err" >&2
      fail "$label returned $status or published an artifact"
    }
}

run_for_42() {
  label=$1
  shift
  "$axiom" build -o "$work/$label.axb" "$@"
  "$axiom" run "$work/$label.axb" > "$evidence/$label.run"
  [ "$(sed -n '1p' "$evidence/$label.run")" = 42 ] || fail "$label did not run for 42"
}

stage_repository() (
  repo=$1
  shift
  mkdir -p "$repo/payloads/sha256"
  printf '%s' '{"packages":[' > "$repo/snapshot.json"
  separator=
  for producer do
    api=$("$axiom" api emit --view 1 "$producer") || exit 1
    digest=$(printf '%s\n' "$api" | sed -n 's/.*"payloadDigest":"\([0-9a-f]*\)".*/\1/p')
    package=$(printf '%s\n' "$api" | sed -n 's/.*"package":"\([^"]*\)".*/\1/p')
    release=$(printf '%s\n' "$api" | sed -n 's/.*"release":"\([^"]*\)".*/\1/p')
    [ "${#digest}" = 64 ] && [ -n "$package" ] && [ -n "$release" ] ||
      fail "could not read package identity for $producer"
    printf '%s{"digest":"%s","package":"%s","release":"%s"}' "$separator" "$digest" "$package" "$release" >> "$repo/snapshot.json"
    cp -R "$producer" "$repo/payloads/sha256/$digest"
    separator=,
  done
  printf '%s\n' '],"schema":1}' >> "$repo/snapshot.json"
)

# 1501. Reproduce the historical split and exercise private sibling calls.
cp -R "$m14/producer/2.0.0" "$work/split"
source=$work/split/src/answer.ax
sed -n '1,/^fn hidden/ { /^fn hidden/d; p; }' "$source" > "$work/answer.ax"
sed -n '/^fn Answer/p' "$source" >> "$work/answer.ax"
printf 'module answer\n\n' > "$work/split/src/helpers.ax"
sed -n '/^fn hidden/p; /^fn Internal/p' "$source" >> "$work/split/src/helpers.ax"
printf 'module answer\n\n' > "$work/split/src/double.ax"
sed -n '/^fn Double/p' "$source" >> "$work/split/src/double.ax"
mv "$work/answer.ax" "$source"

for layout in original adapted; do
  producer=$m4/producer/2.0.0
  if [ "$layout" = adapted ]; then producer=$work/split; fi
  repo=$work/$layout-repository
  cache=$work/$layout-cache
  stage_repository "$repo" "$producer"
  cp "$repo/snapshot.json" "$evidence/1501-$layout-snapshot.json"
  digest=$(sed -n 's/.*"digest":"\([0-9a-f]*\)".*/\1/p' "$repo/snapshot.json")
  for view in 1 2; do
    cp -R "$m14/consumer/view-$view" "$work/$layout-view-$view"
    "$axiom" pkg resolve --repo "$repo" --cache "$cache" "$work/$layout-view-$view"
    grep -Fq "\"digest\":\"$digest\"" "$work/$layout-view-$view/axiom.lock" || fail 'different producer digest'
    cp "$work/$layout-view-$view/axiom.lock" "$evidence/1501-$layout-view-$view.lock"
  done
  cmp "$work/$layout-view-1/src/main.ax" "$work/$layout-view-2/src/main.ax"
  build_rejection "1501-$layout-hidden" 'example.axiom/answer@2.0.0 view 1 does not export answer.Double' \
    --locked --offline --cache "$cache" "$work/$layout-view-1"
  run_for_42 "1501-$layout-visible" --locked --offline --cache "$cache" "$work/$layout-view-2"
done

# 1502. The split entry and nested namespace load once and emit in stable order.
mkdir -p "$work/local/src/math" "$work/reversed/src/math"
cp "$fixtures/local/axiom.json" "$work/local/"
cp "$fixtures/local/axiom.json" "$work/reversed/"
for file in helper.ax main.ax math/increment.ax math/value.ax; do
  cp "$fixtures/local/src/$file" "$work/local/src/$file"
done
for file in math/value.ax math/increment.ax main.ax helper.ax; do
  cp "$fixtures/local/src/$file" "$work/reversed/src/$file"
done
for layout in local reversed; do
  mkdir -p "$work/$layout/src/decoy"
  printf '%s\n' 'module demo.math' 'fn AddTwo(number i32) -> i32 { return 0 }' > "$work/$layout/src/decoy/value.ax"
done
run_for_42 1502-local "$work/local"
run_for_42 1502-reversed "$work/reversed"
cmp "$work/1502-local.axb" "$work/1502-reversed.axb"

# 1503. Duplicate diagnostics use the contributing source and stable order.
for layout in local reversed; do
  printf '\nfn AddTwo(number i32) -> i32 { return number }\n' >> "$work/$layout/src/math/value.ax"
  build_rejection "1503-$layout" 'src/math/value.ax:9:4: AX102: duplicate declaration AddTwo' "$work/$layout"
done

# 1504. A sibling's import participates in namespace cycle detection.
cp -R "$fixtures/local" "$work/cycle"
mkdir -p "$work/cycle/src/extra"
printf '%s\n' 'module demo.extra' 'use demo.math' 'fn Extra() -> i32 { return 42 }' > "$work/cycle/src/extra/value.ax"
awk 'NR == 1 { print; print "use demo.extra"; next } { print }' "$fixtures/local/src/math/value.ax" > "$work/cycle/src/math/value.ax"
build_rejection 1504-cycle 'AX104: import cycle' "$work/cycle"

# 1505. Real alias bindings lower to source functions. Misses fail at the callee.
cp -R "$m14/consumer/alias" "$work/alias"
"$axiom" pkg resolve --repo "$work/adapted-repository" --cache "$work/adapted-cache" "$work/alias"
run_for_42 1505-alias --locked --offline --cache "$work/adapted-cache" "$work/alias"
sed 's/math.Double/math.Missing/' "$m14/consumer/alias/src/main.ax" > "$work/alias/src/main.ax"
build_rejection 1505-missing 'AX102: unresolved dependency call math.Missing in example.axiom/answer@2.0.0 view 2' \
  --locked --offline --cache "$work/adapted-cache" "$work/alias"

# 1506. The same guard applies to the importing package on a transitive edge.
cp -R "$m14/transitive/middle" "$work/middle"
sed 's/"leaf": /"numbers": /' "$m14/transitive/middle/axiom.json" > "$work/middle/axiom.json"
sed 's/use leaf/use numbers/; s/leaf.Double/numbers.Missing/' "$m14/transitive/middle/src/middle.ax" > "$work/middle/src/middle.ax"
stage_repository "$work/transitive-repository" "$m14/transitive/leaf" "$work/middle"
cp -R "$m14/transitive/client" "$work/client"
"$axiom" pkg resolve --repo "$work/transitive-repository" --cache "$work/transitive-cache" "$work/client"
build_rejection 1506-transitive 'AX102: unresolved dependency call numbers.Missing in example.axiom/leaf@1.0.0 view 1' \
  --locked --offline --cache "$work/transitive-cache" "$work/client"

echo 'PASS M15 cases 1501–1506 split-source package namespaces and dependency calls'
