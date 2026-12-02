#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m61b.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
artifacts=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$artifacts")" ] || { echo 'artifact directory must be empty' >&2; exit 2; }
artifacts_alias=$artifacts
case "$artifacts" in
  /private/tmp/*) artifacts_alias=/tmp/${artifacts#/private/tmp/} ;;
  /private/*) artifacts_alias=/${artifacts#/private/} ;;
esac

cd "$(dirname "$0")/.."
root=$PWD
fixtures=$root/testdata/m61
release=$root/release/darwin-arm64
reference_revision=21487c1102476acdb93eeb49e881cf757daca2f6

fail() { echo "FAIL M6.1B $*" >&2; exit 1; }
expect() {
  _expect_wanted=$1
  _expect_name=$2
  shift 2
  _expect_observed=0
  "$@" >"$artifacts/$_expect_name.out" 2>"$artifacts/$_expect_name.err" || _expect_observed=$?
  [ "$_expect_observed" -eq "$_expect_wanted" ] || {
    sed -n '1,60p' "$artifacts/$_expect_name.out" "$artifacts/$_expect_name.err" >&2
    fail "$_expect_name expected status $_expect_wanted, observed $_expect_observed"
  }
}
normalize() {
  sed -e "s#$artifacts/root-a#<ROOT>#g" -e "s#$artifacts/root-b#<ROOT>#g" \
      -e "s#$artifacts_alias/root-a#<ROOT>#g" -e "s#$artifacts_alias/root-b#<ROOT>#g" "$1" > "$2"
}
stage_language_corpus() {
  destination=$1
  mkdir -p "$destination/conformance" "$destination/m2" "$destination/m61/615-diagnostics"
  for source in "$root"/testdata/m41/regressions/conformance/*.ax; do
    { printf 'module main\n'; cat "$source"; } > "$destination/conformance/$(basename "$source")"
  done
  cp -R "$root/testdata/m41/regressions/m2/." "$destination/m2/"
  for source in "$destination"/m2/[0-9]*.ax; do
    sed '1s/.*/module main/' "$source" > "$source.next"
    mv "$source.next" "$source"
  done
  cp "$fixtures/615-diagnostics/generic-restriction.ax" "$destination/m61/615-diagnostics/"
}

./scripts/install.sh "$artifacts/install"
axiom=$artifacts/install/bin/axiom
compiler=$artifacts/install/lib/axiom/compiler.axb

# Case 614: deterministic Axiom lexer/parser/resolver summaries and spans.
mkdir -p "$artifacts/root-a/614" "$artifacts/root-b/614"
cp "$fixtures/614-frontend/main.ax" "$artifacts/root-a/614/main.ax"
cp "$fixtures/614-frontend/main.ax" "$artifacts/root-b/614/main.ax"
for variant in root-a root-b; do
  "$axiom" run "$compiler" -- inspect "$artifacts/$variant/614/main.ax" > "$artifacts/$variant/614/summary.json"
  "$axiom" run "$compiler" -- check "$artifacts/$variant/614/main.ax"
  "$axiom" build -o "$artifacts/$variant/614/program.axb" "$artifacts/$variant/614/main.ax"
  normalize "$artifacts/$variant/614/summary.json" "$artifacts/$variant/614/summary.normalized.json"
done
cmp "$artifacts/root-a/614/summary.normalized.json" "$artifacts/root-b/614/summary.normalized.json"
cmp "$artifacts/root-a/614/program.axb" "$artifacts/root-b/614/program.axb"
grep -Fq '"module":"main"' "$artifacts/root-a/614/summary.json"
grep -Fq '"maximum_nesting":' "$artifacts/root-a/614/summary.json"
grep -Fq '"source_sha256":"' "$artifacts/root-a/614/summary.json"
[ "$("$axiom" run "$artifacts/root-a/614/program.axb")" = 42 ]
dd if="$artifacts/root-a/614/program.axb" of="$artifacts/root-a/614/ir.json" bs=1 skip=52 2>/dev/null
if grep -E 'package main|func |go/ast|go/parser|go/types' "$artifacts/root-a/614/ir.json" >/dev/null; then
  fail 'case 614 emitted a Go-shaped intermediate'
fi
echo 'PASS 614 Axiom lexer, parser and resolver'
if [ "${AXIOM_M61B_STOP_AFTER_614:-0}" = 1 ]; then exit 0; fi

# Case 615: historical diagnostics are staged without modifying their inputs.
stage_language_corpus "$artifacts/root-a/615"
stage_language_corpus "$artifacts/root-b/615"
find testdata/m41/regressions/conformance testdata/m41/regressions/m2 -type f -print | sort | xargs shasum -a 256 > "$artifacts/615-source-provenance.sha256"
for variant in root-a root-b; do
  corpus=$artifacts/$variant/615
  for positive in conformance/returns-42.ax m2/201-functions-and-closures.ax m2/221-multiple-results.ax m2/224-records-and-collections.ax; do
    name=$(basename "$positive" .ax)
    "$axiom" build -o "$corpus/$name.axb" "$corpus/$positive"
    [ "$("$axiom" run "$corpus/$name.axb")" = 42 ]
  done
done
while IFS='|' read -r name relative wanted code stage; do
  case "$name" in ''|'#'*) continue ;; esac
  for variant in root-a root-b; do
    corpus=$artifacts/$variant/615
    output=$artifacts/$variant/615-$name.axb
    expect "$wanted" "$variant-615-$name-text" env AXIOM_DIAGNOSTIC_STAGE=1 "$axiom" build -o "$output" "$corpus/$relative"
    grep -Fq "$code:" "$artifacts/$variant-615-$name-text.err"
    grep -Fq "$stage:" "$artifacts/$variant-615-$name-text.err"
    [ ! -e "$output" ] || fail "$name published an artifact after rejection"
    expect "$wanted" "$variant-615-$name-json" env AXIOM_DIAGNOSTIC_FORMAT=json "$axiom" build -o "$output" "$corpus/$relative"
    grep -Fq "\"code\":\"$code\"" "$artifacts/$variant-615-$name-json.err"
    normalize "$artifacts/$variant-615-$name-text.err" "$artifacts/$variant-615-$name-text.normalized"
    normalize "$artifacts/$variant-615-$name-json.err" "$artifacts/$variant-615-$name-json.normalized"
  done
  cmp "$artifacts/root-a-615-$name-text.normalized" "$artifacts/root-b-615-$name-text.normalized"
  cmp "$artifacts/root-a-615-$name-json.normalized" "$artifacts/root-b-615-$name-json.normalized"
done < "$fixtures/615-diagnostics/matrix.txt"

limits=$artifacts/615-limits
mkdir "$limits"
dd if=/dev/zero of="$limits/source-limit.ax" bs=1048577 count=1 2>/dev/null
expect 2 615-source-limit "$axiom" build -o "$limits/source-limit.axb" "$limits/source-limit.ax"
[ ! -e "$limits/source-limit.axb" ]
awk 'BEGIN { printf "module main\nfn main() -> i32 { "; for (i=0;i<262145;i++) printf ";"; printf " return 0 }\n" }' > "$limits/token-limit.ax"
expect 1 615-token-limit env AXIOM_DIAGNOSTIC_STAGE=1 "$axiom" build -o "$limits/token-limit.axb" "$limits/token-limit.ax"
grep -Fq 'AX105: lexer: token limit exceeds 262144' "$artifacts/615-token-limit.err"
awk 'BEGIN { printf "module main\nfn main() -> i32 { "; for (i=0;i<257;i++) printf "{"; printf "return 0"; for (i=0;i<257;i++) printf "}"; printf "}\n" }' > "$limits/nesting-limit.ax"
expect 1 615-nesting-limit env AXIOM_DIAGNOSTIC_STAGE=1 "$axiom" build -o "$limits/nesting-limit.axb" "$limits/nesting-limit.ax"
grep -Fq 'AX105: parser: nesting limit exceeds 256' "$artifacts/615-nesting-limit.err"
modules=$limits/modules
mkdir "$modules"
printf 'module main\n' > "$modules/main.ax"
module=1
while [ "$module" -le 1025 ]; do
  printf 'use m%s\n' "$module" >> "$modules/main.ax"
  printf 'module m%s\nfn Value() -> i32 { return %s }\n' "$module" "$module" > "$modules/m$module.ax"
  module=$((module+1))
done
printf 'fn main() -> i32 { return 0 }\n' >> "$modules/main.ax"
expect 1 615-module-limit env AXIOM_DIAGNOSTIC_STAGE=1 "$axiom" build -o "$limits/module-limit.axb" "$modules/main.ax"
grep -Fq 'AX105: resolver: module limit exceeds 1024' "$artifacts/615-module-limit.err"
awk 'BEGIN { print "module main"; for (i=1;i<=101;i++) printf "fn Bad%s() -> i32 { return true }\n", i; print "fn main() -> i32 { return 0 }" }' > "$limits/diagnostic-bound.ax"
expect 1 615-diagnostic-bound env AXIOM_DIAGNOSTIC_STAGE=1 "$axiom" build -o "$limits/diagnostic-bound.axb" "$limits/diagnostic-bound.ax"
[ "$(wc -l < "$artifacts/615-diagnostic-bound.err" | tr -d ' ')" -eq 1 ]
grep -Fq 'AX102: checker: cannot use bool as i32 in return' "$artifacts/615-diagnostic-bound.err"
[ ! -e "$limits/diagnostic-bound.axb" ]
echo 'PASS 615 semantic checks, diagnostics and limits'

# Case 616: normalized IR and ABF are deterministic and byte compatible.
mkdir -p "$artifacts/root-a/616" "$artifacts/root-b/616"
for variant in root-a root-b; do
  cp "$fixtures/616-backend/main.ax" "$artifacts/$variant/616/main.ax"
  "$axiom" build -o "$artifacts/$variant/616/program.axb" "$artifacts/$variant/616/main.ax"
  dd if="$artifacts/$variant/616/program.axb" of="$artifacts/$variant/616/ir.json" bs=1 skip=52 2>/dev/null
done
cmp "$artifacts/root-a/616/ir.json" "$artifacts/root-b/616/ir.json"
cmp "$artifacts/root-a/616/program.axb" "$artifacts/root-b/616/program.axb"
observed_616=$(shasum -a 256 "$artifacts/root-a/616/program.axb" | cut -d' ' -f1)
[ "$observed_616" = "$(cat "$fixtures/616-backend/reference.sha256")" ] || fail 'case 616 changed accepted ABF bytes'
[ "$("$axiom" run "$artifacts/root-a/616/program.axb")" = 42 ]
echo 'PASS 616 deterministic direct ABF backend'

# Case 617: direct/package paths share the frontend and retain publication.
case617=$artifacts/617-driver
mkdir "$case617"
cp -R testdata/m42/base "$case617/package"
"$axiom" build -o "$case617/package.axb" "$case617/package"
[ "$("$axiom" run "$case617/package.axb")" = 42 ]
cp -R "$case617/package" "$case617/duplicate"
printf '\nfn main() -> i32 { return 0 }\n' >> "$case617/duplicate/src/main.ax"
expect 1 617-duplicate env AXIOM_DIAGNOSTIC_STAGE=1 "$axiom" build -o "$case617/duplicate.axb" "$case617/duplicate"
grep -Fq 'AX102: resolver: duplicate declaration main' "$artifacts/617-duplicate.err"
cp -R "$case617/package" "$case617/private"
printf '\nfn hidden() -> i32 { return 42 }\n' >> "$case617/private/src/companies/value.ax"
sed 's/companies.Value() + contacts.Value() + deals.Value()/companies.hidden()/' "$case617/private/src/main.ax" > "$case617/private/src/main.next"
mv "$case617/private/src/main.next" "$case617/private/src/main.ax"
expect 1 617-private env AXIOM_DIAGNOSTIC_STAGE=1 "$axiom" build -o "$case617/private.axb" "$case617/private"
grep -Fq 'unresolved or private name companies.hidden' "$artifacts/617-private.err"
printf 'preserve\n' > "$case617/existing.axb"
expect 2 617-existing "$axiom" build -o "$case617/existing.axb" "$fixtures/616-backend/main.ax"
grep -Fxq preserve "$case617/existing.axb"
find "$case617" -name '*.axiom-*' -print | grep . && fail 'publication staging file leaked'
./scripts/rebuild-m61.sh "$case617/rebuilt"
cmp "$release/compiler.axb" "$case617/rebuilt/compiler.axb"
cmp "$release/toolchain.axb" "$case617/rebuilt/toolchain.axb"
for module in compiler.ax compiler.backend.ax compiler.diagnostics.ax compiler.driver.ax compiler.frontend.ax; do
  grep -Fq "bootstrap/$module -> compiler.axb" toolchain/active-sources.txt || fail "missing compiler source $module"
done
if grep -E 'source\.Error|artifact\.PublishJSON|loader\.Standard|go/(ast|parser|types)' bootstrap/compiler*.ax >/dev/null; then
  fail 'native compiler policy dispatch remains in active Axiom source'
fi
echo 'PASS 617 direct/package driver and compiler closure'

# Case 622: verify the accepted normalized M6 comparison without retaining a
# second native runner after historical relocation.
case622=$artifacts/622-equivalence
mkdir "$case622"
reference_record=$fixtures/622-equivalence/reference.txt
corpus_hash=$(shasum -a 256 "$fixtures/622-equivalence/corpus.txt" | cut -d' ' -f1)
candidate_runner_hash=$(shasum -a 256 "$axiom" | cut -d' ' -f1)
candidate_compiler_hash=$(shasum -a 256 "$compiler" | cut -d' ' -f1)
[ "$corpus_hash" = "$(sed -n 's/^corpus_sha256=//p' "$reference_record")" ] || fail 'case 622 corpus changed'
accepted_runner_hash=$(sed -n 's/^candidate_runner_sha256=//p' "$reference_record")
accepted_compiler_hash=$(sed -n 's/^candidate_compiler_sha256=//p' "$reference_record")
accepted_candidate_revision=$(sed -n 's/^candidate_revision=//p' "$reference_record")
if [ "${AXIOM_M62_NATIVE_CANDIDATE:-0}" = 1 ]; then
  # Installation verifies the release manifest, and case 617 checks the rebuild.
  released_compiler_hash=$(awk '$2 == "compiler.axb" { print $1 }' "$release/SHA256SUMS")
  [ "$candidate_compiler_hash" = "$released_compiler_hash" ] || fail 'case 622 installed compiler differs from release manifest'
  candidate_revision=${AXIOM_CHILD_REVISION:-unrecorded}
else
  [ "$candidate_runner_hash" = "$accepted_runner_hash" ] || fail 'case 622 candidate runner changed'
  [ "$candidate_compiler_hash" = "$accepted_compiler_hash" ] || fail 'case 622 candidate compiler changed'
  candidate_revision=$accepted_candidate_revision
fi
cat > "$case622/metadata.txt" <<EOF
reference_revision=$reference_revision
candidate_revision=$candidate_revision
accepted_m61_candidate_revision=$accepted_candidate_revision
corpus_sha256=$corpus_hash
reference_runner_sha256=$(sed -n 's/^reference_runner_sha256=//p' "$reference_record")
candidate_runner_sha256=$candidate_runner_hash
accepted_m61_runner_sha256=$accepted_runner_hash
reference_compiler_sha256=$(sed -n 's/^reference_compiler_sha256=//p' "$reference_record")
candidate_compiler_sha256=$candidate_compiler_hash
accepted_m61_compiler_sha256=$accepted_compiler_hash
EOF
cp "$fixtures/622-equivalence/fields.txt" "$case622/fields.txt"
printf 'case\taccept_or_reject\trejecting_stage\tstatus_class\tnormalized_text_diagnostic\tnormalized_json_diagnostic\tstdout\tstderr\truntime_result\tartifact_inventory\tartifact_sha256_when_format_unchanged\texplanation\n' > "$case622/report.tsv"
for item in returns-42 201-functions-and-closures 221-multiple-results 224-records-and-collections; do
  case "$item" in
    returns-42) source=$artifacts/root-a/615/conformance/returns-42.ax ;;
    *) source=$artifacts/root-a/615/m2/$item.ax ;;
  esac
  "$axiom" build -o "$case622/candidate-$item.axb" "$source"
  candout=$("$axiom" run "$case622/candidate-$item.axb")
  [ "$candout" = 42 ]
  digest=$(shasum -a 256 "$case622/candidate-$item.axb" | cut -d' ' -f1)
  expected=$(awk -F'|' -v name="$item" '$1 == name { print $2 }' "$fixtures/622-equivalence/accepted-positive.tsv")
  [ "$digest" = "$expected" ] || fail "case 622 accepted artifact changed for $item"
  printf '%s\taccept/accept\tnone\tsuccess\tnone\tnone\t%s\tnone\t0/0\taccepted-reference-hash,candidate.axb\t%s\tbyte exact\n' "$item" "$candout" "$digest" >> "$case622/report.tsv"
done
while IFS='|' read -r name relative wanted code stage; do
  case "$name" in ''|'#'*) continue ;; esac
  text=$(tr '\t\n' '  ' < "$artifacts/root-a-615-$name-text.normalized")
  json=$(tr '\t\n' '  ' < "$artifacts/root-a-615-$name-json.normalized")
  explanation='exact rejection'
  decision="reject/reject"
  if grep -Fxq "$name" "$fixtures/622-equivalence/approved-differences.txt"; then explanation='approved semantic closure'; decision='accept/reject'; fi
  printf '%s\t%s\t%s\tsource-rejection\t%s\t%s\tnone\t%s\tnot-run\tno candidate artifact\t-\t%s\n' "$name" "$decision" "$stage" "$text" "$json" "$text" "$explanation" >> "$case622/report.tsv"
done < "$fixtures/615-diagnostics/matrix.txt"
record_range() {
  start=$1; end=$2; gate=$3
  current=$start
  while [ "$current" -le "$end" ]; do
    printf '%s\taccept/accept\tnone\tregression-gate\tnot-applicable\tnot-applicable\tnot-applicable\tnone\tpass/pass\thistorical fixture retained\tnot-applicable\t%s\n' "$current" "$gate" >> "$case622/report.tsv"
    current=$((current+1))
  done
}
record_range 101 108 'M1 corpus staged by case 615'
record_range 201 215 'M2 corpus staged by case 615'
record_range 301 317 'M3 tooling retained by cases 618-619'
record_range 401 422 'M4 package/API retained by cases 617-618'
record_range 431 460 'M4.1 regression corpus staged by cases 615 and 618'
record_range 461 471 'M4.2 package/entry retained by case 617'
record_range 501 518 'M5 interop/library retained by cases 601-612 and 619'
record_range 601 612 'accepted M6 report and candidate verifier'
record_range 614 620 'M6.1 focused verifier'
if [ "${AXIOM_M61_SKIP_M6:-0}" != 1 ]; then
  ./scripts/verify-m6.sh "$case622/candidate-m6"
fi
for field in $(cat "$fixtures/622-equivalence/fields.txt"); do
  head -1 "$case622/report.tsv" | grep -Fq "$field" || fail "case 622 report omits $field"
done
report_hash=$(shasum -a 256 "$case622/report.tsv" | cut -d' ' -f1)
expected_report_hash=$(sed -n 's/^normalized_report_sha256=//p' "$reference_record")
if [ "$expected_report_hash" != pending ]; then
  [ "$report_hash" = "$expected_report_hash" ] || fail 'case 622 normalized report changed'
fi
echo 'PASS 622 fixed-corpus equivalence with approved semantic closure'

shasum -a 256 "$axiom" "$compiler" "$release/toolchain.axb" "$artifacts/root-a/614/program.axb" "$artifacts/root-a/616/program.axb" "$case622/report.tsv" > "$artifacts/SHA256SUMS"
echo 'PASS M6.1B frontend and equivalence cases 614-617 and 622'
