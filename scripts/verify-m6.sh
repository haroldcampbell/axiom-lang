#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m6.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
artifacts=$(cd "$1" && pwd)
if [ -n "$(ls -A "$artifacts")" ]; then
  echo 'artifact directory must be empty' >&2
  exit 2
fi

cd "$(dirname "$0")/.."
root=$PWD
sentinels=$artifacts/sentinels
mkdir "$sentinels"
sentinel_log=$artifacts/sentinel.log
for tool in go python python3 clang cc gcc ld xcrun swift swiftc zig rustc cargo; do
  cat > "$sentinels/$tool" <<EOF
#!/bin/sh
echo $tool >> '$sentinel_log'
exit 99
EOF
  chmod 755 "$sentinels/$tool"
done

unset AXIOM_GO GOROOT GOPATH GOCACHE GOENV GOMODCACHE GOPROXY PYTHONHOME PYTHONPATH SDKROOT DEVELOPER_DIR
export PATH="$sentinels:/usr/bin:/bin"
export AXIOM_GO=/no/external/toolchain/go
export GOROOT=/no/external/toolchain/goroot
export PYTHONHOME=/no/external/toolchain/python
export SDKROOT=/no/external/toolchain/sdk
export DEVELOPER_DIR=/no/external/toolchain/developer

prefix=$artifacts/install
./scripts/install.sh "$prefix"
axiom=$prefix/bin/axiom
test -x "$axiom"
file "$axiom" | grep -Fq 'Mach-O 64-bit executable arm64'

mkdir "$artifacts/build-a" "$artifacts/build-b"
cp testdata/m6/602-language/main.ax "$artifacts/build-a/main.ax"
cp testdata/m6/602-language/main.ax "$artifacts/build-b/main.ax"
"$axiom" build -o "$artifacts/build-a/program.axb" "$artifacts/build-a/main.ax"
"$axiom" build -o "$artifacts/build-b/program.axb" "$artifacts/build-b/main.ax"
cmp "$artifacts/build-a/program.axb" "$artifacts/build-b/program.axb"
cp "$artifacts/build-a/program.axb" "$artifacts/copied-and-renamed.axb"
test "$("$axiom" run "$artifacts/copied-and-renamed.axb")" = 42

cp "$artifacts/copied-and-renamed.axb" "$artifacts/corrupt.axb"
printf X | dd of="$artifacts/corrupt.axb" bs=1 count=1 conv=notrunc 2>/dev/null
status=0
"$axiom" run "$artifacts/corrupt.axb" >"$artifacts/corrupt.out" 2>"$artifacts/corrupt.err" || status=$?
test "$status" -eq 2
test ! -s "$artifacts/corrupt.out"
grep -Fq 'invalid Axiom binary magic' "$artifacts/corrupt.err"
for kind in version checksum truncation trailing; do
  case "$kind" in
    version)
      cp "$artifacts/copied-and-renamed.axb" "$artifacts/$kind.axb"
      printf '\002' | dd of="$artifacts/$kind.axb" bs=1 seek=8 count=1 conv=notrunc 2>/dev/null
      ;;
    checksum)
      cp "$artifacts/copied-and-renamed.axb" "$artifacts/$kind.axb"
      size=$(wc -c < "$artifacts/$kind.axb")
      printf X | dd of="$artifacts/$kind.axb" bs=1 seek=$((size - 1)) count=1 conv=notrunc 2>/dev/null
      ;;
    truncation)
      size=$(wc -c < "$artifacts/copied-and-renamed.axb")
      dd if="$artifacts/copied-and-renamed.axb" of="$artifacts/$kind.axb" bs=1 count=$((size - 1)) 2>/dev/null
      ;;
    trailing)
      cp "$artifacts/copied-and-renamed.axb" "$artifacts/$kind.axb"
      printf X >> "$artifacts/$kind.axb"
      ;;
  esac
  status=0
  "$axiom" run "$artifacts/$kind.axb" >"$artifacts/$kind.out" 2>"$artifacts/$kind.err" || status=$?
  test "$status" -eq 2
  test ! -s "$artifacts/$kind.out"
  test -s "$artifacts/$kind.err"
done
dd if=/dev/zero of="$artifacts/oversized.axb" bs=1048576 count=17 2>/dev/null
status=0
"$axiom" run "$artifacts/oversized.axb" >"$artifacts/oversized.out" 2>"$artifacts/oversized.err" || status=$?
test "$status" -eq 2
grep -Fq 'exceeds 16777216 bytes' "$artifacts/oversized.err"

"$axiom" build -o "$artifacts/bounds.axb" testdata/m6/603-runtime-bounds/main.ax
status=0
"$axiom" run "$artifacts/bounds.axb" >"$artifacts/bounds.out" 2>"$artifacts/bounds.err" || status=$?
test "$status" -eq 2
test ! -s "$artifacts/bounds.out"
grep -Fq 'index out of range' "$artifacts/bounds.err"

"$axiom" init --package example.com/hello "$artifacts/hello"
cmp testdata/m6/604-init/expected/axiom.json "$artifacts/hello/axiom.json"
cmp testdata/m6/604-init/expected/src/main.ax "$artifacts/hello/src/main.ax"
"$axiom" build -o "$artifacts/hello.axb" "$artifacts/hello"
test "$("$axiom" run "$artifacts/hello.axb")" = 0
cp "$artifacts/hello/axiom.json" "$artifacts/hello.saved"
status=0
"$axiom" init --package example.com/hello "$artifacts/hello" >"$artifacts/init-conflict.out" 2>"$artifacts/init-conflict.err" || status=$?
test "$status" -eq 2
cmp "$artifacts/hello.saved" "$artifacts/hello/axiom.json"

printf 'preserve\n' > "$artifacts/existing.axb"
status=0
"$axiom" build -o "$artifacts/existing.axb" testdata/m6/602-language/main.ax >"$artifacts/existing.out" 2>"$artifacts/existing.err" || status=$?
test "$status" -eq 2
grep -Fxq preserve "$artifacts/existing.axb"
printf 'module main\nfn main(\n' > "$artifacts/rejected.ax"
status=0
"$axiom" build -o "$artifacts/rejected.axb" "$artifacts/rejected.ax" >"$artifacts/rejected.out" 2>"$artifacts/rejected.err" || status=$?
test "$status" -eq 1
test ! -e "$artifacts/rejected.axb"

"$axiom" build -o "$artifacts/package.axb" testdata/m6/607-package
test "$("$axiom" run "$artifacts/package.axb")" = 42
"$axiom" test testdata/m41/regressions/m3/passing > "$artifacts/tests.out"
grep -Fq '3 tests, 0 failures' "$artifacts/tests.out"
status=0
"$axiom" test testdata/m41/regressions/m3/failing > "$artifacts/tests-failing.out" 2> "$artifacts/tests-failing.err" || status=$?
test "$status" -eq 1
grep -Fq 'FAIL mixed/mixed_test.ax:TestFirst' "$artifacts/tests-failing.out"
status=0
"$axiom" test testdata/m41/regressions/m3/discovery > "$artifacts/tests-invalid.out" 2> "$artifacts/tests-invalid.err" || status=$?
test "$status" -eq 2
mkdir "$artifacts/empty-tests"
test "$("$axiom" test "$artifacts/empty-tests")" = '0 tests, 0 failures'
cp testdata/m41/regressions/m3/format.ax "$artifacts/format.ax"
status=0
"$axiom" fmt --check "$artifacts/format.ax" > "$artifacts/format-check.out" || status=$?
test "$status" -eq 1
"$axiom" fmt "$artifacts/format.ax"
"$axiom" fmt --check "$artifacts/format.ax"
cp "$artifacts/format.ax" "$artifacts/format.once"
"$axiom" fmt "$artifacts/format.ax"
cmp "$artifacts/format.once" "$artifacts/format.ax"

for example in game-of-life capitalize-file fibonacci wire-interchange; do
  "$axiom" build -o "$artifacts/$example.axb" "lang-examples/$example/main.ax"
done
"$axiom" run "$artifacts/game-of-life.axb" > "$artifacts/life.out"
grep -Fq 'Generation 2' "$artifacts/life.out"
printf 'Hello, Axiom!\n' > "$artifacts/capitalize.in"
test "$("$axiom" run "$artifacts/capitalize-file.axb" -- "$artifacts/capitalize.in")" = 'HELLO, AXIOM!'
test "$("$axiom" run "$artifacts/fibonacci.axb" -- 10)" = 55
test "$("$axiom" run "$artifacts/wire-interchange.axb")" = 0
"$axiom" build -o "$artifacts/store.axb" testdata/m6/609-store/main.ax
test "$(AXIOM_CAPABILITIES=store "$axiom" run "$artifacts/store.axb" -- "$artifacts/store.data")" = 0
test "$("$axiom" run "$artifacts/store.axb" -- "$artifacts/denied.data")" = 3
"$axiom" build -o "$artifacts/http-json-service.axb" lang-examples/http-json-service
test "$("$axiom" run "$artifacts/http-json-service.axb" -- 127.0.0.1:1)" = 3

release_compiler=$prefix/lib/axiom/compiler.axb
"$axiom" build -o "$artifacts/a1.axb" bootstrap/compiler.ax
"$axiom" run "$artifacts/a1.axb" -- build -o "$artifacts/a2.axb" bootstrap/compiler.ax
cmp "$release_compiler" "$artifacts/a1.axb"
cmp "$artifacts/a1.axb" "$artifacts/a2.axb"
"$axiom" run "$artifacts/a1.axb" -- build -o "$artifacts/a1-program.axb" testdata/m6/602-language/main.ax
"$axiom" run "$artifacts/a2.axb" -- build -o "$artifacts/a2-program.axb" testdata/m6/602-language/main.ax
cmp "$artifacts/build-a/program.axb" "$artifacts/a1-program.axb"
cmp "$artifacts/a1-program.axb" "$artifacts/a2-program.axb"

./scripts/package-m6.sh "$artifacts/axiom-m6-darwin-arm64.tar.gz"
tar -tzf "$artifacts/axiom-m6-darwin-arm64.tar.gz" > "$artifacts/archive.inventory"
grep -Fxq darwin-arm64/axiom "$artifacts/archive.inventory"
grep -Fxq darwin-arm64/compiler.axb "$artifacts/archive.inventory"
grep -Fxq darwin-arm64/SHA256SUMS "$artifacts/archive.inventory"

test ! -s "$sentinel_log"
shasum -a 256 "$axiom" "$release_compiler" "$artifacts/build-a/program.axb" "$artifacts/a1.axb" > "$artifacts/SHA256SUMS"
echo 'PASS M6 portable standalone toolchain cases 601-612'
