#!/bin/sh
set -eu

mode=distribution
case "${1:-}" in
  --compiler) mode=compiler; shift ;;
  --toolchain) mode=toolchain; shift ;;
  --assemble)
    mode=assemble
    [ "$#" -eq 4 ] || { echo 'usage: scripts/rebuild-m61.sh --assemble COMPILER TOOLCHAIN EMPTY_OUTPUT_DIRECTORY' >&2; exit 2; }
    compiled_compiler=$2
    compiled_toolchain=$3
    shift 3
    ;;
esac
if [ "$#" -ne 1 ] || [ -z "$1" ] || [ "${1#--}" != "$1" ]; then
  echo 'usage: scripts/rebuild-m61.sh [--compiler|--toolchain] EMPTY_OUTPUT_DIRECTORY' >&2
  exit 2
fi

mkdir -p "$1"
output=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$output")" ] || { echo 'output directory must be empty' >&2; exit 2; }

script_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
root=$(cd "$script_dir/.." && pwd -P)
release=
if [ -x "$root/release/darwin-arm64/axiom" ]; then
  release=$root/release/darwin-arm64
elif [ -x "$root/axiom" ]; then
  release=$root
elif [ -x "$root/../../bin/axiom" ]; then
  release=$root/../..
elif [ -z "${AXIOM_RUNNER:-}" ] || [ -z "${AXIOM_BUILDER:-}" ]; then
  echo 'rebuild: stage-0 runner not found' >&2
  exit 2
fi

runner=${AXIOM_RUNNER:-}
builder=${AXIOM_BUILDER:-}
if [ -z "$runner" ]; then
  if [ -x "$release/axiom" ]; then runner=$release/axiom; else runner=$release/bin/axiom; fi
fi
if [ -z "$builder" ]; then
  if [ -f "$release/compiler.axb" ]; then builder=$release/compiler.axb; else builder=$release/lib/axiom/compiler.axb; fi
fi
test -x "$runner"
test -f "$builder"

manifest=$root/toolchain/active-sources.txt
stage0=$root/toolchain/stage0.json
test -f "$manifest"
test -f "$stage0"
expected_runner=$(sed -n 's/.*"sha256":"\([0-9a-f]*\)".*/\1/p' "$stage0")
expected_runner=${AXIOM_EXPECTED_RUNNER_SHA256:-$expected_runner}
observed_runner=$(shasum -a 256 "$runner" | cut -d' ' -f1)
[ "$observed_runner" = "$expected_runner" ] || { echo 'rebuild: stage-0 runner checksum mismatch' >&2; exit 2; }

trace=${AXIOM_REBUILD_TRACE:-/dev/null}
: > "$trace"
printf 'runner darwin/arm64 %s\n' "$observed_runner" >> "$trace"
printf 'builder %s\n' "$(shasum -a 256 "$builder" | cut -d' ' -f1)" >> "$trace"

bridge_scratch=
cleanup() {
  if [ -n "$bridge_scratch" ]; then
    chmod -R u+w "$bridge_scratch" 2>/dev/null || true
    rm -rf "$bridge_scratch"
  fi
}
trap cleanup EXIT HUP INT TERM
if [ "$mode" != assemble ]; then
  scratch_parent=${TMPDIR:-/tmp}
  bridge_scratch=$(mktemp -d "$scratch_parent/axiom-m61-bridge.XXXXXX")
  "$root/scripts/bootstrap-m46-bridge.sh" "$runner" "$builder" "$root" "$bridge_scratch/compiler.axb"
  builder=$bridge_scratch/compiler.axb
  printf 'canonical-builder %s\n' "$(shasum -a 256 "$builder" | cut -d' ' -f1)" >> "$trace"
fi

if [ "$mode" = compiler ] || [ "$mode" = toolchain ]; then
  printf 'invoke runner compiler build %s.axb\n' "$mode" >> "$trace"
  "$runner" run "$builder" -- build -o "$output/$mode.axb" "$root/bootstrap/$mode.ax"
  echo "rebuilt development $mode.axb"
  exit 0
fi

while IFS= read -r record; do
  source=${record%% ->*}
  case "$source" in
    ''|'#'*) continue ;;
    /*|../*|*/../*) echo "invalid active source path: $source" >&2; exit 1 ;;
    *.go|*.go.txt|*.py|*.c|*.h|*.m|*.mm|*.swift|*.rs)
      echo "active source has forbidden implementation type: $source" >&2
      exit 1
      ;;
  esac
  test -f "$root/$source" || { echo "missing active source: $source" >&2; exit 1; }
  destination=$output/$source
  mkdir -p "$(dirname "$destination")"
  cp "$root/$source" "$destination"
  printf 'read %s\nwrite %s\n' "$source" "$source" >> "$trace"
done < "$manifest"

for required in bootstrap/compiler.ax bootstrap/toolchain.ax scripts/rebuild-m61.sh toolchain/active-sources.txt toolchain/host-abi.json toolchain/runner-dispatch.txt toolchain/stage0.json; do
  grep -Fq "$required ->" "$manifest" || { echo "undeclared active source: $required" >&2; exit 1; }
done

if [ "$mode" = assemble ]; then
  cp "$compiled_compiler" "$output/compiler.axb"
  cp "$compiled_toolchain" "$output/toolchain.axb"
  cp "$runner" "$output/axiom"
  chmod 755 "$output/axiom" "$output/scripts/rebuild-m62.sh"
elif "$runner" run "$builder" -- supports-build-pair >/dev/null 2>&1; then
  printf 'invoke runner compiler build-pair compiler.axb toolchain.axb\n' >> "$trace"
  "$runner" run "$builder" -- build-pair "$root/bootstrap/compiler.ax" "$output/compiler.axb" \
    "$root/bootstrap/toolchain.ax" "$output/toolchain.axb"
else
  printf 'invoke runner compiler build compiler.axb\n' >> "$trace"
  "$runner" run "$builder" -- build -o "$output/compiler.axb" "$root/bootstrap/compiler.ax"
  printf 'invoke runner compiler build toolchain.axb\n' >> "$trace"
  "$runner" run "$builder" -- build -o "$output/toolchain.axb" "$root/bootstrap/toolchain.ax"
fi

mkdir -p "$output/src/stdlib"
sed -n 's#^\(bootstrap/stdlib/[^/]*/module\.ax\) ->.*#\1#p' "$manifest" | while IFS= read -r source; do
  name=${source#bootstrap/stdlib/}
  name=${name%/module.ax}
  mkdir -p "$output/src/stdlib/$name"
  cp "$root/$source" "$output/src/stdlib/$name/module.ax"
done
cp "$manifest" "$output/ACTIVE-SOURCES.txt"
cp "$root/toolchain/host-abi.json" "$output/HOST-ABI.json"
cp "$root/toolchain/release/VERSION.json" "$output/VERSION.json"
cp "$root/toolchain/release/PROVENANCE.md" "$output/PROVENANCE.md"
cp "$root/toolchain/release/LICENSE-NOTICE" "$output/LICENSE-NOTICE"
chmod 755 "$output/scripts/rebuild-m61.sh"

manifest_hash=$(shasum -a 256 "$manifest" | cut -d' ' -f1)
builder_hash=$(shasum -a 256 "$builder" | cut -d' ' -f1)
compiler_hash=$(shasum -a 256 "$output/compiler.axb" | cut -d' ' -f1)
toolchain_hash=$(shasum -a 256 "$output/toolchain.axb" | cut -d' ' -f1)
stage0_revision=$(sed -n 's/.*"provenanceRevision":"\([0-9a-f]*\)".*/\1/p' "$stage0")
stage0_snapshot=$(sed -n 's/.*"implementationSnapshotSHA256":"\([0-9a-f]*\)".*/\1/p' "$stage0")
snapshot_field=
if [ -n "$stage0_snapshot" ]; then
  snapshot_field=",\"implementationSnapshotSHA256\":\"$stage0_snapshot\""
fi
dispatch_hash=$(shasum -a 256 "$root/toolchain/runner-dispatch.txt" | cut -d' ' -f1)
if [ "$mode" = assemble ]; then
  sed -e "s/\"sha256\":\"[a-f0-9]*\"/\"sha256\":\"$observed_runner\"/" \
    -e "s/\"dispatchSHA256\":\"[a-f0-9]*\"/\"dispatchSHA256\":\"$dispatch_hash\"/" \
    "$stage0" > "$output/toolchain/stage0.json"
fi
cat > "$output/PROVENANCE.json" <<EOF
{"schema":1,"sourceManifestSHA256":"$manifest_hash","runner":{"target":"darwin/arm64","provenanceRevision":"$stage0_revision","sha256":"$observed_runner","dispatchSHA256":"$dispatch_hash"$snapshot_field},"payloads":{"compiler.axb":{"builderSHA256":"$builder_hash","sha256":"$compiler_hash"},"toolchain.axb":{"builderSHA256":"$builder_hash","sha256":"$toolchain_hash"}}}
EOF

(cd "$output" && find . -type f ! -name SHA256SUMS -print | sed 's#^./##' | LC_ALL=C sort | while IFS= read -r path; do shasum -a 256 "$path"; done > SHA256SUMS)
printf 'write compiler.axb\nwrite toolchain.axb\nwrite release-metadata\n' >> "$trace"
echo 'rebuilt M6.1 portable toolchain'
