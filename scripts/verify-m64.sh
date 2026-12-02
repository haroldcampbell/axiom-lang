#!/bin/sh
set -eu
export LC_ALL=C LANG=C

if [ "$#" -ne 1 ]; then
  echo 'usage: sh scripts/verify-m64.sh EMPTY_EVIDENCE_DIR' >&2
  exit 2
fi
mkdir -p "$1"
evidence=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
cd "$(dirname "$0")/.."
root=$PWD
release=$root/release/darwin-arm64
runner=${AXIOM_RUNNER:-$release/axiom}
builder=${AXIOM_BUILDER:-$release/compiler.axb}
reference=${AXIOM_M64_REFERENCE_BACKEND:-}
scratch=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m64-verify.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' HUP INT TERM
unset AXIOM_NATIVE_LISTING AXIOM_COMPILER_CACHE AXIOM_COMPILER_TRACE AXIOM_STDLIB

fail() { echo "FAIL M6.4: $*" >&2; exit 1; }
compile() { "$runner" run "$builder" -- build -o "$2" "$1"; }
status42() {
  observed=0
  "$@" || observed=$?
  [ "$observed" -eq 42 ] || fail "expected exit 42, observed $observed"
}
native() { "$runner" run "$scratch/backend.axb" -- build -o "$2" "$1"; }
listed() { AXIOM_NATIVE_LISTING="$3" "$runner" run "$scratch/backend.axb" -- build -o "$2" "$1"; }

compile "$root/bootstrap/native.backend.ax" "$scratch/backend.axb"
cp "$root/bootstrap/native.arm64.ax" "$root/testdata/m64/638-aarch64/encoder.ax" "$scratch/"
compile "$scratch/encoder.ax" "$scratch/encoder.axb"
[ "$("$runner" run "$scratch/encoder.axb")" = 42 ] || fail 'encoder vectors or operand bounds'

mkdir "$scratch/renamed-alpha" "$scratch/renamed-omega"
for source in "$root/testdata/m64/638-aarch64/tag.ax" "$root"/testdata/m62/627-aarch64/*.ax; do
  label=$(basename "$source" .ax)
  [ "$label" != unsupported ] || continue
  input=$scratch/$label.axb
  compile "$source" "$input"
  native "$input" "$scratch/$label.plain"
  status42 "$scratch/$label.plain"
  if [ -n "$reference" ]; then
    "$runner" run "$reference" -- build -o "$scratch/$label.reference" "$input"
    cmp "$scratch/$label.reference" "$scratch/$label.plain"
  fi
  for variant in renamed-alpha renamed-omega; do
    listed "$input" "$scratch/$variant/$label" "$scratch/$variant/$label.tsv"
    cmp "$scratch/$label.plain" "$scratch/$variant/$label"
  done
  cmp "$scratch/renamed-alpha/$label.tsv" "$scratch/renamed-omega/$label.tsv"
  cp "$scratch/renamed-alpha/$label.tsv" "$evidence/$label.tsv"
  otool -s __TEXT __text "$scratch/$label.plain" | awk 'NR > 2 { for (i=2; i<=NF; i++) print tolower($i) }' > "$scratch/$label.words"
  awk -F '\t' 'NR > 2 { if ($1 != (NR-3)*4 || $3 == "") exit 1; print $2 }' "$evidence/$label.tsv" > "$scratch/$label.listed"
  cmp "$scratch/$label.words" "$scratch/$label.listed"
  shasum -a 256 "$scratch/$label.plain" >> "$evidence/probes.sha256"
done

awk -F '\t' '
  prev == "8b000000" && $2 == "91000400" && $3 == "add" && $4 == "x0, x0, #1" { found=1 }
  { prev=$2 }
  END { exit !found }
' "$evidence/tag.tsv" || fail 'missing native.Tag instructions'

awk -F '\t' '
  function hex(s,    n,j) {
    n=0
    for (j=1; j<=length(s); j++) n=n*16+index("0123456789abcdef",substr(s,j,1))-1
    return n
  }
  FNR == 1 { file++ }
  FNR > 2 && $5 != "" { labels[file SUBSEP $1]=1 }
  FNR > 2 && ($3 == "b" || $3 == "bl" || $3 ~ /^b\./) {
    pc=$1+0
    if ($6 !~ /^[0-9]+$/) bad=1
    word=hex($2)
    span=67108864
    if ($3 ~ /^b\./) {
      span=524288
      word=int(word/32)
      conditional=1
    }
    displacement=word%span
    if (displacement>=span/2) displacement-=span
    if (pc+displacement*4 != $6+0 || $4 != $6) bad=1
    targets[file SUBSEP $6]=1
    if ($6 > pc) forward=1
    if ($6 < pc) backward=1
    if ($3 == "bl") linked=1
  }
  END {
    for (key in targets) if (!(key in labels)) bad=1
    exit (bad || !forward || !backward || !linked || !conditional)
  }
' "$evidence/control.tsv" "$evidence/calls.tsv" || fail 'missing or incorrect resolved branches'

compile "$root/testdata/m64/639-fixups/unresolved.ax" "$scratch/unresolved.axb"
observed=0
listed "$scratch/unresolved.axb" "$scratch/unresolved" "$scratch/unresolved.tsv" \
  > "$evidence/unresolved.out" 2> "$evidence/unresolved.err" || observed=$?
[ "$observed" -eq 1 ] || fail 'unresolved branch must reject before publication'
[ ! -e "$scratch/unresolved" ] && [ ! -e "$scratch/unresolved.tsv" ] || fail 'unresolved branch published output'
grep -Fq 'unresolved branch target missingBranchTarget' "$evidence/unresolved.err"

compile "$root/testdata/m64/638-aarch64/invalid-register.ax" "$scratch/invalid-register.axb"
observed=0
native "$scratch/invalid-register.axb" "$scratch/invalid-register" \
  > "$evidence/invalid-register.out" 2> "$evidence/invalid-register.err" || observed=$?
[ "$observed" -eq 1 ] && [ ! -e "$scratch/invalid-register" ] || fail 'invalid register published output'
grep -Fq 'instruction operands do not fit the AArch64 form' "$evidence/invalid-register.err"

printf 'existing executable\n' > "$scratch/existing"
observed=0
listed "$scratch/tag.axb" "$scratch/existing" "$scratch/unexpected.tsv" \
  > "$evidence/existing.out" 2> "$evidence/existing.err" || observed=$?
[ "$observed" -eq 2 ] && [ ! -e "$scratch/unexpected.tsv" ] || fail 'executable collision published a listing'
grep -Fxq 'existing executable' "$scratch/existing"
printf 'existing listing\n' > "$scratch/existing.tsv"
observed=0
listed "$scratch/tag.axb" "$scratch/unexpected" "$scratch/existing.tsv" \
  > "$evidence/listing-collision.out" 2> "$evidence/listing-collision.err" || observed=$?
[ "$observed" -eq 2 ] && [ ! -e "$scratch/unexpected" ] || fail 'listing collision published an executable'
grep -Fxq 'existing listing' "$scratch/existing.tsv"

otool -l "$scratch/tag.plain" > "$evidence/macho.layout"
codesign --verify --strict "$scratch/tag.plain"
printf 'PASS M6.4 encoding, listings, fixups, Mach-O and publication\n'
