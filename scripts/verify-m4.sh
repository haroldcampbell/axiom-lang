#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m4.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
run=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$run")" ] || { echo 'artifact directory must be empty' >&2; exit 2; }
cd "$(dirname "$0")/.."
fixtures=$PWD/testdata/m41/regressions/m4
./scripts/install.sh "$run/install"
axiom=$run/install/bin/axiom
mkdir "$run/cases"
cp -R "$fixtures/." "$run/cases/"
cases=$run/cases
repo=$run/repository
cache=$run/cache
trace=$run/repository.trace
export AXIOM_REPOSITORY_TRACE=$trace
mkdir -p "$repo/payloads/sha256"

fail() { echo "FAIL M4 $*" >&2; exit 1; }
pass() { echo "PASS $1"; }
expect() {
  wanted=$1
  id=$2
  shift 2
  status=0
  "$@" >"$run/$id.out" 2>"$run/$id.err" || status=$?
  if [ "$status" != "$wanted" ]; then
    sed -n '1,30p' "$run/$id.out" "$run/$id.err" >&2
    fail "$id expected status $wanted, observed $status"
  fi
}
contains() { grep -F -- "$2" "$run/$1" >/dev/null || fail "$1 did not contain $2"; }
returns() {
  "$1" >"$run/stdout"
  printf '%s\n' "$2" >"$run/expected"
  cmp "$run/stdout" "$run/expected"
}
bad_build() {
  id=$1
  root=$2
  shift 2
  expect 1 "$id" "$axiom" build -o "$run/$id" "$@" "$root"
  [ ! -e "$run/$id" ] || fail "$id created an executable"
}

root=$cases/401-split-namespace
"$axiom" build -o "$run/401" "$root"
returns "$run/401" 42
mkdir -p "$run/reversed/src/math"
cp "$root/axiom.json" "$run/reversed/"
cp "$root/src/math/increment.ax" "$run/reversed/src/math/"
cp "$root/src/main.ax" "$root/src/base.ax" "$run/reversed/src/"
"$axiom" build -o "$run/401-reversed" "$run/reversed"
returns "$run/401-reversed" 42
pass 401
bad_build 402 "$cases/402-duplicate-declaration"
contains 402.err 'duplicate declaration Value'
contains 402.err 'src/a.ax'
contains 402.err 'src/b.ax'
pass 402

lookup=$cases/403-visibility-ambiguity
bad_build 403-private "$lookup/private"
contains 403-private.err 'private name local.helpers.hidden'
cp "$lookup/ambiguous/src/main.ax" "$run/bare.ax"
bad_build 403-ambiguous "$lookup/ambiguous"
contains 403-ambiguous.err 'ambiguous name Value; qualify as local.first.Value or local.second.Value'
sed -e 's/use local.first/use local.second/' -e '3s/use local.second/use local.first/' "$run/bare.ax" >"$lookup/ambiguous/src/main.ax"
bad_build 403-reversed "$lookup/ambiguous"
cmp "$run/403-ambiguous.err" "$run/403-reversed.err"
for variant in qualified-first qualified-second single-import qualified-local; do
  cp "$lookup/variants/$variant.ax" "$lookup/ambiguous/src/main.ax"
  "$axiom" build -o "$run/403-$variant" "$lookup/ambiguous"
  value=42
  case $variant in qualified-first) value=40 ;; qualified-local) value=41 ;; esac
  returns "$run/403-$variant" "$value"
done
cp "$lookup/variants/local-clash.ax" "$lookup/ambiguous/src/main.ax"
bad_build 403-local-clash "$lookup/ambiguous"
contains 403-local-clash.err 'ambiguous name Value; qualify as local.Value or local.second.Value'
pass 403
bad_build 404 "$cases/404-namespace-cycle"
contains 404.err 'local.a -> local.b -> local.a'
pass 404

for path in "$cases/405-escaped-root/outside" 'src/../outside' 'src\outside'; do
  ruby -rjson -e 'f, value = ARGV; json = JSON.parse(File.read(f)); json["source"] = value; File.write(f, JSON.generate(json))' "$cases/405-escaped-root/axiom.json" "$path"
  bad_build 405 "$cases/405-escaped-root"
  contains 405.err 'invalid schema-1 package manifest'
done
pass 405
ln -s ../outside/linked.ax "$cases/406-symlink-source/src/linked.ax"
bad_build 406 "$cases/406-symlink-source"
contains 406.err 'symlink rejected'
pass 406
bad_build 407 "$cases/407-case-mismatch"
contains 407.err 'canonical spelling local.Math'
pass 407

stage_repository() {
  for index in 1 2; do
    [ -e "$cases/repository/snapshot-$index.json" ] || fail 'missing repository fixture'
  done
  cp "$cases/repository/snapshot-$1.json" "$repo/snapshot.json"
  ruby -rjson -rfileutils -e '
    repo, cases = ARGV
    JSON.parse(File.read("#{repo}/snapshot.json")).fetch("packages").each do |record|
      path = "#{repo}/payloads/sha256/#{record.fetch("digest")}"
      FileUtils.cp_r("#{cases}/producer/#{record.fetch("release")}", path) unless File.directory?(path)
    end
  ' "$repo" "$cases"
}
resolve() { "$axiom" pkg resolve --repo "$repo" --cache "$cache" "$1"; }
check_locked() { cmp "$1/axiom.lock" "$2"; }
old=$cases/consumer/415-release-1
new=$cases/consumer/416-release-2
old_lock=$fixtures/consumer/415-release-1/axiom.lock
new_lock=$fixtures/consumer/416-release-2/axiom.lock
upgrade=$run/upgrade
cp -R "$old" "$upgrade"
stage_repository 1
resolve "$upgrade"
check_locked "$upgrade" "$old_lock"
"$axiom" build --locked --cache "$cache" -o "$run/415" "$upgrade"
returns "$run/415" 42
pass 415
stage_repository 2
cp "$new/axiom.json" "$upgrade/axiom.json"
cmp "$new/src/main.ax" "$upgrade/src/main.ax"
resolve "$upgrade"
check_locked "$upgrade" "$new_lock"
"$axiom" build --locked --cache "$cache" -o "$run/416" "$upgrade"
returns "$run/416" 42
pass 416

resolve "$new"
check_locked "$new" "$new_lock"
ruby -rjson -e '
  def reverse(x)
    case x
    when Hash then x.to_a.reverse.to_h.transform_values { |v| reverse(v) }
    when Array then x.map { |v| reverse(v) }
    else x
    end
  end
  ARGV.each { |p| File.write(p, JSON.pretty_generate(reverse(JSON.parse(File.read(p))))) }
' "$repo/snapshot.json" "$new/axiom.json"
resolve "$new"
check_locked "$new" "$new_lock"
pass 408

cp "$new_lock" "$cases/409-missing-release/axiom.lock"
expect 1 409 resolve "$cases/409-missing-release"
contains 409.err 'example.axiom/answer@9.0.0 view 1 via example.axiom/client -> answer'
check_locked "$cases/409-missing-release" "$new_lock"
pass 409

ruby -rjson -rdigest -rfileutils -e '
  repo, cases = ARGV
  index = JSON.parse(File.read("#{repo}/snapshot.json"))
  %w[left right].each do |side|
    root = "#{cases}/410-release-conflict/#{side}"
    hash = Digest::SHA256.new << "AXIOM-PACKAGE-1\n"
    %w[axiom.json src/value.ax].each do |path|
      data = File.binread("#{root}/#{path}")
      hash << "#{path}\0#{data.bytesize}\n" << data
    end
    digest = hash.hexdigest
    FileUtils.cp_r(root, "#{repo}/payloads/sha256/#{digest}")
    index.fetch("packages") << {package: "example.axiom/#{side}", release: "1.0.0", digest: digest}
  end
  File.write("#{repo}/snapshot.json", JSON.generate(index))
' "$repo" "$cases"
conflict=$cases/410-release-conflict/client
cp "$new_lock" "$conflict/axiom.lock"
expect 1 410 resolve "$conflict"
contains 410.err 'example.axiom/answer@1.0.0 view 1 via example.axiom/client -> left -> answer'
contains 410.err 'example.axiom/answer@2.0.0 view 1 via example.axiom/client -> right -> answer'
check_locked "$conflict" "$new_lock"
pass 410

ruby -rjson -rdigest -rfileutils -e '
  repo, cases = ARGV
  snapshot = "#{repo}/snapshot.json"
  index = JSON.parse(File.read(snapshot))
  index.fetch("packages").each do |entry|
    side = entry.fetch("package").split("/").last
    next unless %w[left right].include?(side)
    from = "#{cases}/410-release-conflict/#{side}"
    manifest = JSON.parse(File.read("#{from}/axiom.json"))
    request = manifest.fetch("dependencies").fetch("answer")
    request["release"] = "2.0.0"
    request["api"] = side == "left" ? "1" : "2"
    data = JSON.generate(manifest)
    source = File.binread("#{from}/src/value.ax")
    hash = Digest::SHA256.new << "AXIOM-PACKAGE-1\n"
    hash << "axiom.json\0#{data.bytesize}\n" << data
    hash << "src/value.ax\0#{source.bytesize}\n" << source
    entry["digest"] = hash.hexdigest
    dest = "#{repo}/payloads/sha256/#{hash.hexdigest}"
    FileUtils.cp_r(from, dest)
    File.binwrite("#{dest}/axiom.json", data)
  end
  File.write(snapshot, JSON.generate(index))
' "$repo" "$cases"
expect 1 view-conflict resolve "$conflict"
contains view-conflict.err '@2.0.0 view 1 via example.axiom/client -> left -> answer'
contains view-conflict.err '@2.0.0 view 2 via example.axiom/client -> right -> answer'
check_locked "$conflict" "$new_lock"
stage_repository 2

for view in view-1 view-2; do resolve "$cases/417-view-filter/$view"; done
"$axiom" build --cache "$cache" -o "$run/417-visible" "$cases/417-view-filter/view-2"
returns "$run/417-visible" 42
bad_build 417-hidden "$cases/417-view-filter/view-1" --cache "$cache"
contains 417-hidden.err 'Double in example.axiom/answer@2.0.0 view 1'
pass 417
expect 1 418 resolve "$cases/418-unavailable-view"
contains 418.err 'example.axiom/answer@2.0.0 view 3'
[ ! -e "$cases/418-unavailable-view/axiom.lock" ]
pass 418

# Copy the consumer and its one verified dependency to a fresh workspace.
# Deny networking for the compiler and all its child processes on macOS.
second=$run/second-home
mkdir -p "$second/cache/sha256"
cp -R "$upgrade" "$second/client"
digest=$(ruby -rjson -e 'puts JSON.parse(File.read(ARGV[0])).fetch("packages")[0].fetch("digest")' "$new_lock")
cp -R "$cache/sha256/$digest" "$second/cache/sha256/"
mv "$repo" "$run/unavailable-repository"
: >"$trace"
guard='(version 1) (allow default) (deny network*)'
offline() {
  /usr/bin/sandbox-exec -p "$guard" "$axiom" build --locked --offline --cache "$second/cache" "$@" "$second/client"
}
expect 0 411 offline -o "$run/411"
returns "$run/411" 42
check_locked "$second/client" "$new_lock"
pass 411
mv "$second/cache/sha256/$digest" "$second/payload"
expect 1 412 offline -o "$run/412"
contains 412.err "example.axiom/answer@2.0.0: payload $digest at $second/cache/sha256/$digest"
[ ! -e "$run/412" ]
mv "$second/payload" "$second/cache/sha256/$digest"
payload=$second/cache/sha256/$digest/src/answer.ax
cp "$payload" "$second/answer.clean"
sed 's/return 42/return 41/' "$second/answer.clean" >"$payload"
expect 1 413 offline -o "$run/413"
contains 413.err "expected $digest, observed"
grep -F 'return 41' "$payload" >/dev/null
[ ! -e "$run/413" ]
mv "$second/answer.clean" "$payload"
check_locked "$second/client" "$new_lock"
pass 412
pass 413
cp "$old/axiom.json" "$second/client/axiom.json"
expect 1 414 offline -o "$run/414"
contains 414.err 'stale or invalid lockfile'
check_locked "$second/client" "$new_lock"
[ ! -e "$run/414" ]
[ ! -s "$trace" ] || fail 'offline repository operation detected'
echo "offline cache: $second/cache"
echo 'offline repository operations: 0'
pass 414

mislabelled=$run/mislabelled
cp -R "$upgrade" "$mislabelled"
digest1=$(ruby -rjson -e 'puts JSON.parse(File.read(ARGV[0])).fetch("packages")[0].fetch("digest")' "$old_lock")
sed "s/$digest/$digest1/" "$new_lock" >"$mislabelled/axiom.lock"
bad_build cache-mismatch "$mislabelled" --locked --offline --cache "$cache"
contains cache-mismatch.err 'payload manifest does not match example.axiom/answer@2.0.0'

baseline=$cases/baseline/1.0.0-view-1.json
trusted=$(tr -d '\n' <"$cases/baseline/1.0.0-view-1.sha256")
api_check() { "$axiom" api check --baseline "$baseline" --digest "$trusted" "$1"; }
"$axiom" api emit --view 1 "$cases/producer/1.0.0" >"$run/419-baseline"
ruby -rjson -e '
  published, current, snapshot = ARGV.map { |path| JSON.parse(File.read(path)) }
  digest = snapshot.fetch("packages").fetch(0).fetch("digest")
  raise "wrong payload in emitted interface" unless current.delete("payloadDigest") == digest
  published.delete("payloadDigest")
  raise "published interface changed" unless current == published
' "$baseline" "$run/419-baseline" "$cases/repository/snapshot-1.json"
mkdir -p "$run/producer-reversed/src"
cp "$cases/producer/2.0.0/axiom.json" "$run/producer-reversed/"
cp "$cases/producer/2.0.0/src/double.ax" "$cases/producer/2.0.0/src/answer.ax" "$run/producer-reversed/src/"
"$axiom" api emit --view 1 "$cases/producer/2.0.0" >"$run/419-first"
"$axiom" api emit --view 1 "$run/producer-reversed" >"$run/419-second"
cmp "$run/419-first" "$run/419-second"
expect 0 419 api_check "$cases/producer/2.0.0"
contains 419.out '"status":"compatible"'
contains 419.out '"candidateOnlyViews":["2"]'
contains 419.out '"checked":["presence","kind","source-signature"]'
contains 419.out '"unchecked":["effects","ABI","behavior","layout","frozen-closure"]'
pass 419
expect 1 420 api_check "$cases/420-changed-signature"
contains 420.out '"change":"signature-changed"'
contains 420.out '"id":["example.axiom/answer","answer","function","Answer"]'
contains 420.out '"results":["Bool"]'
contains 420.out '"results":["I32"]'
pass 420
expect 1 421 api_check "$cases/421-removed-export"
contains 421.out '"change":"removed"'
contains 421.out '"id":["example.axiom/answer","answer","function","Answer"]'
pass 421
sed 's/Answer/Amswer/' "$baseline" >"$run/tampered.json"
expect 2 422 "$axiom" api check --baseline "$run/tampered.json" --digest "$trusted" "$cases/producer/2.0.0"
contains 422.out '"status":"baseline-untrusted"'
contains 422.out '"checked":[]'
pass 422

invalid=$run/invalid-manifest
cp -R "$cases/401-split-namespace" "$invalid"
for kind in duplicates unknown identity release view; do
  ruby -rjson -e '
    input, output, kind = ARGV
    data = JSON.parse(File.read(input))
    case kind
    when "unknown" then data["unexpected"] = true
    when "identity" then data["package"] = "Example.axiom/local"
    when "release" then data["release"] = "01.0.0"
    when "view" then data["apiViews"] = {"01" => []}
    end
    bytes = JSON.generate(data)
    bytes = bytes.sub("{", %q({"schema":1,)) if kind == "duplicates"
    File.write(output, bytes)
  ' "$cases/401-split-namespace/axiom.json" "$invalid/axiom.json" "$kind"
  bad_build "invalid-$kind" "$invalid"
done
contains invalid-duplicates.err 'duplicate JSON field'
contains invalid-unknown.err 'unknown manifest field'
contains invalid-identity.err 'invalid schema-1 package manifest'
contains invalid-release.err 'invalid schema-1 package manifest'
contains invalid-view.err 'invalid API view'

hidden=$run/hidden-signature
cp -R "$cases/producer/1.0.0" "$hidden"
sed 's/Answer() -> i32 { return 42 }/Answer() -> hidden { return hidden{Number: 42} }/' "$hidden/src/answer.ax" >"$hidden/src/candidate.ax"
cat >>"$hidden/src/candidate.ax" <<'AXIOM'

type hidden struct {
    Number i32
}
AXIOM
mv "$hidden/src/candidate.ax" "$hidden/src/answer.ax"
expect 1 hidden-signature "$axiom" api emit --view 1 "$hidden"
contains hidden-signature.err 'type answer.hidden hidden from the view'

no_view=$run/retired-view
cp -R "$cases/producer/2.0.0" "$no_view"
ruby -rjson -e 'f = ARGV[0]; m = JSON.parse(File.read(f)); m.fetch("apiViews").delete("1"); File.write(f, JSON.generate(m))' "$no_view/axiom.json"
expect 1 retired-view api_check "$no_view"
contains retired-view.out '"change":"view-removed"'
echo 'PASS M4 manifest and interface validation'

shasum -a 256 "$axiom" "$run/415" "$run/416" "$run/411" "$old_lock" "$new_lock" "$baseline"
echo "producer 2.0.0 payload SHA-256: $digest"
echo 'PASS M4 installed distribution'
