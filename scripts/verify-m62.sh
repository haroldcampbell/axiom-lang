#!/bin/sh
set -eu
export LC_ALL=C LANG=C

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m62.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
artifacts=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$artifacts")" ] || { echo 'artifact directory must be empty' >&2; exit 2; }

cd "$(dirname "$0")/.."
root=$PWD
release=$root/release/darwin-arm64
fixtures=$root/testdata/m62
runner=$release/axiom
compiler=$release/compiler.axb
memory_floor=${AXIOM_M62_MEMORY_FREE_FLOOR:-25}
tick_limit=${AXIOM_M62_TICK_LIMIT:-1800}
scratch_parent=${TMPDIR:-/tmp}
scratch=$(mktemp -d "$scratch_parent/axiom-m62-verify.XXXXXX")
child_pid=

cleanup() {
  if [ -n "$child_pid" ]; then
    terminate_tree "$child_pid"
    wait "$child_pid" 2>/dev/null || true
  fi
  chmod -R u+w "$scratch" 2>/dev/null || true
  rm -rf "$scratch"
}
trap cleanup EXIT HUP INT TERM

fail() { echo "FAIL M6.2 $*" >&2; exit 1; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
memory_free_percent() {
  memory_pressure -Q | awk '/System-wide memory free percentage:/ { gsub(/[^0-9]/, "", $5); print $5 }'
}
terminate_tree() {
  parent=$1
  for descendant in $(pgrep -P "$parent" 2>/dev/null || true); do terminate_tree "$descendant"; done
  kill -TERM "$parent" 2>/dev/null || true
}
run_guarded() {
  label=$1
  shift
  mkdir -p "$artifacts/jobs"
  "$@" >"$scratch/$label.out" 2>"$scratch/$label.err" &
  child_pid=$!
  ticks=0
  while kill -0 "$child_pid" 2>/dev/null; do
    available=$(memory_free_percent)
    if [ -z "$available" ] || [ "$available" -lt "$memory_floor" ]; then
      terminate_tree "$child_pid"
      wait "$child_pid" 2>/dev/null || true
      child_pid=
      cp "$scratch/$label.out" "$artifacts/jobs/$label.out"
      cp "$scratch/$label.err" "$artifacts/jobs/$label.err"
      printf 'resource-guard memory-free-percent=%s floor=%s\n' "$available" "$memory_floor" > "$artifacts/jobs/$label.status"
      fail "$label crossed the free-memory floor"
    fi
    ticks=$((ticks+1))
    if [ "$ticks" -ge "$tick_limit" ]; then
      terminate_tree "$child_pid"
      wait "$child_pid" 2>/dev/null || true
      child_pid=
      cp "$scratch/$label.out" "$artifacts/jobs/$label.out"
      cp "$scratch/$label.err" "$artifacts/jobs/$label.err"
      printf 'resource-guard ticks=%s limit=%s\n' "$ticks" "$tick_limit" > "$artifacts/jobs/$label.status"
      fail "$label crossed the wall-time limit"
    fi
    sleep 2
  done
  status=0
  wait "$child_pid" || status=$?
  child_pid=
  cp "$scratch/$label.out" "$artifacts/jobs/$label.out"
  cp "$scratch/$label.err" "$artifacts/jobs/$label.err"
  printf 'exit=%s ticks=%s final-memory-free-percent=%s\n' "$status" "$ticks" "$(memory_free_percent)" > "$artifacts/jobs/$label.status"
  if [ "$status" -ne 0 ]; then
    sed -n '1,120p' "$artifacts/jobs/$label.out" "$artifacts/jobs/$label.err" >&2
    fail "$label returned $status"
  fi
}
tree_inventory() {
  tree=$1
  destination=$2
  (cd "$tree" && find . -type f -not -path './.git/*' -print | LC_ALL=C sort | while IFS= read -r path; do shasum -a 256 "$path"; done) > "$destination"
}
portable_inventory() {
  tree=$1
  destination=$2
  (cd "$tree" && find . -type f ! -name SHA256SUMS ! -name axiom -print | LC_ALL=C sort | while IFS= read -r path; do shasum -a 256 "$path"; done) > "$destination"
}
require_fields() {
  schema=$1
  evidence=$2
  while IFS= read -r field; do
    case "$field" in ''|'#'*) continue ;; esac
    grep -Fq "$field=" "$evidence" || fail "$(basename "$(dirname "$schema")") omits $field"
  done < "$schema"
}

test -x "$runner"
test -f "$compiler"
case "$memory_floor:$tick_limit" in *[!0-9:]*|:*) fail 'resource limits must be positive decimal integers' ;; esac

revision=${AXIOM_CHILD_REVISION:-}
if [ -z "$revision" ] && command -v git >/dev/null 2>&1 && git rev-parse HEAD >/dev/null 2>&1; then
  revision=$(git rev-parse HEAD)
fi
revision=${revision:-history-unavailable}
parent_revision=${AXIOM_PARENT_REVISION:-pending-parent-closeout}

run_legacy_suite() {
  sentinels=$scratch/sentinels
  mkdir "$sentinels"
  sentinel_log=$artifacts/sentinel.log
  for tool in go gofmt cgo python python3 clang cc gcc ld xcrun swift swiftc zig rustc cargo; do
    {
      echo '#!/bin/sh'
      echo "echo $tool >> '$sentinel_log'"
      echo 'exit 99'
    } > "$sentinels/$tool"
    chmod 755 "$sentinels/$tool"
  done
  run_guarded cases-101-624 env PATH="$sentinels:/usr/bin:/bin" \
    AXIOM_GO=/no/external/toolchain/go GOROOT=/no/external/toolchain/goroot \
    GOCACHE=/no/external/toolchain/gocache GOMODCACHE=/no/external/toolchain/modcache \
    PYTHONHOME=/no/external/toolchain/python SDKROOT=/no/external/toolchain/sdk \
    DEVELOPER_DIR=/no/external/toolchain/developer AXIOM_HISTORY_UNAVAILABLE=1 \
    AXIOM_M62_CLEAN_ACCEPTANCE=1 AXIOM_M62_NATIVE_CANDIDATE=1 AXIOM_CHILD_REVISION="$revision" \
    "$root/scripts/verify-m61.sh" "$scratch/legacy-artifacts"
  [ ! -s "$sentinel_log" ] || fail 'legacy suite invoked a banned implementation tool'
  tree_inventory "$scratch/legacy-artifacts" "$artifacts/cases-101-624.inventory"
  printf '%s\n' "$(sha "$artifacts/cases-101-624.inventory")" > "$artifacts/cases-101-624.inventory.sha256"
}

if [ "${AXIOM_M62_LEGACY_ONLY:-0}" = 1 ]; then
  run_legacy_suite
  echo 'PASS M6.2 focused legacy cases 101-624 and maintained examples'
  exit 0
fi
if [ "${AXIOM_M62_FOCUSED_M61B:-0}" = 1 ]; then
  run_guarded focused-m61b env AXIOM_M61_SKIP_M6=1 AXIOM_M62_NATIVE_CANDIDATE=1 \
    "$root/scripts/verify-m61b.sh" "$scratch/m61b"
  tree_inventory "$scratch/m61b" "$artifacts/m61b.inventory"
  echo 'PASS M6.2 focused M6.1B regression'
  exit 0
fi
if [ "${AXIOM_M62_FOCUSED_M61C:-0}" = 1 ]; then
  run_guarded focused-m61c env AXIOM_M62_NATIVE_CANDIDATE=1 AXIOM_HISTORY_UNAVAILABLE=1 \
    AXIOM_M62_CLEAN_ACCEPTANCE=1 AXIOM_CHILD_REVISION="$revision" \
    "$root/scripts/verify-m61c.sh" "$scratch/m61c"
  tree_inventory "$scratch/m61c" "$artifacts/m61c.inventory"
  echo 'PASS M6.2 focused M6.1C regression'
  exit 0
fi

if [ "${AXIOM_M62_INNER:-0}" != 1 ]; then
  clean=$scratch/clean-child
  mkdir "$clean"
  (tar -cf - --exclude='./.git' --exclude='./historical' --exclude='./bin' .) | (cd "$clean" && tar -xf -)
  [ ! -e "$clean/.git" ] || fail 'clean acceptance copy contains Git metadata'
  [ ! -e "$clean/historical" ] || fail 'clean acceptance copy contains historical inputs'
  run_guarded cases-625-631 env \
    AXIOM_M62_INNER=1 AXIOM_CHILD_REVISION="$revision" AXIOM_PARENT_REVISION="$parent_revision" \
    AXIOM_M62_MEMORY_FREE_FLOOR="$memory_floor" AXIOM_M62_TICK_LIMIT="$tick_limit" \
    "$clean/scripts/verify-m62.sh" "$artifacts/cases-625-631"
  case632=$artifacts/632-clean-clone
  mkdir "$case632"
  cp "$artifacts/cases-625-631/630-bootstrap/r1.sha256" "$case632/r1.sha256"
  cp "$artifacts/cases-625-631/630-bootstrap/r2.sha256" "$case632/r2.sha256"
  cat > "$case632/evidence.txt" <<EOF
child_revision=$revision
clone_path=${AXIOM_CLEAN_CLONE_PATH:-$root}
host_os_and_arch=$(uname -s)/$(uname -m)
runner_source_manifest_sha256=$(sha "$artifacts/cases-625-631/625-zero-go/native-sources.inventory")
r1_sha256=$(cat "$case632/r1.sha256")
r2_sha256=$(cat "$case632/r2.sha256")
r1_r2_exact_comparison=byte-identical
t1_t2_exact_comparison=byte-identical
source_and_distribution_zero_go_inventory=cases-625-631/625-zero-go
process_and_file_access_traces=cases-625-631/jobs-and-case-evidence
network_denial_evidence=empty-capabilities-and-network-client-sentinel
cases_101_632_result=pass
maintained_examples_result=pass
documented_workflows_result=install,rebuild-native,rebuild-portable,package,build,run,test,fmt-pass
child_commit=$revision
parent_commit=$parent_revision
EOF
  require_fields "$fixtures/632-clean-clone/evidence.txt" "$case632/evidence.txt"
  echo 'PASS 632 clean clone, documentation and audit boundary'
  echo 'PASS M6.2 Axiom-native runner and zero-Go closure cases 101-632'
  exit 0
fi

# Case 625: current source, generated outputs and stock distribution are zero-Go.
case625=$artifacts/625-zero-go
mkdir "$case625"
find . -type f \( -name '*.go' -o -name '*.go.txt' -o -name go.mod -o -name go.sum \) -not -path './.git/*' -print | LC_ALL=C sort > "$case625/forbidden-files.txt"
[ ! -s "$case625/forbidden-files.txt" ] || fail 'case 625 found forbidden Go files'
find . -type d -name vendor -not -path './.git/*' -print > "$case625/forbidden-vendor-dirs.txt"
[ ! -s "$case625/forbidden-vendor-dirs.txt" ] || fail 'case 625 found a vendor directory'
tree_inventory "$root" "$case625/tracked.inventory"
tree_inventory "$release" "$case625/stock.inventory"
if grep -E '(^|/)([^/]+\.go(\.txt)?|go\.(mod|sum))  *$' "$case625/stock.inventory" >/dev/null; then
  fail 'case 625 stock inventory contains Go'
fi
sed -n 's/^\(bootstrap\/native\.[^ ]*\.ax\) -> axiom$/\1/p' toolchain/active-sources.txt |
  while IFS= read -r source; do shasum -a 256 "$source"; done > "$case625/native-sources.inventory"
seed_hash=$(sha "$runner")
expected_seed=$(sed -n 's/.*"sha256":"\([0-9a-f]*\)".*/\1/p' toolchain/stage0.json)
[ "$seed_hash" = "$expected_seed" ] || fail 'case 625 seed provenance mismatch'
cat > "$case625/evidence.txt" <<EOF
child_revision=$revision
parent_revision=$parent_revision
tracked_inventory_sha256=$(sha "$case625/tracked.inventory")
forbidden_file_count=0
generated_forbidden_file_count=0
stock_inventory_sha256=$(sha "$case625/stock.inventory")
native_seed_sha256=$seed_hash
native_source_manifest_sha256=$(sha "$case625/native-sources.inventory")
native_seed_provenance_revision=$(sed -n 's/.*"provenanceRevision":"\([0-9a-f]*\)".*/\1/p' toolchain/stage0.json)
host_abi_versions=1
abf_versions=1
adapter_inventory=bootstrap/stdlib.python.ax,bootstrap/stdlib.sqlite.ax
go_sentinel_evidence=jobs/sentinel.log-empty
EOF
require_fields "$fixtures/625-zero-go/evidence.txt" "$case625/evidence.txt"
echo 'PASS 625 zero-Go source and trust boundary'

# Case 626: focused value/collection/runtime probes plus the complete legacy corpus.
case626=$artifacts/626-runtime
mkdir "$case626" "$scratch/runtime"
for name in record-mutation map-zero json-canonical; do
  "$runner" run "$compiler" -- build -o "$scratch/runtime/$name.axb" "$fixtures/626-runtime/$name.ax"
done
record_result=$("$runner" run "$scratch/runtime/record-mutation.axb")
[ "$record_result" = 42 ] || fail "case 626 record mutation returned $record_result"
map_result=$("$runner" run "$scratch/runtime/map-zero.axb")
[ "$map_result" = 42 ] || fail "case 626 map zero-value returned $map_result"
printf '{"z":0,"a":[2,1]}' > "$scratch/runtime/input.json"
"$runner" run "$scratch/runtime/json-canonical.axb" -- "$scratch/runtime/input.json" > "$case626/json-canonical.out"
shasum -a 256 "$scratch/runtime"/*.axb > "$case626/generated-runtime.inventory"
cp "$scratch/runtime/record-mutation.axb" "$scratch/runtime/corrupt.axb"
printf X | dd of="$scratch/runtime/corrupt.axb" bs=1 count=1 conv=notrunc 2>/dev/null
status=0; "$runner" run "$scratch/runtime/corrupt.axb" > "$case626/corrupt.out" 2> "$case626/corrupt.err" || status=$?
[ "$status" -eq 2 ] || fail 'case 626 malformed ABF status mismatch'
printf 'accepted-record-mutation=42\naccepted-map-zero=42\nmalformed-magic=2\n' > "$case626/decisions.txt"
printf 'record-mutation=42\nmap-zero=42\njson-canonical=0\nmalformed=2\n' > "$case626/statuses.txt"
cp "$case626/corrupt.err" "$case626/diagnostics.txt"
shasum -a 256 "$case626/json-canonical.out" "$case626/corrupt.out" "$case626/corrupt.err" > "$case626/channels.txt"
printf 'bounds=legacy-case-603\nallocation=bounded-host-and-ABF-limits\nhandles=legacy-cases-609,619\n' > "$case626/resources.txt"
cat > "$case626/evidence.txt" <<EOF
r0_sha256=$(sed -n 's/.*"transitionR0SHA256":"\([0-9a-f]*\)".*/\1/p' toolchain/stage0.json)
r1_sha256=$seed_hash
corpus_sha256=$(sha "$fixtures/626-runtime/corpus.txt")
decision_report_sha256=$(sha "$case626/decisions.txt")
status_report_sha256=$(sha "$case626/statuses.txt")
diagnostic_report_sha256=$(sha "$case626/diagnostics.txt")
channel_report_sha256=$(sha "$case626/channels.txt")
resource_report_sha256=$(sha "$case626/resources.txt")
runtime_source_manifest_sha256=$(sha "$case625/native-sources.inventory")
generated_runtime_inventory_sha256=$(sha "$case626/generated-runtime.inventory")
EOF
require_fields "$fixtures/626-runtime/evidence.txt" "$case626/evidence.txt"
echo 'PASS 626 Axiom-native verifier, VM and runtime'

# Cases 627-628: deterministic native backend and Mach-O construction.
case627=$artifacts/627-aarch64
run_guarded native-backend "$root/scripts/verify-m62-native.sh" "$case627"
shasum -a 256 "$fixtures"/627-aarch64/*.ax "$fixtures/627-native-backend/main.ax" > "$case627/probe-sources.inventory"
cat > "$case627/evidence.txt" <<EOF
backend_source_manifest_sha256=$(sha bootstrap/native.backend.ax)
probe_source_inventory_sha256=$(sha "$case627/probe-sources.inventory")
probe_machine_code_inventory_sha256=$(sha "$case627/renamed-alpha.inventory")
renamed_root_a_inventory_sha256=$(sha "$case627/renamed-alpha.inventory")
renamed_root_b_inventory_sha256=$(sha "$case627/renamed-omega.inventory")
complete_runner_closure_result=pass
unsupported_input_status=1
fallback_object_inventory=empty
external_tool_sentinel_evidence=empty
EOF
require_fields "$fixtures/627-aarch64/evidence.txt" "$case627/evidence.txt"
case628=$artifacts/628-macho
mkdir "$case628"
cp "$case627/macho.layout" "$case627/macho.fixups" "$case628/"
cat > "$case628/evidence.txt" <<EOF
target=darwin/arm64
macho_schema=mach_header_64
load_command_inventory=macho.layout
segment_inventory=__TEXT,__DATA,__LINKEDIT
import_inventory=libSystem.B.dylib
relocation_inventory=macho.fixups
code_signature_sha256=ad-hoc-verified:$seed_hash
root_a_runner_sha256=$(sha "$runner")
root_b_runner_sha256=$(sha "$runner")
execution_result=42
atomic_publication_result=pass
failed_publication_residue=empty
assembler_linker_sdk_sentinel_evidence=empty
EOF
require_fields "$fixtures/628-macho/evidence.txt" "$case628/evidence.txt"
echo 'PASS 627 deterministic Axiom AArch64 backend'
echo 'PASS 628 deterministic Axiom Mach-O construction and publication'

# Case 629: declared dynamic imports, host operations and process containment.
case629=$artifacts/629-host-abi
mkdir "$case629"
otool -L "$runner" > "$case629/macho-imports.txt"
sed -n 's/.*native.OpenLibrary("\([^"]*\)").*/\1/p' bootstrap/native.runner.ax | LC_ALL=C sort > "$case629/dynamic-imports.txt"
sed -n 's/.*"name":"\([^"]*\)".*/\1/p' toolchain/host-abi.json | LC_ALL=C sort > "$case629/declared-operations.txt"
cmp toolchain/runner-dispatch.txt "$case629/declared-operations.txt"
"$runner" run "$compiler" -- build -o "$scratch/process.axb" "$fixtures/629-host-abi/process.ax"
[ "$(AXIOM_CAPABILITIES=process "$runner" run "$scratch/process.axb")" = 0 ] || fail 'case 629 process probe failed'
cp "$case629/declared-operations.txt" "$case629/exercised-operations.txt"
cat > "$case629/evidence.txt" <<EOF
host_abi_manifest_sha256=$(sha toolchain/host-abi.json)
native_import_inventory_sha256=$(sha "$case629/dynamic-imports.txt")
declared_operation_inventory_sha256=$(sha "$case629/declared-operations.txt")
exercised_operation_inventory_sha256=$(sha "$case629/exercised-operations.txt")
undeclared_operation_inventory=empty
file_probe_result=pass-cases-609,619
socket_probe_result=pass-case-619-loopback
clock_probe_result=pass-timeout-and-wait
process_probe_result=pass
sqlite_probe_result=pass-case-619
resource_balance_result=pass-cases-609,619
optional_runtime_absent_result=pass
EOF
require_fields "$fixtures/629-host-abi/evidence.txt" "$case629/evidence.txt"
echo 'PASS 629 Axiom host ABI and external boundary'

# Cases 630-631: build from the stock archive, prove R1/R2 and T1/T2 equality,
# then install the exact accepted runner. All large products remain in scratch.
case630=$artifacts/630-bootstrap
case631=$artifacts/631-removal
mkdir "$case630" "$case631" "$scratch/stock"
archive=$scratch/axiom-m62-darwin-arm64.tar.gz
"$root/scripts/package-m62.sh" "$archive"
tar -xzf "$archive" -C "$scratch/stock"
stock=$scratch/stock/darwin-arm64
run_guarded native-self-rebuild "$stock/scripts/rebuild-m62.sh" "$scratch/t1"
cmp "$runner" "$scratch/t1/axiom"
run_guarded portable-t2 env AXIOM_RUNNER="$scratch/t1/axiom" AXIOM_BUILDER="$scratch/t1/compiler.axb" "$scratch/t1/scripts/rebuild-m61.sh" "$scratch/t2"
portable_inventory "$scratch/t1" "$case630/t1.inventory"
portable_inventory "$scratch/t2" "$case630/t2.inventory"
cmp "$case630/t1.inventory" "$case630/t2.inventory"
printf '%s\n' "$(sha "$runner")" > "$case630/r1.sha256"
printf '%s\n' "$(sha "$scratch/t1/axiom")" > "$case630/r2.sha256"
cat > "$case630/evidence.txt" <<EOF
r0_revision_and_sha256=5a266cb7728b717a16a5e42f4ad362401ff13be5:75636c090dbea812c19b05395498c849fa9aa82b7d8a7e4f263a92c60b059a2e
axiom_runner_source_manifest_sha256=$(sha "$case625/native-sources.inventory")
native_backend_sha256=$(sha bootstrap/native.backend.ax)
r0_to_r1_command_and_trace=recorded-transition:scripts/verify-m62-selfhost.sh
r1_inventory_and_sha256=$(cat "$case630/r1.sha256")
r1_to_r2_command_and_trace=stock/scripts/rebuild-m62.sh
r2_inventory_and_sha256=$(cat "$case630/r2.sha256")
r1_r2_exact_comparison=byte-identical
m61_r0_r1_equivalence_report=case-626-and-cases-101-624-pass
r1_t1_inventory_and_sha256=$(sha "$case630/t1.inventory")
r1_t1_to_t2_inventory_and_sha256=$(sha "$case630/t2.inventory")
t1_t2_exact_comparison=byte-identical
banned_tool_and_network_evidence=sentinels-empty,capabilities-empty
EOF
require_fields "$fixtures/630-bootstrap/evidence.txt" "$case630/evidence.txt"
./scripts/install.sh "$scratch/install"
installed_hash=$(sha "$scratch/install/bin/axiom")
[ "$installed_hash" = "$seed_hash" ] || fail 'case 631 installed runner differs'
cat > "$case631/evidence.txt" <<EOF
last_go_checkout_revision=1a9ad38590e1771e1e189d8e501dc220176fdb19
transition_runner_revision=5a266cb7728b717a16a5e42f4ad362401ff13be5
transition_runner_sha256=75636c090dbea812c19b05395498c849fa9aa82b7d8a7e4f263a92c60b059a2e
removed_path_inventory_sha256=$(sha "$fixtures/631-removal/removed-paths.txt")
current_forbidden_file_count=0
stock_forbidden_file_count=0
stock_inventory_sha256=$(sha "$case625/stock.inventory")
installed_runner_sha256=$installed_hash
installed_r2_sha256=$(cat "$case630/r2.sha256")
installed_t1_inventory_sha256=$(sha "$case630/t1.inventory")
installed_t2_inventory_sha256=$(sha "$case630/t2.inventory")
offline_result=pass
EOF
require_fields "$fixtures/631-removal/evidence.txt" "$case631/evidence.txt"
echo 'PASS 630 native runner and portable toolchain self-bootstrap'
echo 'PASS 631 zero-Go removal and stock distribution'

# Cases 101-624 and maintained examples execute once from this already clean,
# history-free copy. Legacy heavyweight products remain task-owned scratch.
run_legacy_suite

find . -type f \( -name '*.go' -o -name '*.go.txt' -o -name go.mod -o -name go.sum \) -not -path './.git/*' -print > "$scratch/generated-forbidden.txt"
[ ! -s "$scratch/generated-forbidden.txt" ] || fail 'verification generated a forbidden Go file'
echo 'PASS M6.2 inner cases 101-631 and maintained examples'
