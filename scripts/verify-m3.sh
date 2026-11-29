#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m3.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
artifacts=$(cd "$1" && pwd)
if [ -n "$(ls -A "$artifacts")" ]; then
  echo 'artifact directory must be empty' >&2
  exit 2
fi

cd "$(dirname "$0")/.."
: "${AXIOM_GO:?set AXIOM_GO to the absolute private Go executable path}"
export GOEXPERIMENT=enums GOTOOLCHAIN=local
fixtures=$PWD/testdata/m41/regressions/m3

assert_status() {
  expected=$1
  shift
  actual=0
  "$@" || actual=$?
  if [ "$actual" != "$expected" ]; then
    echo "expected status $expected, got $actual: $*" >&2
    return 1
  fi
}

"$AXIOM_GO" test -count=1 ./stdlib/cli
./scripts/install.sh "$artifacts/install"
axiom=$artifacts/install/bin/axiom
test -x "$axiom"
file "$axiom" | grep -F 'Mach-O 64-bit executable arm64'

cd "$artifacts"
mkdir empty
cp -R "$fixtures/passing" passing
cp -R "$fixtures/read-limit" read-limit
cp "$fixtures/format.ax" before.ax
cp before.ax after.ax
chmod 640 after.ax

"$axiom" build -o original before.ax
assert_status 1 "$axiom" fmt --check after.ax > format-check.out
grep -Fx 'after.ax' format-check.out
cmp before.ax after.ax

cp "$fixtures/invalid-format.ax" invalid.ax
cp after.ax after.saved
cp invalid.ax invalid.saved
assert_status 2 env AXIOM_DIAGNOSTIC_FORMAT=json "$axiom" fmt after.ax invalid.ax > invalid-write.out 2> invalid-write.err
test ! -s invalid-write.out
grep -F '"code":"AX101"' invalid-write.err
grep -F '"start":24' invalid-write.err
grep -F '"end":24' invalid-write.err
cmp after.saved after.ax
cmp invalid.saved invalid.ax
assert_status 2 "$axiom" fmt --check after.ax invalid.ax > invalid-check.out 2> invalid-check.err
test ! -s invalid-check.out
grep -F 'invalid.ax:3:1: AX101:' invalid-check.err
cmp after.saved after.ax
cmp invalid.saved invalid.ax

"$axiom" fmt after.ax
cmp "$fixtures/format.expected.ax" after.ax
test "$(stat -f %Lp after.ax)" = 640
cp after.ax formatted.once
"$axiom" fmt after.ax
cmp formatted.once after.ax
"$axiom" fmt --check after.ax
"$axiom" build -o formatted after.ax
./original > original.out
./formatted > formatted.out
printf '42\n' > expected.out
cmp expected.out formatted.out
cmp original.out formatted.out

mkdir replacement-denied
cp "$fixtures/format.ax" replacement-denied/input.ax
cp replacement-denied/input.ax replacement-denied/saved.ax
chmod 500 replacement-denied
replacement_status=0
"$axiom" fmt replacement-denied/input.ax > replacement.out 2> replacement.err ||
  replacement_status=$?
chmod 700 replacement-denied
test "$replacement_status" -eq 2
grep -F 'format:' replacement.err
cmp replacement-denied/saved.ax replacement-denied/input.ax

"$axiom" build -o channels "$fixtures/channels.ax"
assert_status 7 ./channels > channels.out 2> channels.err
printf 'output\n' > channels.expected.out
printf 'diagnostic\n' > channels.expected.err
cmp channels.expected.out channels.out
cmp channels.expected.err channels.err

cat > passing/executable_test.ax <<EOF
module executable
use std.test

fn TestExecutable() {
	let output, status = test.RunExecutable("$artifacts/formatted")
	test.EqualI32(status, 0)
	test.Assert(output == "42\n")
}
EOF
"$axiom" test passing > passing.first
"$axiom" test passing > passing.second
cmp passing.first passing.second
cat > passing.expected <<'EOF'
PASS executable/executable_test.ax:TestExecutable
PASS library/library_test.ax:TestACreate
PASS library/library_test.ax:TestLibrary
PASS library/library_test.ax:TestZFreshScratch
4 tests, 0 failures
EOF
cmp passing.expected passing.first

assert_status 1 "$axiom" test "$fixtures/failing" > failing.out 2> failing.err
grep -F 'FAIL mixed/mixed_test.ax:TestFirst' failing.out
grep -F 'PASS mixed/mixed_test.ax:TestSecond' failing.out
grep -F 'mixed_test.ax:9: assertion failed: expected 42, got 40' failing.err

assert_status 2 "$axiom" test "$fixtures/discovery" > discovery.out 2> discovery.err
test ! -s discovery.out
grep -F 'discovery:' discovery.err
"$axiom" test empty > empty.out
grep -Fx '0 tests, 0 failures' empty.out

"$axiom" test read-limit > read-limit.out
cat > read-limit.expected <<'EOF'
PASS readLimit/read-limit_test.ax:TestReadLimit
1 tests, 0 failures
EOF
cmp read-limit.expected read-limit.out

"$axiom" build -o stdin-fixture "$fixtures/310-cli-stdin.ax"
printf 'abc' > stdin-short.expected
printf 'abc' | ./stdin-fixture > stdin-short.out 2> stdin-short.err
cmp stdin-short.expected stdin-short.out
test ! -s stdin-short.err
printf '' | ./stdin-fixture > stdin-empty.out 2> stdin-empty.err
test ! -s stdin-empty.out
test ! -s stdin-empty.err
printf 'a\000b\n' > stdin-exact.input
./stdin-fixture < stdin-exact.input > stdin-exact.out 2> stdin-exact.err
cmp stdin-exact.input stdin-exact.out
test ! -s stdin-exact.err
assert_status 7 sh -c "printf abcde | ./stdin-fixture > stdin-overflow.out 2> stdin-overflow.err"
test ! -s stdin-overflow.out
printf 'stdin read failed\n' > stdin-overflow.expected
cmp stdin-overflow.expected stdin-overflow.err

echo 'PASS M3 installed distribution'
