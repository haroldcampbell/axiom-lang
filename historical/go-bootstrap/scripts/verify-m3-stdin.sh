#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m3-stdin.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
artifacts=$(cd "$1" && pwd)
if [ -n "$(ls -A "$artifacts")" ]; then
  echo 'artifact directory must be empty' >&2
  exit 2
fi

cd "$(dirname "$0")/.."
export GOEXPERIMENT=enums GOTOOLCHAIN=local
./scripts/install.sh "$artifacts/install"
"$AXIOM_GO" test -count=1 -v ./stdlib/cli
fixture=$PWD/testdata/m41/regressions/m3/310-cli-stdin.ax
cd "$artifacts"
./install/bin/axiom build -o ./stdin-fixture "$fixture"

printf 'abc' > short.expected
printf 'abc' | ./stdin-fixture > short.out 2> short.err
cmp short.expected short.out
test ! -s short.err
echo 'PASS stdin short pipe'

printf '' | ./stdin-fixture > empty.out 2> empty.err
test ! -s empty.out
test ! -s empty.err
echo 'PASS stdin empty pipe'

printf 'a\000b\n' > exact.input
./stdin-fixture < exact.input > exact.out 2> exact.err
cmp exact.input exact.out
test ! -s exact.err
echo 'PASS stdin exact-limit binary redirect'

run_status=0
printf 'abcde' | ./stdin-fixture > overflow.out 2> overflow.err || run_status=$?
test "$run_status" -eq 7
test ! -s overflow.out
printf 'stdin read failed\n' > overflow.expected
cmp overflow.expected overflow.err
echo 'PASS stdin over-limit pipe'
