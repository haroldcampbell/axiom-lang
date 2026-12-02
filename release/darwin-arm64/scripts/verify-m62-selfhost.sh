#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m62-selfhost.sh EMPTY_EVIDENCE_DIR' >&2
  exit 2
fi

mkdir -p "$1"
evidence=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }

cd "$(dirname "$0")/.."
root=$PWD
r0=${AXIOM_R0:-$root/release/darwin-arm64/axiom}
compiler=${AXIOM_BUILDER:-$root/release/darwin-arm64/compiler.axb}
memory_floor=${AXIOM_M62_MEMORY_FREE_FLOOR:-25}
tick_limit=${AXIOM_M62_TICK_LIMIT:-600}

test -x "$r0"
test -f "$compiler"
case "$memory_floor:$tick_limit" in
  *[!0-9:]*|:*) echo 'resource limits must be positive decimal integers' >&2; exit 2 ;;
esac

scratch_parent=${TMPDIR:-/tmp}
scratch=$(mktemp -d "$scratch_parent/axiom-m62-selfhost.XXXXXX")
child_pid=
cleanup() {
  if [ -n "$child_pid" ]; then
    kill -TERM "$child_pid" 2>/dev/null || true
    wait "$child_pid" 2>/dev/null || true
  fi
  chmod -R u+w "$scratch" 2>/dev/null || true
  rm -rf "$scratch"
}
trap cleanup EXIT HUP INT TERM

fail() { echo "FAIL M6.2 self-host: $*" >&2; exit 1; }

memory_free_percent() {
  memory_pressure -Q | awk '/System-wide memory free percentage:/ { gsub(/[^0-9]/, "", $5); print $5 }'
}

run_guarded() {
  label=$1
  shift
  "$@" >"$scratch/$label.out" 2>"$scratch/$label.err" &
  child_pid=$!
  ticks=0
  while kill -0 "$child_pid" 2>/dev/null; do
    available=$(memory_free_percent)
    if [ -z "$available" ] || [ "$available" -lt "$memory_floor" ]; then
      echo "resource guard: $label memory_free_percent=$available floor=$memory_floor" > "$evidence/$label.resource"
      kill -TERM "$child_pid" 2>/dev/null || true
      wait "$child_pid" 2>/dev/null || true
      child_pid=
      cp "$scratch/$label.out" "$evidence/$label.out"
      cp "$scratch/$label.err" "$evidence/$label.err"
      fail "$label crossed the free-memory floor"
    fi
    ticks=$((ticks+1))
    if [ "$ticks" -ge "$tick_limit" ]; then
      echo "resource guard: $label ticks=$ticks limit=$tick_limit" > "$evidence/$label.resource"
      kill -TERM "$child_pid" 2>/dev/null || true
      wait "$child_pid" 2>/dev/null || true
      child_pid=
      cp "$scratch/$label.out" "$evidence/$label.out"
      cp "$scratch/$label.err" "$evidence/$label.err"
      fail "$label crossed the wall-time limit"
    fi
    sleep 2
  done
  observed=0
  wait "$child_pid" || observed=$?
  child_pid=
  if [ "$observed" -ne 0 ]; then
    cp "$scratch/$label.out" "$evidence/$label.out"
    cp "$scratch/$label.err" "$evidence/$label.err"
    fail "$label returned $observed"
  fi
  printf '%s ticks=%s final_memory_free_percent=%s\n' "$label" "$ticks" "$(memory_free_percent)" >> "$evidence/resources.txt"
}

"$r0" run "$compiler" -- build -o "$scratch/backend-r0.axb" "$root/bootstrap/native.backend.ax"
"$r0" run "$compiler" -- build -o "$scratch/runner-r0.axb" "$root/bootstrap/native.runner.ax"
"$r0" run "$scratch/backend-r0.axb" -- build -o "$scratch/r1" "$scratch/runner-r0.axb"

observed=0
"$scratch/r1" --native-self-test || observed=$?
[ "$observed" -eq 42 ] || fail "R1 self-test returned $observed"

run_guarded backend-r1 "$scratch/r1" run "$compiler" -- build -o "$scratch/backend-r1.axb" "$root/bootstrap/native.backend.ax"
cmp "$scratch/backend-r0.axb" "$scratch/backend-r1.axb" || fail 'R0/R1 backend ABFs differ'

run_guarded runner-r1 "$scratch/r1" run "$compiler" -- build -o "$scratch/runner-r1.axb" "$root/bootstrap/native.runner.ax"
cmp "$scratch/runner-r0.axb" "$scratch/runner-r1.axb" || fail 'R0/R1 runner ABFs differ'

run_guarded r2 "$scratch/r1" run "$scratch/backend-r1.axb" -- build -o "$scratch/r2" "$scratch/runner-r1.axb"
cmp "$scratch/r1" "$scratch/r2" || fail 'R1/R2 native executables differ'

{
  printf 'r0 '
  shasum -a 256 "$r0"
  printf 'backend-r0 '
  shasum -a 256 "$scratch/backend-r0.axb"
  printf 'backend-r1 '
  shasum -a 256 "$scratch/backend-r1.axb"
  printf 'runner-r0 '
  shasum -a 256 "$scratch/runner-r0.axb"
  printf 'runner-r1 '
  shasum -a 256 "$scratch/runner-r1.axb"
  printf 'r1 '
  shasum -a 256 "$scratch/r1"
  printf 'r2 '
  shasum -a 256 "$scratch/r2"
} > "$evidence/sha256.txt"

{
  printf 'r0=%s\n' "$r0"
  printf 'compiler=%s\n' "$compiler"
  printf 'memory_free_floor_percent=%s\n' "$memory_floor"
  printf 'tick_limit=%s\n' "$tick_limit"
  printf 'backend_source=%s\n' "$root/bootstrap/native.backend.ax"
  printf 'runner_source=%s\n' "$root/bootstrap/native.runner.ax"
} > "$evidence/commands.env"

printf 'PASS 630 R0 -> R1 -> byte-identical R2 native self-host\n'
