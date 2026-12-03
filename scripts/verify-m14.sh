#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo 'usage: scripts/verify-m14.sh AXIOM EMPTY_EVIDENCE_DIRECTORY' >&2
  exit 2
fi

axiom=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
mkdir -p "$2"
evidence=$(cd "$2" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
fixtures=$root/testdata/m14
work=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m14.XXXXXX")
cleanup() { rm -rf "$work"; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

fail() { echo "FAIL M14 $*" >&2; exit 1; }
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

package_digest() {
  perl -MDigest::SHA=sha256_hex -MFile::Find -e '
    use bytes;
    my $root = shift;
    sub bytes { my ($path) = @_; open my $fh, "<:raw", $path or die "$path: $!"; local $/; return <$fh>; }
    my $manifest = bytes("$root/axiom.json");
    my $input = "AXIOM-PACKAGE-1\n" . "axiom.json\0" . length($manifest) . "\n" . $manifest;
    my $source = "$root/src";
    my @files;
    find({no_chdir => 1, wanted => sub { push @files, substr($File::Find::name, length($source) + 1) if -f $File::Find::name; }}, $source);
    for my $relative (sort @files) {
      my $body = bytes("$source/$relative");
      my $path = "src/$relative";
      $input .= $path . "\0" . length($body) . "\n" . $body;
    }
    print sha256_hex($input);
  ' "$1"
}

stage_repository() {
  repository=$1
  shift
  mkdir -p "$repository/payloads/sha256"
  : > "$repository/digests.tsv"
  first=true
  printf '%s' '{"packages":[' > "$repository/snapshot.json"
  for package_root do
    digest=$(package_digest "$package_root")
    package=$(sed -n 's/.*"package": "\([^"]*\)".*/\1/p' "$package_root/axiom.json" | head -1)
    release=$(sed -n 's/.*"release": "\([^"]*\)".*/\1/p' "$package_root/axiom.json" | head -1)
    cp -R "$package_root" "$repository/payloads/sha256/$digest"
    printf '%s\t%s\t%s\n' "$package" "$release" "$digest" >> "$repository/digests.tsv"
    if [ "$first" = true ]; then first=false; else printf ',' >> "$repository/snapshot.json"; fi
    printf '{"digest":"%s","package":"%s","release":"%s"}' "$digest" "$package" "$release" >> "$repository/snapshot.json"
  done
  printf '%s\n' '],"schema":1}' >> "$repository/snapshot.json"
}

answer_repo=$work/answer-repo
answer_cache=$work/answer-cache
stage_repository "$answer_repo" "$fixtures/producer/2.0.0"
answer_digest=$(cut -f3 "$answer_repo/digests.tsv")

# 1401–1402. Identical payload and call site fail under view 1 and run under view 2.
cp -R "$fixtures/consumer/view-1" "$work/view-1"
cp -R "$fixtures/consumer/view-2" "$work/view-2"
"$axiom" pkg resolve --repo "$answer_repo" --cache "$answer_cache" "$work/view-1"
expect 1 1401-view-1 "$axiom" build --locked --offline --cache "$answer_cache" -o "$work/view-1.axb" "$work/view-1"
grep -Fq 'example.axiom/answer@2.0.0 view 1 does not export answer.Double' "$evidence/1401-view-1.err"
[ ! -e "$work/view-1.axb" ] || fail 'case 1401 published an artifact'
"$axiom" pkg resolve --repo "$answer_repo" --cache "$answer_cache" "$work/view-2"
grep -Fq "\"digest\":\"$answer_digest\"" "$work/view-1/axiom.lock"
grep -Fq "\"digest\":\"$answer_digest\"" "$work/view-2/axiom.lock"
"$axiom" build --locked --offline --cache "$answer_cache" -o "$work/view-2.axb" "$work/view-2"
[ "$("$axiom" run "$work/view-2.axb")" = 42 ] || fail 'case 1402 did not run for 42'
shasum -a 256 "$work/view-1/src/main.ax" "$work/view-2/src/main.ax" "$answer_repo/payloads/sha256/$answer_digest/src/answer.ax" > "$evidence/1401-1402-sources.sha256"

# 1403. The producer retains its own unlisted declarations; consumers do not.
cp -R "$fixtures/consumer/view-1" "$work/internal"
sed 's/answer.Double(21)/answer.Answer()/' "$fixtures/consumer/view-1/src/main.ax" > "$work/internal/src/main.ax"
"$axiom" pkg resolve --repo "$answer_repo" --cache "$answer_cache" "$work/internal"
"$axiom" build --locked --offline --cache "$answer_cache" -o "$work/internal.axb" "$work/internal"
[ "$("$axiom" run "$work/internal.axb")" = 42 ] || fail 'producer internal call failed'
sed 's/answer.Answer()/answer.Internal(21)/' "$work/internal/src/main.ax" > "$work/internal/src/probe.ax"
mv "$work/internal/src/probe.ax" "$work/internal/src/main.ax"
expect 1 1403-unlisted "$axiom" build --locked --offline --cache "$answer_cache" -o "$work/unlisted.axb" "$work/internal"
grep -Fq 'view 1 does not export answer.Internal' "$evidence/1403-unlisted.err"
sed 's/answer.Internal(21)/answer.hidden(21)/' "$work/internal/src/main.ax" > "$work/internal/src/probe.ax"
mv "$work/internal/src/probe.ax" "$work/internal/src/main.ax"
expect 1 1403-private "$axiom" build --locked --offline --cache "$answer_cache" -o "$work/private.axb" "$work/internal"
grep -Fq 'view 1 does not export answer.hidden' "$evidence/1403-private.err"

# 1404. Records and enums use the same external view; interface rules remain enforced.
cp -R "$fixtures/consumer/view-1" "$work/types"
printf '%s\n' 'module main' 'use answer' '' 'fn main() -> i32 {' '    let detail answer.Detail = answer.Detail{Number: 42}' '    return detail.Number' '}' > "$work/types/src/main.ax"
"$axiom" pkg resolve --repo "$answer_repo" --cache "$answer_cache" "$work/types"
expect 1 1404-record "$axiom" build --locked --offline --cache "$answer_cache" -o "$work/record.axb" "$work/types"
grep -Fq 'view 1 does not export answer.Detail' "$evidence/1404-record.err"
printf '%s\n' 'module main' 'use answer' '' 'fn main() -> i32 {' '    let kind = answer.Kind.Two' '    return 42' '}' > "$work/types/src/main.ax"
expect 1 1404-enum "$axiom" build --locked --offline --cache "$answer_cache" -o "$work/enum.axb" "$work/types"
grep -Fq 'view 1 does not export answer.Kind' "$evidence/1404-enum.err"
cp -R "$fixtures/producer/2.0.0" "$work/hidden-signature"
printf '%s\n' '' 'fn Reveal(value Detail) -> i32 { return value.Number }' >> "$work/hidden-signature/src/answer.ax"
expect 1 1404-signature "$axiom" pkg manifest view add-export 1 answer.Reveal --workspace "$work/hidden-signature"
grep -Fq 'type answer.Detail hidden from the view' "$evidence/1404-signature.err"

# 1405. Alias routing and every transitive dependency edge carry their selected view.
cp -R "$fixtures/consumer/alias" "$work/alias"
"$axiom" pkg resolve --repo "$answer_repo" --cache "$answer_cache" "$work/alias"
"$axiom" build --locked --offline --cache "$answer_cache" -o "$work/alias.axb" "$work/alias"
[ "$("$axiom" run "$work/alias.axb")" = 42 ] || fail 'dependency alias did not run for 42'
transitive_repo=$work/transitive-repo
transitive_cache=$work/transitive-cache
stage_repository "$transitive_repo" "$fixtures/transitive/leaf" "$fixtures/transitive/middle"
cp -R "$fixtures/transitive/client" "$work/transitive"
"$axiom" pkg resolve --repo "$transitive_repo" --cache "$transitive_cache" "$work/transitive"
expect 1 1405-transitive "$axiom" build --locked --offline --cache "$transitive_cache" -o "$work/transitive.axb" "$work/transitive"
grep -Fq 'example.axiom/leaf@1.0.0 view 1 does not export leaf.Double' "$evidence/1405-transitive.err"
cp -R "$fixtures/transitive/conflict" "$work/conflict"
expect 1 1405-conflict "$axiom" pkg resolve --repo "$transitive_repo" --cache "$transitive_cache" "$work/conflict"
grep -Fq 'conflicting dependency' "$evidence/1405-conflict.err"
[ ! -e "$work/conflict/axiom.lock" ] || fail 'conflicting views published a lock'

# 1406. Existing lock/payload failures remain side-effect free, and ordinary controls still build.
cp -R "$fixtures/consumer/view-1" "$work/unavailable"
sed 's/"api": "1"/"api": "3"/' "$fixtures/consumer/view-1/axiom.json" > "$work/unavailable/axiom.json"
expect 1 1406-unavailable "$axiom" pkg resolve --repo "$answer_repo" --cache "$work/unavailable-cache" "$work/unavailable"
grep -Fq 'unavailable API view 3' "$evidence/1406-unavailable.err"
[ ! -e "$work/unavailable/axiom.lock" ] && [ ! -e "$work/unavailable-cache" ] || fail 'unavailable view changed lock or cache'
cp -R "$fixtures/consumer/view-1" "$work/stale"
"$axiom" pkg resolve --repo "$answer_repo" --cache "$work/stale-cache" "$work/stale"
cp "$work/stale/axiom.lock" "$work/stale.lock"
sed 's/"api": "1"/"api": "2"/' "$fixtures/consumer/view-1/axiom.json" > "$work/stale/axiom.json"
expect 1 1406-stale "$axiom" build --locked --offline --cache "$work/stale-cache" -o "$work/stale.axb" "$work/stale"
grep -Fq 'stale or invalid lockfile' "$evidence/1406-stale.err"
cmp "$work/stale.lock" "$work/stale/axiom.lock"
[ ! -e "$work/stale.axb" ] || fail 'stale lock published an artifact'
cp -R "$fixtures/consumer/view-2" "$work/corrupt"
"$axiom" pkg resolve --repo "$answer_repo" --cache "$work/corrupt-cache" "$work/corrupt"
printf '%s\n' '// corrupt' >> "$work/corrupt-cache/sha256/$answer_digest/src/answer.ax"
find "$work/corrupt-cache" -type f -exec shasum -a 256 {} \; | LC_ALL=C sort > "$work/corrupt.before"
expect 1 1406-corrupt "$axiom" build --locked --offline --cache "$work/corrupt-cache" -o "$work/corrupt.axb" "$work/corrupt"
grep -Fq 'corrupt payload' "$evidence/1406-corrupt.err"
find "$work/corrupt-cache" -type f -exec shasum -a 256 {} \; | LC_ALL=C sort > "$work/corrupt.after"
cmp "$work/corrupt.before" "$work/corrupt.after"
[ ! -e "$work/corrupt.axb" ] || fail 'corrupt payload published an artifact'
"$axiom" build -o "$work/direct.axb" "$fixtures/controls/direct.ax"
[ "$("$axiom" run "$work/direct.axb")" = 42 ] || fail 'direct-file control failed'
"$axiom" build -o "$work/no-dependency.axb" "$fixtures/controls/no-dependency"
[ "$("$axiom" run "$work/no-dependency.axb")" = 42 ] || fail 'no-dependency control failed'

shasum -a 256 "$answer_repo/snapshot.json" "$transitive_repo/snapshot.json" "$work/view-1/axiom.lock" "$work/view-2/axiom.lock" > "$evidence/SHA256SUMS"
echo 'PASS M14 cases 1401–1406 dependency API-view enforcement'
