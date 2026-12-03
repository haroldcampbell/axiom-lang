#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m61.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
artifacts=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$artifacts")" ] || { echo 'artifact directory must be empty' >&2; exit 2; }

cd "$(dirname "$0")/.."
root=$PWD
fixtures=$root/testdata/m61
release=$root/release/darwin-arm64

fail() { echo "FAIL M6.1 $*" >&2; exit 1; }
service_pid=
cleanup_service() {
  if [ -n "$service_pid" ]; then
    kill -TERM "$service_pid" 2>/dev/null || true
    wait "$service_pid" 2>/dev/null || true
    service_pid=
  fi
}
trap cleanup_service EXIT HUP INT TERM
expect() {
  wanted=$1
  name=$2
  shift 2
  status=0
  "$@" >"$artifacts/$name.out" 2>"$artifacts/$name.err" || status=$?
  [ "$status" -eq "$wanted" ] || {
    sed -n '1,40p' "$artifacts/$name.out" "$artifacts/$name.err" >&2
    fail "$name expected status $wanted, observed $status"
  }
}

m6_completed_here=false
if [ "${AXIOM_M61_SKIP_M6:-0}" != 1 ]; then
  ./scripts/verify-m6.sh "$artifacts/m6"
  # Case 622 retains the same M6 corpus.  Record it once per verifier run and
  # tell the nested M6.1B phase not to spend a second high-memory pass on the
  # identical suite.
  m6_completed_here=true
fi
./scripts/install.sh "$artifacts/install"
axiom=$artifacts/install/bin/axiom

# Case 618: package resolution, locked/offline builds and API policy execute
# through the portable tooling payload with no package/API native operation.
case618=$artifacts/618-tooling
mkdir -p "$case618/repository/payloads/sha256" "$case618/cache"
cp "$fixtures/618-tooling/repository/snapshot.json" "$case618/repository/snapshot.json"
digest=85289542c65c59560b97db77659f94f662725e259048d1e03ee76e8df45e511b
cp -R "$fixtures/618-tooling/producer" "$case618/repository/payloads/sha256/$digest"
cp -R "$fixtures/618-tooling/client" "$case618/client"
shasum -a 256 "$fixtures/618-tooling/client/src/main.ax" > "$case618/client-source-provenance.sha256"
sed '1s/^module client$/module main/' "$case618/client/src/main.ax" > "$case618/client/src/main.next"
mv "$case618/client/src/main.next" "$case618/client/src/main.ax"
export AXIOM_REPOSITORY_TRACE=$case618/repository.trace
"$axiom" pkg resolve --repo "$case618/repository" --cache "$case618/cache" "$case618/client"
cmp "$fixtures/618-tooling/expected/axiom.lock" "$case618/client/axiom.lock"
grep -Fxq snapshot "$AXIOM_REPOSITORY_TRACE"
grep -Fxq "payload $digest" "$AXIOM_REPOSITORY_TRACE"
cp -R "$root/testdata/m41/regressions/m4/409-missing-release" "$case618/missing-release"
expect 1 618-missing-release "$axiom" pkg resolve --repo "$case618/repository" --cache "$case618/cache" "$case618/missing-release"
grep -Fq 'example.axiom/answer@9.0.0 view 1 via example.axiom/client -> answer' "$artifacts/618-missing-release.err"
[ ! -e "$case618/missing-release/axiom.lock" ]
for kind in duplicate unknown; do
  cp -R "$fixtures/618-tooling/producer" "$case618/invalid-$kind"
  cp "$fixtures/618-tooling/invalid/$kind.json" "$case618/invalid-$kind/axiom.json"
  expect 1 "618-invalid-$kind" "$axiom" build -o "$case618/invalid-$kind.axb" "$case618/invalid-$kind"
  [ ! -e "$case618/invalid-$kind.axb" ]
done
grep -Fq 'duplicate JSON field' "$artifacts/618-invalid-duplicate.err"
grep -Fq 'unknown manifest field' "$artifacts/618-invalid-unknown.err"
: > "$AXIOM_REPOSITORY_TRACE"
mv "$case618/repository" "$case618/repository.unavailable"
"$axiom" build --locked --offline --cache "$case618/cache" -o "$case618/client.axb" "$case618/client"
[ "$("$axiom" run "$case618/client.axb")" = 42 ]
[ ! -s "$AXIOM_REPOSITORY_TRACE" ] || fail 'offline package build contacted the repository'
mv "$case618/cache/sha256/$digest" "$case618/missing-payload"
expect 1 618-missing-cache "$axiom" build --locked --offline --cache "$case618/cache" -o "$case618/missing-cache.axb" "$case618/client"
grep -Fq "payload $digest at $case618/cache/sha256/$digest" "$artifacts/618-missing-cache.err"
[ ! -e "$case618/missing-cache.axb" ]
mv "$case618/missing-payload" "$case618/cache/sha256/$digest"
cp "$case618/cache/sha256/$digest/src/answer.ax" "$case618/answer.clean"
printf '\n' >> "$case618/cache/sha256/$digest/src/answer.ax"
expect 1 618-corrupt "$axiom" build --locked --offline --cache "$case618/cache" -o "$case618/corrupt.axb" "$case618/client"
grep -Fq "expected $digest, observed" "$artifacts/618-corrupt.err"
[ ! -e "$case618/corrupt.axb" ]
cp "$case618/answer.clean" "$case618/cache/sha256/$digest/src/answer.ax"
cp -R "$case618/client" "$case618/stale-lock"
sed 's#"package": "example.axiom/client"#"package": "example.axiom/changed"#' "$case618/client/axiom.json" > "$case618/stale-lock/axiom.json"
expect 1 618-stale-lock "$axiom" build --locked --offline --cache "$case618/cache" -o "$case618/stale.axb" "$case618/stale-lock"
grep -Fq 'stale or invalid lockfile' "$artifacts/618-stale-lock.err"
[ ! -e "$case618/stale.axb" ]
"$axiom" api emit --view 1 "$fixtures/618-tooling/producer" > "$case618/interface.json"
cmp "$fixtures/618-tooling/expected/interface.json" "$case618/interface.json"
baseline=$root/testdata/m41/regressions/m4/baseline/1.0.0-view-1.json
trusted=$(cat "$root/testdata/m41/regressions/m4/baseline/1.0.0-view-1.sha256")
expect 1 618-changed "$axiom" api check --baseline "$baseline" --digest "$trusted" "$root/testdata/m41/regressions/m4/420-changed-signature"
grep -Fq '"change":"signature-changed"' "$artifacts/618-changed.out"
expect 1 618-removed "$axiom" api check --baseline "$baseline" --digest "$trusted" "$root/testdata/m41/regressions/m4/421-removed-export"
grep -Fq '"change":"removed"' "$artifacts/618-removed.out"
expect 2 618-pkg-usage "$axiom" pkg resolve --unknown
expect 2 618-api-usage "$axiom" api emit
echo 'PASS 618 portable package and API policy'

# Case 619: every shipped standard-library source rebuilds and its policy-heavy
# adapters run over the primitive ABI. Python is intentionally absent.
case619=$artifacts/619-library
mkdir "$case619"
cat "$fixtures/619-library/modules.txt" "$root/testdata/m8/stdlib-additions.txt" | sort > "$case619/expected-modules.txt"
for source in "$release"/src/stdlib/*.ax; do basename "$source"; done | sort > "$case619/modules.txt"
cmp "$case619/expected-modules.txt" "$case619/modules.txt"
"$axiom" build -o "$case619/library.axb" "$fixtures/619-library/main.ax"
[ "$(AXIOM_CAPABILITIES=store,host,database,process "$axiom" run "$case619/library.axb" -- "$case619/store.data" "$case619/library.db")" = 0 ]
"$axiom" build -o "$case619/raw-containment.axb" "$fixtures/619-library/raw-containment.ax"
[ "$(AXIOM_CAPABILITIES=host,database,process,network "$axiom" run "$case619/raw-containment.axb")" = 0 ]
"$axiom" build -o "$case619/store-policy.axb" "$fixtures/619-library/store-policy.ax"
[ "$(AXIOM_CAPABILITIES=store "$axiom" run "$case619/store-policy.axb" -- write "$case619/policy.store")" = 0 ]
[ "$(AXIOM_CAPABILITIES=store AXIOM_STORE_FAIL_BEFORE_RENAME=1 "$axiom" run "$case619/store-policy.axb" -- failed-write "$case619/policy.store")" = 0 ]
printf X >> "$case619/policy.store"
[ "$(AXIOM_CAPABILITIES=store "$axiom" run "$case619/store-policy.axb" -- read-corrupt "$case619/policy.store")" = 0 ]
"$axiom" build -o "$case619/http.axb" "$root/lang-examples/http-json-service"
[ "$("$axiom" run "$case619/http.axb" -- 127.0.0.1:1)" = 3 ]
port=$((42000 + $$ % 10000))
AXIOM_CAPABILITIES=network "$axiom" run "$case619/http.axb" -- "127.0.0.1:$port" >"$case619/http.out" 2>"$case619/http.err" &
service_pid=$!
ready=false
attempt=0
while [ "$attempt" -lt 100 ]; do
  if curl -sS -X POST --data-binary '{"value":42}' "http://127.0.0.1:$port/" >"$case619/response.json" 2>/dev/null; then
    ready=true
    break
  fi
  attempt=$((attempt+1))
  sleep 0.05
done
if [ "$ready" != true ]; then
  kill -TERM "$service_pid" 2>/dev/null || true
  wait "$service_pid" 2>/dev/null || true
  fail 'HTTP service did not become ready'
fi
printf '{"value":42}' > "$case619/expected-response.json"
cmp "$case619/expected-response.json" "$case619/response.json"
curl -sS -o "$case619/malformed.json" -w '%{http_code}' -X POST --data-binary '{' "http://127.0.0.1:$port/" > "$case619/malformed.status"
grep -Fxq 400 "$case619/malformed.status"
grep -Fq '"error":"malformed_json"' "$case619/malformed.json"
curl -sS -o "$case619/method.json" -w '%{http_code}' "http://127.0.0.1:$port/" > "$case619/method.status"
grep -Fxq 405 "$case619/method.status"
kill -TERM "$service_pid"
wait "$service_pid"
service_pid=
grep -Fq '"peakRSSBytes":' "$case619/http.out"
echo 'PASS 619 portable standard-library policy'

# Case 620: imports equal the versioned ABI, transition policy symbols are
# absent, and a renamed closure rebuild cannot invoke external toolchains.
case620=$artifacts/620-boundary
mkdir "$case620"
grep -h -o 'raw\.[A-Za-z0-9_]*' bootstrap/*.ax | grep -v '^raw\.$' | sort -u > "$case620/imported.txt"
sed -n 's/.*"name":"\([^"]*\)".*/\1/p' toolchain/host-abi.json | sort -u > "$case620/declared.txt"
cmp "$case620/imported.txt" "$case620/declared.txt"
operation_count=$(wc -l < "$case620/declared.txt" | tr -d ' ')
signature_count=$(grep -c '"signature":"' toolchain/host-abi.json)
[ "$operation_count" -eq "$signature_count" ] || fail 'host ABI operation lacks a signature'
grep -Fq '"artifactBytes": 16777216' toolchain/host-abi.json
grep -Fq '"sourceBytes": 1048576' toolchain/host-abi.json
if grep '"class":"' toolchain/host-abi.json | grep -Ev '"class":"(vm|bounded-os|opaque-foreign)"' >/dev/null; then
  fail 'host ABI has an unclassified operation'
fi
while IFS= read -r symbol; do
  if grep -F "$symbol" bootstrap/*.ax toolchain/host-abi.json >/dev/null; then
    fail "forbidden policy operation remains: $symbol"
  fi
done < "$fixtures/620-boundary/forbidden-symbols.txt"
if grep -E 'raw\.(Package|Manifest|Lock|Cache|API|Wire|HTTPServe|PythonCall|HostCall|HostStats|SQLite(Open|Close|Exec|Query|Stats))' bootstrap/*.ax >/dev/null; then
  fail 'policy-bearing host operation remains under a renamed transition contract'
fi
if grep -E '\.(go|go\.txt|py|c|h|m|mm|swift|rs)( |$)' toolchain/active-sources.txt >/dev/null; then
  fail 'active-source manifest contains a non-Axiom implementation source'
fi

closure=$case620/renamed-closure
mkdir -p "$closure/scripts" "$closure/toolchain" "$closure/release"
cp scripts/rebuild-m61.sh "$closure/scripts/"
cp toolchain/active-sources.txt toolchain/host-abi.json "$closure/toolchain/"
cp -R release/darwin-arm64 "$closure/release/"
while IFS= read -r record; do
  source=${record%% ->*}
  mkdir -p "$closure/$(dirname "$source")"
  cp "$source" "$closure/$source"
done < toolchain/active-sources.txt
mkdir -p "$closure/inactive/bootstrap"
printf 'poison inactive source\n' > "$closure/inactive/bootstrap/packages.go.txt"
printf 'poison optional adapter\n' > "$closure/bootstrap/python.py"
sentinels=$case620/sentinels
mkdir "$sentinels"
sentinel_log=$case620/sentinel.log
for tool in go python python3 clang cc gcc ld xcrun swift swiftc zig rustc cargo; do
  cat > "$sentinels/$tool" <<EOF
#!/bin/sh
echo $tool >> '$sentinel_log'
exit 99
EOF
  chmod 755 "$sentinels/$tool"
done
unset AXIOM_GO GOROOT GOPATH GOCACHE GOENV GOMODCACHE GOPROXY PYTHONHOME PYTHONPATH SDKROOT DEVELOPER_DIR
PATH="$sentinels:/usr/bin:/bin" "$closure/scripts/rebuild-m61.sh" "$case620/rebuilt"
[ ! -s "$sentinel_log" ] || fail 'portable rebuild invoked a banned tool'
cmp "$release/compiler.axb" "$case620/rebuilt/compiler.axb"
cmp "$release/toolchain.axb" "$case620/rebuilt/toolchain.axb"
cmp "$release/ACTIVE-SOURCES.txt" "$case620/rebuilt/ACTIVE-SOURCES.txt"
cmp "$release/HOST-ABI.json" "$case620/rebuilt/HOST-ABI.json"
for source in "$release"/src/stdlib/*.ax; do
  cmp "$source" "$case620/rebuilt/src/stdlib/$(basename "$source")"
done
for source in "$case620/rebuilt"/src/stdlib/*.ax; do basename "$source"; done | sort > "$case620/rebuilt-modules.txt"
cmp "$case619/expected-modules.txt" "$case620/rebuilt-modules.txt"
while IFS= read -r record; do
  source=${record%% ->*}
  cmp "$source" "$case620/rebuilt/$source"
done < toolchain/active-sources.txt
echo 'PASS 620 primitive ABI and active-source closure'

shasum -a 256 "$axiom" "$release/compiler.axb" "$release/toolchain.axb" toolchain/host-abi.json "$case618/client.axb" "$case619/library.axb" > "$artifacts/SHA256SUMS"
echo 'PASS M6.1A portable policy closure cases 618-620'

if [ "$m6_completed_here" = true ]; then
  AXIOM_M61_SKIP_M6=1 ./scripts/verify-m61b.sh "$artifacts/m61b"
else
  ./scripts/verify-m61b.sh "$artifacts/m61b"
fi
./scripts/verify-m61c.sh "$artifacts/m61c"
if [ "${AXIOM_M61C_INNER:-0}" = 1 ]; then
  echo 'PASS M6.1 cases 613-623 with history unavailable'
else
  echo 'PASS M6.1 cases 613-624'
fi
