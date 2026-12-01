#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m42.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
run=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$run")" ] || { echo 'artifact directory must be empty' >&2; exit 2; }

cd "$(dirname "$0")/.."
: "${AXIOM_GO:?set AXIOM_GO to the absolute private Go executable path}"
export GOEXPERIMENT=enums GOTOOLCHAIN=local
fixtures=$PWD/testdata/m42

expect() {
  _expect_status=$1
  _expect_name=$2
  shift 2
  _expect_actual=0
  "$@" >"$run/$_expect_name.stdout" 2>"$run/$_expect_name.stderr" || _expect_actual=$?
  if [ "$_expect_actual" != "$_expect_status" ]; then
    sed -n '1,40p' "$run/$_expect_name.stdout" "$run/$_expect_name.stderr" >&2
    printf '%s: expected status %s, got %s\n' "$_expect_name" "$_expect_status" "$_expect_actual" >&2
    exit 1
  fi
}

expect_absent() {
  [ ! -e "$1" ] || { echo "unexpected output: $1" >&2; exit 1; }
}

check_42() {
  _check_name=$1
  _check_input=$2
  "$axiom" build -o "$run/$_check_name" "$_check_input"
  "$run/$_check_name" >"$run/$_check_name.run.stdout" 2>"$run/$_check_name.run.stderr"
  printf '42\n' >"$run/$_check_name.expected"
  cmp "$run/$_check_name.expected" "$run/$_check_name.run.stdout"
  [ ! -s "$run/$_check_name.run.stderr" ]
}

./scripts/test.sh
./scripts/install.sh "$run/install"
axiom=$run/install/bin/axiom

# 461: package entry and mandatory manifest.
check_42 461-crm "$fixtures/base"
cp -R "$fixtures/base" "$run/461-no-manifest"
mv "$run/461-no-manifest/axiom.json" "$run/461-no-manifest/axiom.saved"
expect 1 461-no-manifest "$axiom" build -o "$run/461-no-manifest-bin" "$run/461-no-manifest"
expect_absent "$run/461-no-manifest-bin"

# 462: missing, misplaced, duplicate, reserved, and invalid entries.
cp -R "$fixtures/base" "$run/462-missing"
mv "$run/462-missing/src/main.ax" "$run/462-missing/src/main.saved"
expect 1 462-missing "$axiom" build -o "$run/462-missing-bin" "$run/462-missing"
grep -Fq 'expected src/main.ax with module main' "$run/462-missing.stderr"

cp -R "$fixtures/base" "$run/462-misplaced"
mv "$run/462-misplaced/src/main.ax" "$run/462-misplaced/src/entry.ax"
expect 1 462-misplaced "$axiom" build -o "$run/462-misplaced-bin" "$run/462-misplaced"
grep -Fq 'AX101:' "$run/462-misplaced.stderr"

cp -R "$fixtures/base" "$run/462-duplicate"
printf '\nfn main() -> i32 { return 0 }\n' >>"$run/462-duplicate/src/main.ax"
expect 1 462-duplicate "$axiom" build -o "$run/462-duplicate-bin" "$run/462-duplicate"
grep -Fq 'duplicate declaration main' "$run/462-duplicate.stderr"

cp -R "$fixtures/base" "$run/462-reserved"
printf '\nfn main() -> i32 { return 0 }\n' >>"$run/462-reserved/src/deals/value.ax"
expect 1 462-reserved "$axiom" build -o "$run/462-reserved-bin" "$run/462-reserved"
grep -Fq 'fn main is reserved for module main' "$run/462-reserved.stderr"

cp -R "$fixtures/base" "$run/462-signature"
ruby -e 'p=ARGV[0]; s=File.binread(p).sub("fn main() -> i32", "fn main(value i32) -> i32"); File.binwrite(p,s)' "$run/462-signature/src/main.ax"
expect 1 462-signature "$axiom" build -o "$run/462-signature-bin" "$run/462-signature"
grep -Fq 'expected fn main() -> i32' "$run/462-signature.stderr"

# 463: the M4.1 package-root entry is rejected, then migrated.
cp -R "$fixtures/base" "$run/463-legacy"
printf 'module crm\n\nfn main() -> i32 { return 42 }\n' >"$run/463-legacy/src/main.ax"
expect 1 463-legacy "$axiom" build -o "$run/463-legacy-bin" "$run/463-legacy"
grep -Fq 'module main' "$run/463-legacy.stderr"
check_42 463-migrated "$fixtures/base"

# 464: libraries and tests do not require an application entry.
"$axiom" api emit --view 1 "$fixtures/library" >"$run/464-library.json"
grep -Fq '"library","function","Answer"' "$run/464-library.json"
"$axiom" test "$fixtures/library-tests" >"$run/464-tests.stdout"
grep -Fq '1 tests, 0 failures' "$run/464-tests.stdout"

# 465-466: short/canonical imports, ambiguity, and visibility.
cp -R "$fixtures/base" "$run/465-canonical"
ruby -e 'p=ARGV[0]; s=File.binread(p); %w[companies contacts deals].each { |n| s=s.gsub("use #{n}", "use crm.#{n}").gsub("#{n}.Value()", "crm.#{n}.Value()") }; File.binwrite(p,s)' "$run/465-canonical/src/main.ax"
check_42 465-canonical-bin "$run/465-canonical"

cp -R "$fixtures/base" "$run/466-ambiguous"
ruby -e 'p=ARGV[0]; s=File.binread(p).sub("companies.Value() + contacts.Value() + deals.Value()", "Value()"); File.binwrite(p,s)' "$run/466-ambiguous/src/main.ax"
expect 1 466-ambiguous "$axiom" build -o "$run/466-ambiguous-bin" "$run/466-ambiguous"
grep -Fq 'ambiguous name Value' "$run/466-ambiguous.stderr"

cp -R "$fixtures/base" "$run/466-private"
printf '\nfn hidden() -> i32 { return 42 }\n' >>"$run/466-private/src/companies/value.ax"
ruby -e 'p=ARGV[0]; s=File.binread(p).sub("companies.Value() + contacts.Value() + deals.Value()", "companies.hidden()"); File.binwrite(p,s)' "$run/466-private/src/main.ax"
expect 1 466-private "$axiom" build -o "$run/466-private-bin" "$run/466-private"
grep -Fq 'unresolved or private name companies.hidden' "$run/466-private.stderr"

# 467: a dependency alias cannot silently shadow a local child shorthand.
mkdir -p "$run/467-dependency/src" "$run/467-repository/payloads/sha256" "$run/467-cache"
printf '%s\n' '{"schema":1,"package":"example.axiom/dependency","release":"1.0.0","source":"src","dependencies":{},"apiViews":{"1":["dependency.Value"]}}' >"$run/467-dependency/axiom.json"
printf 'module dependency\n\nfn Value() -> i32 { return 1 }\n' >"$run/467-dependency/src/value.ax"
digest=$(ruby -rdigest -e 'root=ARGV[0]; h=Digest::SHA256.new; h << "AXIOM-PACKAGE-1\n"; ["axiom.json","src/value.ax"].each { |f| d=File.binread(File.join(root,f)); h << f << "\0" << d.bytesize.to_s << "\n" << d }; print h.hexdigest' "$run/467-dependency")
mkdir -p "$run/467-repository/payloads/sha256/$digest/src"
cp "$run/467-dependency/axiom.json" "$run/467-repository/payloads/sha256/$digest/axiom.json"
cp "$run/467-dependency/src/value.ax" "$run/467-repository/payloads/sha256/$digest/src/value.ax"
printf '{"schema":1,"packages":[{"package":"example.axiom/dependency","release":"1.0.0","digest":"%s"}]}\n' "$digest" >"$run/467-repository/snapshot.json"
cp -R "$fixtures/base" "$run/467-collision"
ruby -rjson -e 'p=ARGV[0]; m=JSON.parse(File.read(p)); m["dependencies"]={"companies"=>{"package"=>"example.axiom/dependency","release"=>"1.0.0","api"=>"1"}}; File.write(p,JSON.generate(m)+"\n")' "$run/467-collision/axiom.json"
"$axiom" pkg resolve --repo "$run/467-repository" --cache "$run/467-cache" "$run/467-collision"
expect 1 467-collision "$axiom" build --locked --offline --cache "$run/467-cache" -o "$run/467-collision-bin" "$run/467-collision"
grep -Fq 'collides with a dependency alias' "$run/467-collision.stderr"
cp -R "$run/467-collision" "$run/467-qualified"
ruby -e 'p=ARGV[0]; s=File.binread(p).sub("use companies", "use crm.companies").gsub("companies.Value()", "crm.companies.Value()"); File.binwrite(p,s)' "$run/467-qualified/src/main.ax"
"$axiom" build --locked --offline --cache "$run/467-cache" -o "$run/467-qualified-bin" "$run/467-qualified"
"$run/467-qualified-bin" >"$run/467-qualified.run.stdout"
grep -Fxq '42' "$run/467-qualified.run.stdout"

# 469-470: explicit file selection and legacy migration.
for item in first:42 second:7; do
  name=${item%:*}
  value=${item#*:}
  "$axiom" build -o "$run/469-$name" "$fixtures/files/$name.ax"
  "$run/469-$name" >"$run/469-$name.run.stdout"
  grep -Fxq "$value" "$run/469-$name.run.stdout"
done
for name in legacy-headerless legacy-named; do
  expect 1 "470-$name" "$axiom" build -o "$run/470-$name-bin" "$fixtures/files/$name.ax"
  grep -Fq 'expected module main' "$run/470-$name.stderr"
  expect_absent "$run/470-$name-bin"
done
{ printf 'module main\n'; cat "$fixtures/files/legacy-headerless.ax"; } >"$run/470-headerless-migrated.ax"
sed '1s/.*/module main/' "$fixtures/files/legacy-named.ax" >"$run/470-named-migrated.ax"
check_42 470-headerless-migrated "$run/470-headerless-migrated.ax"
check_42 470-named-migrated "$run/470-named-migrated.ax"

# Current-compiler regression staging preserves the historical fixture bytes.
mkdir -p "$run/regressions/conformance" "$run/regressions"
cp -R testdata/m41/regressions/m2 "$run/regressions/m2"
for source in testdata/m41/regressions/conformance/*.ax; do
  target=$run/regressions/conformance/$(basename "$source")
  { printf 'module main\n'; cat "$source"; } >"$target"
done
for source in "$run"/regressions/m2/[0-9]*.ax; do
  sed '1s/.*/module main/' "$source" >"$source.next"
  mv "$source.next" "$source"
done
for source in returns-42.ax; do check_42 "regression-$source" "$run/regressions/conformance/$source"; done
for source in 201-functions-and-closures.ax 221-multiple-results.ax 224-records-and-collections.ax; do
  check_42 "regression-$source" "$run/regressions/m2/$source"
done
for entry in \
  wrong-return-type.ax:AX102 literal-out-of-range.ax:AX102 addition-overflow.ax:AX102; do
  source=${entry%:*}; code=${entry#*:}
  expect 1 "regression-$source" "$axiom" build -o "$run/regression-$source-bin" "$run/regressions/conformance/$source"
  grep -Fq "$code:" "$run/regression-$source.stderr"
done
for entry in \
  202-invalid-condition.ax:AX102 203-missing-return.ax:AX102 204-wrong-argument.ax:AX102 \
  205-wrong-arity.ax:AX102 206-wrong-callback-signature.ax:AX102 207-mutable-capture.ax:AX102 \
  208-private-member.ax:AX102 209-missing-module.ax:AX104 210-import-cycle.ax:AX104 \
  211-malformed-expression.ax:AX101 213-omitted-result-arrow.ax:AX101 214-parameter-assignment.ax:AX102 \
  215-duplicate-import.ax:AX103 216-duplicate-declaration.ax:AX102 217-unexpected-eof.ax:AX101 \
  218-transformed-token.ax:AX102 220-dangling-result-arrow.ax:AX101 222-captured-assignment.ax:AX102 \
  223-missing-entry.ax:AX102; do
  source=${entry%:*}; code=${entry#*:}
  expect 1 "regression-$source" "$axiom" build -o "$run/regression-$source-bin" "$run/regressions/m2/$source"
  grep -Fq "$code:" "$run/regression-$source.stderr"
done

# M4.1 syntax and maintained current examples.
for source in 451-primitives 452-any 453-characters; do
  sed '1s/.*/module main/' "testdata/m41/$source.ax" >"$run/$source.ax"
  check_42 "regression-$source" "$run/$source.ax"
done
./lang-examples/verify.sh "$axiom"

# 468: verify current handbook programs when the parent documentation checkout is present.
handbook=$PWD/../lang-docs-generated
if [ -d "$handbook/examples" ]; then
  for source in "$handbook"/examples/*.ax; do
    grep -q '^fn main()' "$source" || continue
    name=$(basename "$source" .ax)
    "$axiom" build -o "$run/468-$name" "$source"
  done
fi

# 471: seed -> A1 -> A2 and consistent entry enforcement.
./scripts/build-seed.sh "$run/seed"
"$run/seed" build -o "$run/a1" bootstrap/compiler.ax
"$run/a1" build -o "$run/a2" bootstrap/compiler.ax
for stage in seed a1 a2; do
  "$run/$stage" build -o "$run/471-$stage-valid" "$fixtures/files/first.ax"
  "$run/471-$stage-valid" >"$run/471-$stage-valid.stdout"
  grep -Fxq '42' "$run/471-$stage-valid.stdout"
  expect 1 "471-$stage-invalid" "$run/$stage" build -o "$run/471-$stage-invalid-bin" "$fixtures/files/legacy-named.ax"
  grep -Fq 'expected module main' "$run/471-$stage-invalid.stderr"
done

echo 'PASS M4.2 installed distribution, regressions, examples, and self-rebuild'
