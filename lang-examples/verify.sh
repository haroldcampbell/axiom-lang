#!/bin/sh
set -eu

if [ "$#" -gt 1 ]; then
  echo 'usage: lang-examples/verify.sh [AXIOM]' >&2
  exit 2
fi

axiom=${1:-axiom}
examples=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 2' HUP INT TERM

expect_failure() {
  expected_status=$1
  shift
  status=0
  "$@" > "$scratch/failure.out" 2> "$scratch/failure.err" || status=$?
  if [ "$status" -ne "$expected_status" ] ||
    [ -s "$scratch/failure.out" ] || [ ! -s "$scratch/failure.err" ]; then
    echo "expected exit $expected_status, empty stdout and a diagnostic from $*" >&2
    return 1
  fi
}

find "$examples" -name '*.ax' -type f -print | sort | xargs "$axiom" fmt --check
for example in game-of-life capitalize-file fibonacci wire-interchange; do
	"$axiom" build -o "$scratch/$example" "$examples/$example/main.ax"
done

"$axiom" run "$scratch/wire-interchange" >"$scratch/wire.out"
grep -Fxq 0 "$scratch/wire.out"
echo 'PASS Wire interchange'

cat > "$scratch/life.expected" <<'EOF'
Generation 0
.....
.....
.###.
.....
.....

Generation 1
.....
..#..
..#..
..#..
.....

Generation 2
.....
.....
.###.
.....
.....
EOF
"$axiom" run "$scratch/game-of-life" > "$scratch/life.out"
cmp "$scratch/life.expected" "$scratch/life.out"
echo 'PASS Game of Life'

printf 'Hello, Axiom!\r\ncafé\000mixed' > "$scratch/input"
printf 'HELLO, AXIOM!\r\nCAFé\000MIXED' > "$scratch/uppercase.expected"
"$axiom" run "$scratch/capitalize-file" -- "$scratch/input" > "$scratch/uppercase.out"
cmp "$scratch/uppercase.expected" "$scratch/uppercase.out"
expect_failure 2 "$axiom" run "$scratch/capitalize-file"
expect_failure 1 "$axiom" run "$scratch/capitalize-file" -- "$scratch/missing"
echo 'PASS Capitalize a file'

printf '55\n' > "$scratch/fib.expected"
"$axiom" run "$scratch/fibonacci" -- 10 > "$scratch/fib.args"
printf ' 10\r\n' | "$axiom" run "$scratch/fibonacci" > "$scratch/fib.stdin"
cmp "$scratch/fib.expected" "$scratch/fib.args"
cmp "$scratch/fib.expected" "$scratch/fib.stdin"
printf '0\n' > "$scratch/fib.expected"
"$axiom" run "$scratch/fibonacci" -- 0 > "$scratch/fib.args"
cmp "$scratch/fib.expected" "$scratch/fib.args"
printf '1836311903\n' > "$scratch/fib.expected"
"$axiom" run "$scratch/fibonacci" -- 46 > "$scratch/fib.args"
cmp "$scratch/fib.expected" "$scratch/fib.args"
expect_failure 2 "$axiom" run "$scratch/fibonacci" -- 47
expect_failure 2 "$axiom" run "$scratch/fibonacci" -- '1x'
expect_failure 2 "$axiom" run "$scratch/fibonacci" < /dev/null
printf '%065d' 0 > "$scratch/fib.long"
expect_failure 1 "$axiom" run "$scratch/fibonacci" < "$scratch/fib.long"
echo 'PASS Fibonacci'
