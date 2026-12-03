#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo 'usage: scripts/verify-m13.sh AXIOM EMPTY_EVIDENCE_DIRECTORY' >&2
  exit 2
fi

axiom=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
mkdir -p "$2"
evidence=$(cd "$2" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
m4=$root/testdata/m41/regressions/m4
work=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m13.XXXXXX")
cleanup() {
  if [ -d "$work/readonly" ]; then chmod u+w "$work/readonly"; fi
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

manifest() { "$axiom" pkg manifest "$@"; }
fail() { echo "FAIL M13 $*" >&2; exit 1; }
expect() {
  wanted=$1
  name=$2
  shift 2
  status=0
  "$@" >"$evidence/$name.out" 2>"$evidence/$name.err" || status=$?
  [ "$status" -eq "$wanted" ] || {
    cat "$evidence/$name.out" "$evidence/$name.err" >&2
    fail "$name expected status $wanted, observed $status"
  }
}
unchanged() { cmp "$1" "$2" || fail "$2 changed"; }
no_residue() {
  [ ! -e "$1/axiom.json.axiom-edit.lock" ] && [ ! -e "$1/axiom.json.axiom-native-tmp" ] || fail "$1 has editor residue"
}

# 1301. Read the default workspace and reject malformed schema-1 input.
producer=$work/producer
cp -R "$m4/producer/2.0.0" "$producer"
(cd "$producer" && manifest show) > "$evidence/1301-show.txt"
grep -Fxq '  "apiViews": {' "$evidence/1301-show.txt"
manifest show --format json --workspace "$producer" > "$evidence/1301-show.json"
grep -Fq '"apiViews":{"1":["answer.Answer","answer.Value"],"2":["answer.Answer","answer.Double","answer.Value"]}' "$evidence/1301-show.json"
manifest validate --workspace "$producer" > "$evidence/1301-valid.txt"
mkdir "$work/bad"
for case_name in schema source duplicate unknown; do
  case "$case_name" in
    schema) sed 's/"schema": 1/"schema": 9/' "$producer/axiom.json" ;;
    source) sed 's/"source": "src"/"source": "lib"/' "$producer/axiom.json" ;;
    duplicate) sed 's/"schema": 1/"schema": 1, "schema": 1/' "$producer/axiom.json" ;;
    unknown) sed 's/"schema": 1/"schema": 1, "maintainer": "someone"/' "$producer/axiom.json" ;;
  esac > "$work/bad/axiom.json"
  cp "$work/bad/axiom.json" "$work/before"
  expect 1 "1301-$case_name" manifest validate --workspace "$work/bad"
  unchanged "$work/before" "$work/bad/axiom.json"
done
grep -Fq 'schema must be 1' "$evidence/1301-schema.err"
grep -Fq 'source must be src' "$evidence/1301-source.err"
grep -Fq 'duplicate JSON field' "$evidence/1301-duplicate.err"
grep -Fq 'unknown manifest field maintainer' "$evidence/1301-unknown.err"
expect 2 1301-usage manifest show --format invalid --workspace "$producer"

# 1302. Preview, preserve mode, and only canonicalize applied changes.
cp -R "$producer" "$work/edit"
cp -R "$producer" "$work/equivalent"
cp "$evidence/1301-show.json" "$work/equivalent/axiom.json"
chmod 640 "$work/edit/axiom.json"
cp "$work/edit/axiom.json" "$work/before"
expect 0 1302-preview manifest set --release 2.0.1 --dry-run --format json --workspace "$work/edit"
unchanged "$work/before" "$work/edit/axiom.json"
expect 0 1302-applied manifest set --release 2.0.1 --format json --workspace "$work/edit"
expect 0 1302-equivalent manifest set --release 2.0.1 --workspace "$work/equivalent"
unchanged "$work/edit/axiom.json" "$work/equivalent/axiom.json"
perl -MJSON::PP -e '
    local $/;
    open my $preview_file, "<", $ARGV[0] or die $!;
    $preview = decode_json(<$preview_file>);
    die unless $preview->{status} eq "preview" && $preview->{before}{release} eq "2.0.0";
    open my $file, "<", $ARGV[1] or die $!;
    $actual = decode_json(<$file>);
    $json = JSON::PP->new->canonical;
    die unless $json->encode($preview->{after}) eq $json->encode($actual);
' "$evidence/1302-preview.out" "$work/edit/axiom.json"
grep -Fq '"status":"changed"' "$evidence/1302-applied.out"
cp "$work/edit/axiom.json" "$work/after"
expect 0 1302-noop manifest set --release 2.0.1 --workspace "$work/edit" --format json
grep -Fq '"status":"unchanged"' "$evidence/1302-noop.out"
unchanged "$work/after" "$work/edit/axiom.json"
expect 0 1302-noncanonical-noop manifest set --release 2.0.0 --workspace "$producer"
unchanged "$m4/producer/2.0.0/axiom.json" "$producer/axiom.json"
[ "$(stat -f '%Lp' "$work/edit/axiom.json")" = 640 ]

# 1303–1304. Fail writes without residue, serialize editors, and avoid side effects.
cp -R "$producer" "$work/readonly"
chmod 640 "$work/readonly/axiom.json"
chmod 555 "$work/readonly"
expect 2 1303-write-failure manifest set --release 2.0.1 --workspace "$work/readonly"
chmod 755 "$work/readonly"
unchanged "$producer/axiom.json" "$work/readonly/axiom.json"
diff -rq "$producer/src" "$work/readonly/src"
[ "$(stat -f '%Lp' "$work/readonly/axiom.json")" = 640 ]
no_residue "$work/readonly"
cp -R "$producer" "$work/race"
printf 'editor sentinel\n' > "$work/race/axiom.json.axiom-edit.lock"
expect 1 1303-held-lock manifest set --release 2.0.2 --workspace "$work/race"
grep -Fxq 'editor sentinel' "$work/race/axiom.json.axiom-edit.lock"
rm "$work/race/axiom.json.axiom-edit.lock"
printf 'temporary sentinel\n' > "$work/race/axiom.json.axiom-native-tmp"
expect 2 1303-held-temp manifest set --release 2.0.2 --workspace "$work/race"
grep -Fxq 'temporary sentinel' "$work/race/axiom.json.axiom-native-tmp"
rm "$work/race/axiom.json.axiom-native-tmp"
unchanged "$producer/axiom.json" "$work/race/axiom.json"
no_residue "$work/race"
manifest set --package example.axiom/race --workspace "$work/race" > "$evidence/1303-race-package.out" 2>"$evidence/1303-race-package.err" &
package_pid=$!
manifest set --release 2.0.2 --workspace "$work/race" > "$evidence/1303-race-release.out" 2>"$evidence/1303-race-release.err" &
release_pid=$!
package_status=0
release_status=0
wait "$package_pid" || package_status=$?
wait "$release_pid" || release_status=$?
[ "$package_status" -eq 0 ] || [ "$release_status" -eq 0 ] || fail 'neither concurrent edit applied'
if [ "$package_status" -ne 0 ]; then
  [ "$package_status" -eq 1 ]
  manifest set --package example.axiom/race --workspace "$work/race"
fi
if [ "$release_status" -ne 0 ]; then
  [ "$release_status" -eq 1 ]
  manifest set --release 2.0.2 --workspace "$work/race"
fi
manifest show --format json --workspace "$work/race" > "$evidence/1303-final.json"
grep -Fq '"package":"example.axiom/race","release":"2.0.2"' "$evidence/1303-final.json"
no_residue "$work/race"
printf 'lock sentinel\n' > "$work/edit/axiom.lock"
mkdir "$work/edit/cache"
printf 'cache sentinel\n' > "$work/edit/cache/sentinel"
cp -R "$work/edit" "$work/editor-before"
export AXIOM_REPOSITORY_TRACE=$work/editor-repository.trace
expect 0 1304-preview manifest set --release 2.0.2 --dry-run --workspace "$work/edit"
diff -rq "$work/editor-before" "$work/edit"
expect 0 1304-applied manifest set --release 2.0.2 --workspace "$work/edit"
cp "$work/edit/axiom.json" "$work/editor-before/axiom.json"
expect 1 1304-rejected manifest set --release invalid --workspace "$work/edit"
diff -rq "$work/editor-before" "$work/edit"
[ ! -e "$AXIOM_REPOSITORY_TRACE" ]
unset AXIOM_REPOSITORY_TRACE

# 1305–1306. Edit metadata and dependency requests without rewriting source.
cp -R "$producer" "$work/requests"
manifest set --package example.other/library --release 3.0.0 --workspace "$work/requests"
manifest show --format json --workspace "$work/requests" > "$evidence/1305-metadata.json"
grep -Fq '"package":"example.other/library","release":"3.0.0"' "$evidence/1305-metadata.json"
cp "$work/requests/axiom.json" "$work/before"
expect 1 1305-bad-package manifest set --package bad --release 3.0.1 --workspace "$work/requests"
expect 1 1305-bad-release manifest set --package example.other/rejected --release bad --workspace "$work/requests"
unchanged "$work/before" "$work/requests/axiom.json"
diff -rq "$producer/src" "$work/requests/src"
manifest dependency add answer --package example.axiom/answer --release 1.0.0 --api 1 --workspace "$work/requests"
expect 1 1306-duplicate manifest dependency add answer --package example.axiom/answer --release 1.0.0 --api 1 --workspace "$work/requests"
manifest dependency set answer --release 2.0.0 --workspace "$work/requests"
manifest show --format json --workspace "$work/requests" > "$evidence/1306-upgraded.json"
grep -Fq '"answer":{"api":"1","package":"example.axiom/answer","release":"2.0.0"}' "$evidence/1306-upgraded.json"
expect 1 1306-bad-view manifest dependency set answer --api 01 --workspace "$work/requests"
manifest dependency set answer --api 2 --workspace "$work/requests"
manifest dependency add collision --package example.axiom/other --release 1.0.0 --api 1 --workspace "$work/requests"
expect 1 1306-collision manifest dependency rename answer collision --workspace "$work/requests"
manifest dependency rename answer library --workspace "$work/requests"
manifest show --format json --workspace "$work/requests" > "$evidence/1306-renamed.json"
grep -Fq '"library":{"api":"2","package":"example.axiom/answer","release":"2.0.0"}' "$evidence/1306-renamed.json"
manifest dependency remove library --workspace "$work/requests"
manifest dependency remove collision --workspace "$work/requests"
unchanged "$evidence/1305-metadata.json" "$work/requests/axiom.json"

# 1307. Preserve dependency and root extensions, including nested numbers.
cp -R "$m4/consumer/416-release-2" "$work/extensions"
cp "$root/testdata/m13/extensions/axiom.json" "$work/extensions/axiom.json"
manifest dependency set answer --release 2.0.1 --workspace "$work/extensions"
manifest dependency rename answer library --workspace "$work/extensions"
printf '%s\n' '{"z":[true,{"z":9007199254740993.1,"a":"x"}],"a":null,"A":[]}' > "$work/value.json"
manifest extension set x-structured --dependency library --value-file "$work/value.json" --workspace "$work/extensions"
manifest extension set x-empty --string '' --workspace "$work/extensions"
manifest extension set x-ready --bool false --workspace "$work/extensions"
manifest extension set x-score --number -1.25e2 --workspace "$work/extensions"
manifest extension set x-review --null --workspace "$work/extensions"
cp "$work/extensions/axiom.json" "$evidence/1307-extensions.json"
grep -Fq '"x-origin":{"channels":["stable","offline"],"reviewed":true}' "$evidence/1307-extensions.json"
grep -Fq '"x-maintainer":{"checks":["api","build"],"contact":null}' "$evidence/1307-extensions.json"
grep -Fq '"x-structured":{"A":[],"a":null,"z":[true,{"a":"x","z":9007199254740993.1}]}' "$evidence/1307-extensions.json"
grep -Fq '"x-empty":""' "$evidence/1307-extensions.json"
grep -Fq '"x-ready":false' "$evidence/1307-extensions.json"
grep -Fq '"x-score":-1.25e2' "$evidence/1307-extensions.json"
grep -Fq '"x-review":null' "$evidence/1307-extensions.json"
expect 1 1307-ordinary manifest extension set schema --null --workspace "$work/extensions"
printf '%s\n' '{"unfinished":' > "$work/value.json"
expect 1 1307-invalid-json manifest extension set x-bad --value-file "$work/value.json" --workspace "$work/extensions"
unchanged "$evidence/1307-extensions.json" "$work/extensions/axiom.json"
manifest extension remove x-structured --dependency library --workspace "$work/extensions"
manifest extension remove x-score --workspace "$work/extensions"
if grep -Eq 'x-structured|x-score' "$work/extensions/axiom.json"; then fail 'extension removal'; fi

# 1308. The old lock is preserved. Explicit resolution refreshes it.
repo=$work/repo
cache=$work/cache
client=$work/client
mkdir -p "$repo/payloads/sha256"
cp "$m4/repository/snapshot-2.json" "$repo/snapshot.json"
cp -R "$m4/producer/1.0.0" "$repo/payloads/sha256/85289542c65c59560b97db77659f94f662725e259048d1e03ee76e8df45e511b"
cp -R "$m4/producer/2.0.0" "$repo/payloads/sha256/8f9a70d7dbee2e3f7a3b17ad63c241406dbb85501f7bde6abcdf869424328ef8"
cp -R "$m4/consumer/415-release-1" "$client"
sed '1s/^module client$/module main/' "$m4/consumer/415-release-1/src/main.ax" > "$client/src/main.ax"
"$axiom" pkg resolve --repo "$repo" --cache "$cache" "$client"
cp "$client/axiom.lock" "$evidence/1308-original.lock"
manifest dependency set answer --release 2.0.0 --workspace "$client" > "$evidence/1308-lock-notice.txt"
unchanged "$evidence/1308-original.lock" "$client/axiom.lock"
grep -Fq 'axiom pkg resolve' "$evidence/1308-lock-notice.txt"
expect 1 1308-stale-lock "$axiom" build --locked --offline --cache "$cache" -o "$work/stale.axb" "$client"
grep -Fq 'stale or invalid lockfile' "$evidence/1308-stale-lock.err"
[ ! -e "$work/stale.axb" ]
"$axiom" pkg resolve --repo "$repo" --cache "$cache" "$client"
cp "$client/axiom.lock" "$evidence/1308-resolved.lock"
"$axiom" build --locked --offline --cache "$cache" -o "$work/client.axb" "$client"
[ "$("$axiom" run "$work/client.axb")" = 42 ]

# 1309–1311. Edit API views, validate exports, and use a pinned baseline.
manifest view remove 2 --workspace "$producer"
"$axiom" api emit --view 1 "$producer" > "$evidence/1309-baseline.json"
digest=$(shasum -a 256 "$evidence/1309-baseline.json" | cut -d' ' -f1)
manifest view create 2 --export answer.Value --export answer.Double --export answer.Answer --workspace "$producer"
manifest show --format json --workspace "$producer" > "$evidence/1309-created.json"
unchanged "$evidence/1301-show.json" "$evidence/1309-created.json"
"$axiom" api emit --view 1 "$producer" > "$evidence/1309-view-1.json"
"$axiom" api emit --view 2 "$producer" > "$evidence/1309-view-2.json"
grep -Fq ',"Double"]' "$evidence/1309-view-2.json"
if grep -Fq ',"Double"]' "$evidence/1309-view-1.json"; then fail 'view 1 changed'; fi
"$axiom" api check --baseline "$evidence/1309-baseline.json" --digest "$digest" "$producer" > "$evidence/1309-compatible.json"
grep -Fq '"status":"compatible"' "$evidence/1309-compatible.json"
cp "$producer/axiom.json" "$work/before"
expect 1 1310-zero manifest view create 01 --empty --workspace "$producer"
expect 1 1310-label manifest view create '!' --empty --workspace "$producer"
expect 1 1310-duplicates manifest view create 3 --export answer.Answer --export answer.Answer --workspace "$producer"
expect 1 1310-private manifest view create 3 --export answer.private --workspace "$producer"
expect 1 1310-missing manifest view create 3 --export answer.Missing --workspace "$producer"
expect 1 1310-unknown-member manifest view remove-export 1 answer.Double --workspace "$producer"
unchanged "$work/before" "$producer/axiom.json"
cp -R "$producer" "$work/hidden-type"
printf '\nfn Read(v Value) -> i32 { return v.Number }\n' >> "$work/hidden-type/src/answer.ax"
expect 1 1310-hidden-type manifest view create 3 --export answer.Read --workspace "$work/hidden-type"
unchanged "$work/before" "$work/hidden-type/axiom.json"
cp -R "$producer" "$work/bad-view"
sed 's/"answer.Double"/"answer.Missing"/' "$producer/axiom.json" > "$work/bad-view/axiom.json"
expect 1 1310-invalid-existing-view manifest validate --workspace "$work/bad-view"
grep -Fq 'answer.Missing' "$evidence/1310-invalid-existing-view.err"
manifest view create 3 --empty --workspace "$producer"
manifest view add-export 3 answer.Answer --workspace "$producer"
manifest view remove-export 3 answer.Answer --workspace "$producer"
manifest view replace 3 --export answer.Value --workspace "$producer"
"$axiom" api emit --view 3 "$producer" > "$evidence/1311-view-3.json"
grep -Fq ',"Value"]' "$evidence/1311-view-3.json"
manifest view replace 1 --export answer.Value --workspace "$producer" > "$evidence/1311-view-notice.txt"
grep -Fq 'View 1 membership changed. Run the pinned axiom api check' "$evidence/1311-view-notice.txt"
expect 1 1311-incompatible "$axiom" api check --baseline "$evidence/1309-baseline.json" --digest "$digest" "$producer"
grep -Fq '"status":"incompatible"' "$evidence/1311-incompatible.out"

echo 'PASS M13 cases 1301–1311 manifest discovery, edits, transactions, locks, and API views'
