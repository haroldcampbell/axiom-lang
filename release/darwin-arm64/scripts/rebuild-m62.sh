#!/bin/sh
set -eu

mode=distribution
case "${1:-}" in
  --runner) mode=runner; shift ;;
  --native) mode=native; shift ;;
esac
if [ "$#" -ne 1 ] || [ -z "$1" ] || [ "${1#--}" != "$1" ]; then
  echo 'usage: scripts/rebuild-m62.sh [--runner|--native] EMPTY_OUTPUT_DIRECTORY' >&2
  exit 2
fi

mkdir -p "$1"
output=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$output")" ] || { echo 'output directory must be empty' >&2; exit 2; }

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
root=$(cd "$script_dir/.." && pwd -P)
if [ -x "$root/release/darwin-arm64/axiom" ]; then
  release=$root/release/darwin-arm64
elif [ -x "$root/axiom" ]; then
  release=$root
else
  release=
fi
runner=${AXIOM_RUNNER:-${release:+$release/axiom}}
compiler=${AXIOM_BUILDER:-${release:+$release/compiler.axb}}
test -x "$runner"
test -f "$compiler"
test -f "$root/bootstrap/native.backend.ax"
test -f "$root/bootstrap/native.runner.ax"
# The rebuilt runners have no standard library beside them.
export AXIOM_STDLIB="$root/bootstrap/stdlib"

scratch_parent=${TMPDIR:-/tmp}
scratch=$(mktemp -d "$scratch_parent/axiom-m62-rebuild.XXXXXX")
child_pid=
trace=${AXIOM_NATIVE_REBUILD_TRACE:-/dev/null}
: > "$trace"
file_hash() { shasum -a 256 "$1" | cut -d' ' -f1; }
cleanup() {
  if [ -n "$child_pid" ]; then
    kill -TERM "$child_pid" 2>/dev/null || true
    wait "$child_pid" 2>/dev/null || true
  fi
  chmod -R u+w "$scratch" 2>/dev/null || true
  rm -rf "$scratch"
}
trap cleanup EXIT HUP INT TERM

printf 'input-runner %s\ninput-compiler %s\n' "$(file_hash "$runner")" "$(file_hash "$compiler")" >> "$trace"
# The retained compiler may emit the preceding generation. Build one stage-0
# backend and compiler that its runner can execute, then use that compiler to
# emit generation-current G1 payloads before switching to the new runner.
"$runner" run "$compiler" -- build -o "$scratch/backend-stage0.axb" "$root/bootstrap/native.backend.ax"
"$runner" run "$compiler" -- build -o "$scratch/compiler-stage0.axb" "$root/bootstrap/compiler.ax"
"$runner" run "$scratch/compiler-stage0.axb" -- build -o "$scratch/backend-g1.axb" "$root/bootstrap/native.backend.ax"
"$runner" run "$scratch/compiler-stage0.axb" -- build -o "$scratch/compiler-g1.axb" "$root/bootstrap/compiler.ax"
"$runner" run "$scratch/compiler-stage0.axb" -- build -o "$scratch/runner-g1.axb" "$root/bootstrap/native.runner.ax"
"$runner" run "$scratch/backend-stage0.axb" -- build -o "$scratch/r1" "$scratch/runner-g1.axb"

observed=0
"$scratch/r1" --native-self-test || observed=$?
[ "$observed" -eq 42 ] || { echo "rebuild: R1 self-test returned $observed" >&2; exit 1; }
if [ "$mode" = runner ]; then
  cp "$scratch/r1" "$output/axiom"
  printf 'r1 %s\n' "$(file_hash "$scratch/r1")" >> "$trace"
  echo 'rebuilt development native runner'
  exit 0
fi

"$scratch/r1" run "$scratch/compiler-g1.axb" -- build -o "$scratch/backend-g2.axb" "$root/bootstrap/native.backend.ax"
"$scratch/r1" run "$scratch/compiler-g1.axb" -- build -o "$scratch/compiler-g2.axb" "$root/bootstrap/compiler.ax"
"$scratch/r1" run "$scratch/compiler-g2.axb" -- build -o "$scratch/runner-g2.axb" "$root/bootstrap/native.runner.ax"
cmp "$scratch/backend-g1.axb" "$scratch/backend-g2.axb"
cmp "$scratch/compiler-g1.axb" "$scratch/compiler-g2.axb"
cmp "$scratch/runner-g1.axb" "$scratch/runner-g2.axb"
"$scratch/r1" run "$scratch/backend-g2.axb" -- build -o "$scratch/r2" "$scratch/runner-g2.axb"
cmp "$scratch/r1" "$scratch/r2"

r1_hash=$(file_hash "$scratch/r1")
printf 'backend-payload %s\nrunner-payload %s\nr1 %s\nr2 %s\n' \
	"$(file_hash "$scratch/backend-g2.axb")" "$(file_hash "$scratch/runner-g2.axb")" "$r1_hash" "$(file_hash "$scratch/r2")" >> "$trace"
if [ "$mode" = native ]; then
  cp "$scratch/r1" "$output/axiom"
  echo 'verified native self-rebuild (R1 and R2)'
  exit 0
fi
printf 'portable-builder %s\n' "$(file_hash "$scratch/compiler-g1.axb")" >> "$trace"
AXIOM_RUNNER="$scratch/r1" AXIOM_BUILDER="$scratch/compiler-g1.axb" AXIOM_EXPECTED_RUNNER_SHA256="$r1_hash" \
  "$root/scripts/rebuild-m61.sh" "$scratch/portable"
cp -R "$scratch/portable/." "$output/"
cp "$scratch/r1" "$output/axiom"
chmod 755 "$output/axiom" "$output/scripts/rebuild-m61.sh" "$output/scripts/rebuild-m62.sh"
(cd "$output" && find . -type f ! -name SHA256SUMS -print | sed 's#^./##' | LC_ALL=C sort | while IFS= read -r path; do shasum -a 256 "$path"; done > SHA256SUMS)

echo 'rebuilt M6.2 native runner and portable toolchain'
