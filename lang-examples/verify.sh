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
for example in game-of-life capitalize-file fibonacci; do
	"$axiom" build -o "$scratch/$example" "$examples/$example/main.ax"
done

"$axiom" build -o "$scratch/wire-interchange" "$examples/wire-interchange/main.ax"
"$scratch/wire-interchange" >"$scratch/wire.out"
grep -Fxq 0 "$scratch/wire.out"
echo 'PASS Wire interchange'

"$axiom" build -o "$scratch/http-json-service" "$examples/http-json-service"
port=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
AXIOM_CAPABILITIES=network "$scratch/http-json-service" "127.0.0.1:$port" >"$scratch/http.out" 2>"$scratch/http.err" &
server=$!
cleanup_server() { kill -TERM "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; }
trap 'cleanup_server; rm -rf -- "$scratch"' EXIT HUP INT TERM
for attempt in 1 2 3 4 5 6 7 8 9 10; do
	if response=$(curl -fsS -X POST --data '{"value":42}' "http://127.0.0.1:$port/" 2>/dev/null); then
		break
	fi
	sleep 0.1
done
[ "${response:-}" = '{"value":42}' ]
kill -TERM "$server"
wait "$server"
grep -q '"peakRSSBytes"' "$scratch/http.out"
tail -1 "$scratch/http.out" | grep -Fxq 0
[ ! -s "$scratch/http.err" ]
trap 'rm -rf -- "$scratch"' EXIT
echo 'PASS HTTP JSON service'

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
"$scratch/game-of-life" > "$scratch/life.out"
cmp "$scratch/life.expected" "$scratch/life.out"
echo 'PASS Game of Life'

printf 'Hello, Axiom!\r\ncafé\000mixed' > "$scratch/input"
printf 'HELLO, AXIOM!\r\nCAFé\000MIXED' > "$scratch/uppercase.expected"
"$scratch/capitalize-file" "$scratch/input" > "$scratch/uppercase.out"
cmp "$scratch/uppercase.expected" "$scratch/uppercase.out"
expect_failure 2 "$scratch/capitalize-file"
expect_failure 1 "$scratch/capitalize-file" "$scratch/missing"
echo 'PASS Capitalize a file'

printf '55\n' > "$scratch/fib.expected"
"$scratch/fibonacci" 10 > "$scratch/fib.args"
printf ' 10\r\n' | "$scratch/fibonacci" > "$scratch/fib.stdin"
cmp "$scratch/fib.expected" "$scratch/fib.args"
cmp "$scratch/fib.expected" "$scratch/fib.stdin"
printf '0\n' > "$scratch/fib.expected"
"$scratch/fibonacci" 0 > "$scratch/fib.args"
cmp "$scratch/fib.expected" "$scratch/fib.args"
printf '1836311903\n' > "$scratch/fib.expected"
"$scratch/fibonacci" 46 > "$scratch/fib.args"
cmp "$scratch/fib.expected" "$scratch/fib.args"
expect_failure 2 "$scratch/fibonacci" 47
expect_failure 2 "$scratch/fibonacci" '1x'
expect_failure 2 "$scratch/fibonacci" < /dev/null
printf '%065d' 0 > "$scratch/fib.long"
expect_failure 1 "$scratch/fibonacci" < "$scratch/fib.long"
echo 'PASS Fibonacci'
