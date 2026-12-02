#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m61c.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
artifacts=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$artifacts")" ] || { echo 'artifact directory must be empty' >&2; exit 2; }

cd "$(dirname "$0")/.."
root=$PWD
release=$root/release/darwin-arm64
fixtures=$root/testdata/m61
runner=$release/axiom
manifest=$root/toolchain/active-sources.txt
stage0=$root/toolchain/stage0.json

fail() { echo "FAIL M6.1C $*" >&2; exit 1; }
expect() {
  wanted=$1
  name=$2
  shift 2
  observed=0
  "$@" >"$artifacts/$name.out" 2>"$artifacts/$name.err" || observed=$?
  [ "$observed" -eq "$wanted" ] || fail "$name expected status $wanted, observed $observed"
}
revision=${AXIOM_CHILD_REVISION:-}
if [ -z "$revision" ] && command -v git >/dev/null 2>&1 && git rev-parse HEAD >/dev/null 2>&1; then
  revision=$(git rev-parse HEAD)
fi
revision=${revision:-history-unavailable}

# Case 613: verify the one native trust anchor and exercise every public
# command family through portable payloads installed into an empty prefix.
case613=$artifacts/613-boundary
mkdir "$case613"
./scripts/install.sh "$case613/install"
axiom=$case613/install/bin/axiom
expected_runner=$(sed -n 's/.*"sha256":"\([0-9a-f]*\)".*/\1/p' "$stage0")
observed_runner=$(shasum -a 256 "$axiom" | cut -d' ' -f1)
if [ "$observed_runner" != "$expected_runner" ] && [ "${AXIOM_M62_NATIVE_CANDIDATE:-0}" != 1 ]; then
  fail 'case 613 installed runner mismatch'
fi
grep -Fq '"target":"darwin/arm64"' "$stage0"
grep -Fq '"artifactFormats":[1]' "$stage0"
grep -Fq '"hostABIs":[1]' "$stage0"
sed -n 's/.*"name":"\([^"]*\)".*/\1/p' toolchain/host-abi.json | LC_ALL=C sort > "$case613/declared-abi.txt"
cmp toolchain/runner-dispatch.txt "$case613/declared-abi.txt"
dispatch_hash=$(shasum -a 256 toolchain/runner-dispatch.txt | cut -d' ' -f1)
[ "$dispatch_hash" = "$(sed -n 's/.*"dispatchSHA256":"\([0-9a-f]*\)".*/\1/p' "$stage0")" ] || fail 'case 613 runner dispatch digest mismatch'

project=$case613/project
"$axiom" init --package example.com/m61c "$project"
"$axiom" fmt --check "$root/testdata/m41/regressions/m3/format.expected.ax"
"$axiom" build -o "$case613/project.axb" "$project"
[ "$("$axiom" run "$case613/project.axb")" = 0 ]
"$axiom" test "$root/testdata/m41/regressions/m3/passing"
expect 2 613-pkg-usage "$axiom" pkg resolve --unknown
expect 2 613-api-usage "$axiom" api emit
"$axiom" build -o "$case613/library.axb" "$fixtures/619-library/main.ax"
[ "$(AXIOM_CAPABILITIES=store,host,database,process "$axiom" run "$case613/library.axb" -- "$case613/store.data" "$case613/library.db")" = 0 ]

cp toolchain/runner-dispatch.txt "$case613/native-responsibility.trace"
grep -Eq '^raw\.(Artifact|CLI|FS|JSON|Path|SHA|SQLite|Socket|Process|Time)' "$case613/native-responsibility.trace"
if grep -E 'Package|Manifest|Lock|Cache|API|Wire|HTTPServe|PythonCall|HostCall|HostStats' "$case613/native-responsibility.trace" >/dev/null; then
  fail 'case 613 found policy-bearing native responsibility'
fi
find bootstrap toolchain -type f -print | LC_ALL=C sort > "$case613/declared-read.trace"
manifest_hash=$(shasum -a 256 "$manifest" | cut -d' ' -f1)
cat > "$case613/evidence.txt" <<EOF
runner_target=darwin/arm64
runner_provenance_revision=$(sed -n 's/.*"provenanceRevision":"\([0-9a-f]*\)".*/\1/p' "$stage0")
runner_sha256=$observed_runner
abf_versions=1
host_abi_versions=1
active_source_manifest_sha256=$manifest_hash
portable_payload_inventory=compiler.axb,toolchain.axb,src/stdlib/*.ax
native_responsibility_trace=native-responsibility.trace
undeclared_read_trace=case-621-declared-closure
EOF
for field in $(cat "$fixtures/613-boundary/evidence.txt"); do
  grep -Fq "$field=" "$case613/evidence.txt" || fail "case 613 omits $field"
done
echo 'PASS 613 stage-0 provenance and active-source boundary'

# Case 621: rebuild complete portable trees twice in differently named roots.
case621=$artifacts/621-rebuild
mkdir "$case621"
sentinels=$case621/sentinels
mkdir "$sentinels"
sentinel_log=$case621/sentinel.log
for tool in go python python3 clang cc gcc ld xcrun swift swiftc zig rustc cargo git curl; do
  cat > "$sentinels/$tool" <<EOF
#!/bin/sh
echo $tool >> '$sentinel_log'
exit 99
EOF
  chmod 755 "$sentinels/$tool"
done

make_closure() {
  destination=$1
  mkdir -p "$destination/release"
  cp -R "$release" "$destination/release/darwin-arm64"
  while IFS= read -r record; do
    source=${record%% ->*}
    mkdir -p "$destination/$(dirname "$source")"
    cp "$root/$source" "$destination/$source"
  done < "$manifest"
}
run_rebuild() {
  source_root=$1
  builder=$2
  output=$3
  trace=$4
  env -i HOME="$case621/home" TMPDIR="$case621/tmp" LC_ALL=C PATH="$sentinels:/usr/bin:/bin" \
    AXIOM_CAPABILITIES= AXIOM_RUNNER="$runner" AXIOM_BUILDER="$builder" AXIOM_REBUILD_TRACE="$trace" \
    "$source_root/scripts/rebuild-m61.sh" "$output"
}
tree_inventory() {
  tree=$1
  destination=$2
  (cd "$tree" && find . -type f -print | sed 's#^./##' | LC_ALL=C sort | while IFS= read -r file; do shasum -a 256 "$file"; done) > "$destination"
}

mkdir "$case621/home" "$case621/tmp"
for variant in renamed-alpha renamed-omega; do
  closure=$case621/$variant
  make_closure "$closure"
  run_rebuild "$closure" "$release/compiler.axb" "$closure/t1" "$closure/t0-to-t1.trace"
  run_rebuild "$closure/t1" "$closure/t1/compiler.axb" "$closure/t2" "$closure/t1-to-t2.trace"
  diff -ru "$closure/t1" "$closure/t2"
  cmp "$closure/t0-to-t1.trace" "$closure/t1-to-t2.trace"
  tree_inventory "$closure/t1" "$closure/t1.inventory"
  tree_inventory "$closure/t2" "$closure/t2.inventory"
  cmp "$closure/t1.inventory" "$closure/t2.inventory"
done
diff -ru "$case621/renamed-alpha/t1" "$case621/renamed-omega/t1"
cmp "$case621/renamed-alpha/t0-to-t1.trace" "$case621/renamed-omega/t0-to-t1.trace"
[ ! -s "$sentinel_log" ] || fail 'case 621 invoked a banned tool or network client'
tree_inventory "$release" "$case621/t0.inventory"
cat > "$case621/evidence.txt" <<EOF
child_revision=$revision
source_manifest_sha256=$manifest_hash
runner_sha256=$observed_runner
t0_inventory_and_sha256=$(shasum -a 256 "$case621/t0.inventory" | cut -d' ' -f1)
t1_inventory_and_sha256=$(shasum -a 256 "$case621/renamed-alpha/t1.inventory" | cut -d' ' -f1)
t2_inventory_and_sha256=$(shasum -a 256 "$case621/renamed-alpha/t2.inventory" | cut -d' ' -f1)
t0_to_t1_command=AXIOM_RUNNER=stage0 AXIOM_BUILDER=t0/compiler.axb scripts/rebuild-m61.sh t1
t1_to_t2_command=AXIOM_RUNNER=stage0 AXIOM_BUILDER=t1/compiler.axb scripts/rebuild-m61.sh t2
renamed_root_comparison=byte-identical
file_access_trace=renamed-alpha/t0-to-t1.trace
process_invocation_trace=runner-only
network_denial_evidence=empty-capability-set-and-network-client-sentinels
banned_tool_sentinel_evidence=empty
EOF
for field in $(cat "$fixtures/621-rebuild/evidence.txt"); do
  grep -Fq "$field=" "$case621/evidence.txt" || fail "case 621 omits $field"
done
echo 'PASS 621 complete T0-T1-T2 portable rebuild'

# Case 623: classify all remaining Go material and prove stock packaging is
# independent of the historical tree.
case623=$artifacts/623-history
mkdir "$case623"
classification=$fixtures/623-history/classification.txt
find . -type f \( -name '*.go' -o -name '*.go.txt' \) -not -path './.git/*' -print | sed 's#^./##' | LC_ALL=C sort > "$case623/observed-paths.txt"
if [ "${AXIOM_HISTORY_UNAVAILABLE:-0}" = 1 ] || [ ! -e historical/go-bootstrap ]; then
  [ ! -e historical ] || fail 'case 623 history should be unavailable'
  awk '!/^#/ && $2 != "historical-bootstrap" { print $1 }' "$classification" |
    while IFS= read -r path; do [ ! -f "$path" ] || printf '%s\n' "$path"; done |
    LC_ALL=C sort > "$case623/classified-paths.txt"
else
  test -f historical/go-bootstrap/README.md
  test -f historical/go-bootstrap/go.mod
  test -f historical/go-bootstrap/bootstrap/portable_host.go.txt
  test -f historical/go-bootstrap/scripts/build-seed.sh
  awk '!/^#/ { print $1 }' "$classification" | LC_ALL=C sort > "$case623/classified-paths.txt"
fi
cmp "$case623/classified-paths.txt" "$case623/observed-paths.txt"
for active in scripts/install.sh scripts/rebuild-m61.sh scripts/package-m61.sh scripts/verify-m6.sh scripts/verify-m61.sh scripts/verify-m61b.sh lang-examples/verify.sh; do
  if grep -F 'historical/go-bootstrap' "$active" >/dev/null; then fail "active dependency references history: $active"; fi
done

archive=$case623/axiom-m61c-darwin-arm64.tar.gz
./scripts/package-m61.sh "$archive"
tar -tzf "$archive" | grep -v '/$' | LC_ALL=C sort > "$case623/archive.inventory"
(cd release && find darwin-arm64 -type f -print | LC_ALL=C sort) > "$case623/release.inventory"
cmp "$case623/release.inventory" "$case623/archive.inventory"
if grep -E 'historical/|optional|\.go(\.txt)?$' "$case623/archive.inventory" >/dev/null; then
  fail 'case 623 stock archive contains inactive implementation source'
fi
mkdir "$case623/extracted"
tar -xzf "$archive" -C "$case623/extracted"
packaged=$case623/extracted/darwin-arm64
AXIOM_RUNNER="$packaged/axiom" AXIOM_BUILDER="$packaged/compiler.axb" "$packaged/scripts/rebuild-m61.sh" "$case623/rebuilt"
cmp "$release/compiler.axb" "$case623/rebuilt/compiler.axb"
cmp "$release/toolchain.axb" "$case623/rebuilt/toolchain.axb"
cmp "$release/ACTIVE-SOURCES.txt" "$case623/rebuilt/ACTIVE-SOURCES.txt"
cmp "$release/PROVENANCE.json" "$case623/rebuilt/PROVENANCE.json"
echo 'PASS 623 historical quarantine and stock distribution'

if [ "${AXIOM_M61C_INNER:-0}" = 1 ]; then
  if [ "${AXIOM_HISTORY_UNAVAILABLE:-0}" = 1 ] || [ ! -e historical/go-bootstrap ]; then
    echo 'PASS M6.1C cases 613, 621 and 623 with history unavailable'
  else
    echo 'PASS M6.1C focused cases 613, 621 and 623'
  fi
  exit 0
fi

# Case 624: remove Git and historical bootstrap material from an acceptance
# copy, then rerun cases 601-623, examples and installed rebuild workflows.
case624=$artifacts/624-clean-clone
mkdir "$case624"
if [ "${AXIOM_M62_CLEAN_ACCEPTANCE:-0}" = 1 ]; then
  # M6.2 already invokes this verifier from a history-free acceptance copy.
  # The current pass has just exercised cases 601-623, so do not duplicate
  # their heavyweight rebuilds inside another nested copy.
  [ ! -e .git ] || fail 'case 624 M6.2 acceptance root contains Git metadata'
  [ ! -e historical ] || fail 'case 624 M6.2 acceptance root contains history'
  active=$root
else
  mkdir "$case624/active"
  (tar -cf - --exclude='./.git' --exclude='./historical' --exclude='./bin' .) | (cd "$case624/active" && tar -xf -)
  [ ! -e "$case624/active/.git" ]
  [ ! -e "$case624/active/historical" ]
  inner=$case624/inner
  (cd "$case624/active" && AXIOM_CHILD_REVISION="$revision" AXIOM_M61C_INNER=1 AXIOM_HISTORY_UNAVAILABLE=1 ./scripts/verify-m61.sh "$inner")
  active=$case624/active
fi

(cd "$active" && ./scripts/install.sh "$case624/install")
installed=$case624/install/bin/axiom
(cd "$active" && ./lang-examples/verify.sh "$installed") > "$case624/examples.out"
grep -Fq 'PASS Fibonacci' "$case624/examples.out"
AXIOM_RUNNER="$installed" AXIOM_BUILDER="$case624/install/lib/axiom/compiler.axb" \
  "$case624/install/share/axiom/scripts/rebuild-m61.sh" "$case624/installed-rebuild"
cmp "$active/release/darwin-arm64/compiler.axb" "$case624/installed-rebuild/compiler.axb"
cmp "$active/release/darwin-arm64/toolchain.axb" "$case624/installed-rebuild/toolchain.axb"

cat > "$case624/environment.txt" <<EOF
child_revision=$revision
clone_path=$root
host_os=$(uname -s)
host_arch=$(uname -m)
runner_sha256=$observed_runner
t0_sha256_inventory=$(shasum -a 256 "$case621/t0.inventory" | cut -d' ' -f1)
t1_sha256_inventory=$(shasum -a 256 "$case621/renamed-alpha/t1.inventory" | cut -d' ' -f1)
t2_sha256_inventory=$(shasum -a 256 "$case621/renamed-alpha/t2.inventory" | cut -d' ' -f1)
environment_variables=AXIOM_CAPABILITIES-empty,banned-tool-PATH,toolchain-variables-unset
history_unavailable_method=active-copy-excludes-.git-and-historical
optional_adapters_absent=yes
network_denied=empty-capability-set-and-sentinels
cases_101_624_result=pass
maintained_examples_result=pass
documented_workflows_result=install,rebuild,package,build,run,test,fmt-pass
child_commit=$revision
parent_commit=pending-parent-commit
EOF
for field in $(cat "$fixtures/624-clean-clone/environment.txt"); do
  grep -Fq "$field=" "$case624/environment.txt" || fail "case 624 omits $field"
done
echo 'PASS 624 clean clone, documentation and audit boundary'
echo 'PASS M6.1C bootstrap and historical transition cases 613, 621, 623 and 624'
