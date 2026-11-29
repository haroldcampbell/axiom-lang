#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m41.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
run=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$run")" ] || { echo 'artifact directory must be empty' >&2; exit 2; }
cd "$(dirname "$0")/.."
fixtures=$PWD/testdata/m41
regressions=$fixtures/regressions
m4=$regressions/m4
./scripts/install.sh "$run/install"
axiom=$run/install/bin/axiom

expect() {
  expected=$1
  case_name=$2
  shift 2
  actual=0
  "$@" >"$run/$case_name.stdout" 2>"$run/$case_name.stderr" || actual=$?
  if [ "$expected" != "$actual" ]; then
    sed -n '1,30p' "$run/$case_name.stdout" "$run/$case_name.stderr" >&2
    printf '%s: expected status %s, got %s\n' "$case_name" "$expected" "$actual" >&2
    exit 1
  fi
}

stage_package() {
  mkdir -p "$2/src"
  cp "$1" "$2/src/main.ax"
  printf '{"schema":1,"package":"example.axiom/demo","release":"1.0.0","source":"src","dependencies":{},"apiViews":%s}\n' "$3" >"$2/axiom.json"
}

printf '42\n' >"$run/expected"
check_build() {
  "$axiom" build -o "$run/$1" "$2"
  "$run/$1" >"$run/$1.stdout" 2>"$run/$1.stderr"
  cmp "$run/expected" "$run/$1.stdout"
  [ ! -s "$run/$1.stderr" ]
}

check_build bootstrap "$regressions/conformance/returns-42.ax"
expect 1 451-old-bootstrap "$axiom" build -o "$run/451-old-bootstrap-bin" \
  "$PWD/testdata/conformance/returns-42.ax"
grep -Fq 'AX002:' "$run/451-old-bootstrap.stderr"
[ ! -e "$run/451-old-bootstrap-bin" ]

for old in I32 Int Bool Byte Text; do
  source=$run/451-old-$old.ax
  printf 'module demo\nfn main() -> i32 { var obsolete %s; return 42 }\n' "$old" >"$source"
  root=$run/451-old-$old-package
  stage_package "$source" "$root" '{}'
  for mode in file package; do
    input=$source
    if [ "$mode" = package ]; then input=$root; fi
    case_name=451-old-$old-$mode
    expect 1 "$case_name" "$axiom" build -o "$run/$case_name-bin" "$input"
    grep -Fq "AX101: uppercase primitive $old is unsupported" "$run/$case_name.stderr"
    [ ! -e "$run/$case_name-bin" ]
  done
  expect 2 "451-old-$old-format" "$axiom" fmt --check "$source"
  grep -Fq "AX101: uppercase primitive $old is unsupported" "$run/451-old-$old-format.stderr"
done

for case_name in 451-primitives 452-any 453-characters; do
  source=$fixtures/$case_name.ax
  root=$run/$case_name-package
  views='{}'
  case $case_name in
    452-any) views='{"1":["demo.Box"]}' ;;
    453-characters) views='{"1":["demo.Initial"]}' ;;
  esac
  stage_package "$source" "$root" "$views"
  check_build "$case_name-file" "$source"
  check_build "$case_name-program" "$root"
  printf 'PASS %s in file and package modes\n' "$case_name"
done
"$axiom" api emit --view 1 "$run/452-any-package" >"$run/452-any.json"
grep -Fq '"results":["Any"]' "$run/452-any.json"
cp -R "$run/452-any-package" "$run/452-old-spelling"
sed 's/-> any/-> interface{}/g' "$fixtures/452-any.ax" >"$run/452-old-spelling/src/main.ax"
"$axiom" api emit --view 1 "$run/452-old-spelling" >"$run/452-old-spelling.json"
grep -Fq '"results":["Any"]' "$run/452-old-spelling.json"
"$axiom" api emit --view 1 "$run/453-characters-package" >"$run/453-characters.json"
grep -Fq '"results":["Char"]' "$run/453-characters.json"

for variant in short long variable invalid-utf8 numeric assignment; do
  source=$fixtures/454-$variant.ax
  root=$run/454-$variant-package
  stage_package "$source" "$root" '{}'
  for mode in file package; do
    input=$source
    if [ "$mode" = package ]; then input=$root; fi
    case_name=454-$variant-$mode
    expect 1 "$case_name" "$axiom" build -o "$run/$case_name-bin" "$input"
    [ ! -e "$run/$case_name-bin" ]
    grep -Fq 'AX102:' "$run/$case_name.stderr"
    case $variant in
      short) message='character array requires 3 scalars, initializer has 5' ;;
      long) message='character array requires 6 scalars, initializer has 5' ;;
      invalid-utf8) message='character initializer must decode to valid UTF-8' ;;
      numeric) message='char(...) requires one single-quoted character literal' ;;
      variable|assignment) message='cannot use' ;;
    esac
    grep -Fq "$message" "$run/$case_name.stderr"
    case $variant in
      variable|assignment) grep -Fq 'char' "$run/$case_name.stderr" ;;
    esac
  done
done
expect 1 454-span env AXIOM_DIAGNOSTIC_FORMAT=json "$axiom" build -o "$run/rejected" "$fixtures/454-short.ax"
ruby -rjson -e '
  source, diagnostic = ARGV
  data = File.binread(source)
  d = JSON.parse(File.read(diagnostic))
  raise "wrong diagnostic span" unless d["code"] == "AX102" &&
    data.byteslice(d["start"]...d["end"]) == %q("Sammy")
' "$fixtures/454-short.ax" "$run/454-span.stderr"
echo 'PASS 454 rejection and original source span'

cp -R "$m4/producer/1.0.0" "$run/455-candidate"
baseline=$m4/baseline/1.0.0-view-1.json
digest=$(tr -d '\n' <"$m4/baseline/1.0.0-view-1.sha256")
"$axiom" api check --baseline "$baseline" --digest "$digest" "$run/455-candidate" >"$run/455-report.json"
grep -Fq '"status":"compatible"' "$run/455-report.json"
echo 'PASS 455 M4 API baseline'

root=$run/456-entry
stage_package "$fixtures/451-primitives.ax" "$root" '{}'
mkdir -p "$root/src/child"
printf 'module demo.child\nfn main() -> i32 { return 0 }\n' >"$root/src/child/main.ax"
check_build 456-main "$root"
cp "$root/src/main.ax" "$root/src/extra.ax"
expect 1 456-duplicate "$axiom" build -o "$run/456-duplicate" "$root"
grep -Fq 'duplicate declaration main' "$run/456-duplicate.stderr"
[ ! -e "$run/456-duplicate" ]

cp "$fixtures/453-characters.ax" "$run/456-format.ax"
"$axiom" fmt "$run/456-format.ax"
"$axiom" fmt --check "$run/456-format.ax"
grep -Fq '// A comment may explain a declaration.' "$run/456-format.ax"
grep -Fq '/* This block comment is preserved by fmt. */' "$run/456-format.ax"
grep -Eq 'let name[[:space:]]*\[\]char = "Sammy"' "$run/456-format.ax"
check_build 456-formatted "$run/456-format.ax"
echo 'PASS 456 entry selection and formatting'

root=$run/457-namespaces
stage_package "$fixtures/457-root.ax" "$root" '{}'
mkdir -p "$root/src/math/decimal"
cp "$fixtures/457-math.ax" "$root/src/math/math.ax"
cp "$fixtures/457-decimal.ax" "$root/src/math/decimal/decimal.ax"
entry=$root/src/main.ax
math=$root/src/math/math.ax
decimal=$root/src/math/decimal/decimal.ax
expect 1 457-unformatted "$axiom" fmt --check "$entry" "$math" "$decimal"
cmp "$fixtures/457-root.ax" "$entry"
cmp "$fixtures/457-math.ax" "$math"
cmp "$fixtures/457-decimal.ax" "$decimal"
"$axiom" fmt "$entry" "$math" "$decimal"
"$axiom" fmt --check "$entry" "$math" "$decimal"
grep -Fxq 'module demo.math' "$math"
grep -Fxq 'use demo.math.decimal' "$math"
grep -Fxq '// Format this namespace without changing its path.' "$math"
grep -Fxq 'module demo.math.decimal' "$decimal"
check_build 457-formatted-project "$root"

invalid=$run/457-invalid.ax
for bad_name in .demo demo. demo..math; do
  printf 'module %s\nfn main() -> i32 { return 42 }\n' "$bad_name" >"$invalid"
  expect 2 457-bad-header "$axiom" fmt --check "$invalid"
  grep -Fq 'AX101: invalid module name' "$run/457-bad-header.stderr"
  printf 'module demo\nuse %s\nfn main() -> i32 { return 42 }\n' "$bad_name" >"$invalid"
  expect 2 457-bad-import "$axiom" fmt "$invalid"
  grep -Fq 'AX103: invalid import' "$run/457-bad-import.stderr"
done
cp "$fixtures/457-math.ax" "$run/457-batch.ax"
expect 2 457-batch "$axiom" fmt "$run/457-batch.ax" "$invalid"
cmp "$fixtures/457-math.ax" "$run/457-batch.ax"
cp "$math" "$root/src/misplaced.ax"
expect 1 457-misplaced "$axiom" build -o "$run/457-misplaced-bin" "$root"
grep -Fq 'AX101: expected module demo' "$run/457-misplaced.stderr"
[ ! -e "$run/457-misplaced-bin" ]
echo 'PASS 457 dotted namespace formatting and directory binding'
echo 'PASS M4.1 installed distribution'
