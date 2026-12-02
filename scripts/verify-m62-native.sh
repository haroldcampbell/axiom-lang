#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m62-native.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi

mkdir -p "$1"
artifacts=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$artifacts")" ] || { echo 'artifact directory must be empty' >&2; exit 2; }

# Keep disposable products out of the evidence directory.  In particular, do
# not leave multi-megabyte executables and compiler inputs behind when a native
# process is interrupted or killed by a resource limit.
scratch_parent=${TMPDIR:-/tmp}
scratch=$(mktemp -d "$scratch_parent/axiom-m62-native.XXXXXX")
cleanup() {
  chmod -R u+w "$scratch" 2>/dev/null || true
  rm -rf "$scratch"
}
trap cleanup EXIT HUP INT TERM

cd "$(dirname "$0")/.."
root=$PWD
runner=${AXIOM_RUNNER:-$root/release/darwin-arm64/axiom}
compiler=${AXIOM_BUILDER:-$root/release/darwin-arm64/compiler.axb}
test -x "$runner"
test -f "$compiler"

fail() { echo "FAIL M6.2 native backend: $*" >&2; exit 1; }
compile_abf() {
  source=$1
  output=$2
  "$runner" run "$compiler" -- build -o "$output" "$source"
}

compile_abf "$root/bootstrap/native.backend.ax" "$scratch/native-backend.axb"

sentinels=$scratch/sentinels
mkdir "$sentinels"
mkdir "$scratch/home" "$scratch/tmp"
sentinel_log=$artifacts/sentinel.log
for tool in go gofmt cgo python python3 clang cc gcc ld xcrun swift swiftc zig rustc cargo codesign install_name_tool; do
  script=$sentinels/$tool
  {
    echo '#!/bin/sh'
    echo "echo $tool >> '$sentinel_log'"
    echo 'exit 99'
  } > "$script"
  chmod 755 "$script"
done

for variant in renamed-alpha renamed-omega; do
  root_out=$scratch/$variant
  mkdir "$root_out"
  for source in \
    "$root/testdata/m62/627-native-backend/main.ax" \
    "$root/testdata/m62/627-aarch64/arithmetic.ax" \
    "$root/testdata/m62/627-aarch64/calls.ax" \
    "$root/testdata/m62/627-aarch64/control.ax" \
    "$root/testdata/m62/627-aarch64/memory.ax"
  do
    name=$(basename "$(dirname "$source")")-$(basename "$source" .ax)
    compile_abf "$source" "$root_out/$name.axb"
    env -i HOME="$scratch/home" TMPDIR="$scratch/tmp" LC_ALL=C \
      PATH="$sentinels:/usr/bin:/bin" \
      "$runner" run "$scratch/native-backend.axb" -- build -o "$root_out/$name" "$root_out/$name.axb"
    observed=0
    "$root_out/$name" || observed=$?
    [ "$observed" -eq 42 ] || fail "$name returned $observed"
  done
done

diff -ru "$scratch/renamed-alpha" "$scratch/renamed-omega"
[ ! -s "$sentinel_log" ] || fail 'backend invoked a banned implementation tool'
(cd "$scratch/renamed-alpha" && find . -type f -print | LC_ALL=C sort | while IFS= read -r path; do shasum -a 256 "$path"; done) > "$artifacts/renamed-alpha.inventory"
(cd "$scratch/renamed-omega" && find . -type f -print | LC_ALL=C sort | while IFS= read -r path; do shasum -a 256 "$path"; done) > "$artifacts/renamed-omega.inventory"
cmp "$artifacts/renamed-alpha.inventory" "$artifacts/renamed-omega.inventory"

unsupported=$scratch/unsupported.axb
compile_abf "$root/testdata/m62/627-aarch64/unsupported.ax" "$unsupported"
observed=0
env -i HOME="$scratch/home" TMPDIR="$scratch/tmp" LC_ALL=C \
  PATH="$sentinels:/usr/bin:/bin" \
  "$runner" run "$scratch/native-backend.axb" -- build -o "$scratch/unsupported" "$unsupported" \
  >"$artifacts/unsupported.out" 2>"$artifacts/unsupported.err" || observed=$?
[ "$observed" -eq 1 ] || fail "unsupported input returned $observed"
[ ! -e "$scratch/unsupported" ] || fail 'unsupported input published an executable'

probe=$scratch/renamed-alpha/627-native-backend-main
file "$probe" | grep -Fq 'Mach-O 64-bit executable arm64'
otool -l "$probe" > "$artifacts/macho.layout"
for field in $(cat "$root/testdata/m62/628-macho/layout.txt"); do
  case "$field" in
    mach_header_64) file "$probe" | grep -Fq 'Mach-O 64-bit executable arm64' ;;
    load_commands) grep -Fq 'Load command' "$artifacts/macho.layout" ;;
    text_segment) grep -Fq '__TEXT' "$artifacts/macho.layout" ;;
    data_segment) grep -Fq '__DATA' "$artifacts/macho.layout" ;;
    linkedit_segment) grep -Fq '__LINKEDIT' "$artifacts/macho.layout" ;;
    entry_point) grep -Fq 'LC_MAIN' "$artifacts/macho.layout" ;;
    dynamic_imports) grep -Fq 'LC_DYLD_INFO_ONLY' "$artifacts/macho.layout" ;;
    relocations) dyld_info -fixups "$probe" > "$artifacts/macho.fixups" ;;
    symbol_and_string_tables) grep -Fq 'LC_SYMTAB' "$artifacts/macho.layout"; grep -Fq 'LC_DYSYMTAB' "$artifacts/macho.layout" ;;
    required_signature_or_executable_metadata) grep -Fq 'LC_CODE_SIGNATURE' "$artifacts/macho.layout" ;;
    source_manifest_digest) shasum -a 256 "$root/bootstrap/native.backend.ax" > "$artifacts/native-source.sha256" ;;
    *) fail "unknown layout field $field" ;;
  esac
done
codesign --verify --strict "$probe"

printf 'PASS 627 deterministic Axiom AArch64 backend\n'
printf 'PASS 628 deterministic Axiom Mach-O construction and publication\n'
