#!/bin/bash
set -eu
set -m
export LC_ALL=C LANG=C

if [ "$#" -lt 3 ] || [ "$#" -gt 4 ]; then
  echo 'usage: bash scripts/benchmark-m63.sh TOOLCHAIN_CHECKOUT EMPTY_EVIDENCE_DIR REVISION [WORKLOAD_CHECKOUT]' >&2
  exit 2
fi
root=$(cd "$1" && pwd -P)
mkdir -p "$2"
evidence=$(cd "$2" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
revision=$3
workloads=$(cd "${4:-$root}" && pwd -P)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m63-bench.XXXXXX")
job=

stop_job() {
  if [ -n "$job" ]; then
    kill -TERM -- "-$job" 2>/dev/null || true
    wait "$job" 2>/dev/null || true
    job=
  fi
}

cleanup() {
  stop_job
  rm -rf -- "$scratch"
}
trap cleanup EXIT
trap 'printf "interrupted\n" > "$evidence/interrupted.status"; exit 130' INT TERM HUP

guarded_sample() {
  local label=$1
  shift
  local started=$SECONDS
  local available status=0
  /usr/bin/time -l "$@" >"$evidence/$label.out" 2>"$evidence/$label.time" &
  job=$!
  while kill -0 "$job" 2>/dev/null; do
    available=$(memory_pressure -Q | awk '/System-wide memory free percentage:/ { gsub(/%/, "", $5); print $5 }')
    if [ -z "$available" ] || [ "$available" -lt 25 ] || [ "$((SECONDS-started))" -ge 180 ]; then
      printf 'resource guard: memory=%s%% elapsed=%ss\n' "$available" "$((SECONDS-started))" >"$evidence/$label.status"
      stop_job
      return 1
    fi
    sleep 1
  done
  wait "$job" || status=$?
  job=
  printf 'exit=%s\n' "$status" >"$evidence/$label.status"
  [ "$status" -eq 0 ]
  grep -q 'maximum resident set size$' "$evidence/$label.time"
}

unset AXIOM_STDLIB AXIOM_COMPILER_CACHE AXIOM_COMPILER_TRACE AXIOM_INSTALL_RUNNER
prefix=$scratch/prefix
"$root/scripts/install.sh" "$prefix"
axiom=$prefix/bin/axiom
{
  printf 'revision=%s\n' "$revision"
  uname -smrv
  sysctl -n hw.model hw.memsize
  sw_vers
  printf 'Fresh process and destination each run. Default OS file cache, no flush or discarded warmups.\n'
  printf 'Resource guard: 25%% free-memory floor and 180s per sample.\n'
  shasum -a 256 "$axiom" "$prefix/lib/axiom/compiler.axb" "$prefix/lib/axiom/toolchain.axb"
} >"$evidence/provenance.txt"
printf 'workload\tcommand\tsample\treal_s\tuser_s\tsys_s\tpeak_rss_bytes\n' >"$evidence/samples.tsv"
for workload in fibonacci wire-interchange compiler; do
  case "$workload" in
    compiler) source=$workloads/bootstrap/compiler.ax ;;
    *) source=$workloads/lang-examples/$workload/main.ax ;;
  esac
  shasum -a 256 "$source" >>"$evidence/provenance.txt"
  for trial in 1 2 3 4 5; do
    for command in check build; do
      label=$workload-$command-$trial
      output=$scratch/$label.axb
      args=("$source")
      if [ "$command" = build ]; then args=(-o "$output" "$source"); fi
      printf '%s %s %s\n' "$axiom" "$command" "${args[*]}" >>"$evidence/commands.txt"
      guarded_sample "$label" "$axiom" "$command" "${args[@]}"
      awk -v w="$workload" -v c="$command" -v s="$trial" '
        $2 == "real" { real=$1; user=$3; sys=$5 }
        /maximum resident set size$/ { rss=$1 }
        END { if (real == "" || rss == "") exit 1; printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", w,c,s,real,user,sys,rss }
      ' "$evidence/$label.time" >>"$evidence/samples.tsv"
      if [ "$command" = build ]; then unlink "$output"; fi
    done
  done
done
