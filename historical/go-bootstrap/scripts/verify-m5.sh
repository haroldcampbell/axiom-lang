#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
  echo 'usage: scripts/verify-m5.sh EMPTY_ARTIFACT_DIR' >&2
  exit 2
fi
mkdir -p "$1"
run=$(cd "$1" && pwd -P)
[ -z "$(ls -A "$run")" ] || { echo 'artifact directory must be empty' >&2; exit 2; }

cd "$(dirname "$0")/.."
: "${AXIOM_GO:?set AXIOM_GO to the absolute private Go executable path}"
export GOEXPERIMENT=enums GOTOOLCHAIN=local
fixtures=$PWD/testdata/m5

./scripts/verify-m42.sh "$run/m42"
axiom=$run/m42/install/bin/axiom

# Adapter unit and fault tests include durable failure injection, corrupt state,
# stream terminal states, panic containment, Python exceptions and cgo cleanup.
"$AXIOM_GO" test -count=1 ./stdlib/authority ./stdlib/http ./stdlib/store ./stdlib/wire ./stdlib/host ./stdlib/python
CGO_ENABLED=1 "$AXIOM_GO" test -count=1 ./stdlib/sqlite

"$axiom" build -o "$run/service" "$fixtures/service"
"$axiom" build -o "$run/store" "$fixtures/store-demo.ax"
"$axiom" build -o "$run/wire" "$fixtures/wire-peer.ax"
"$axiom" build -o "$run/python" "$fixtures/python-demo.ax"
"$axiom" build -o "$run/reverse" "$fixtures/reverse-bridge.ax"
"$axiom" build -o "$run/host" "$fixtures/smoke.ax"
AXIOM_CGO=1 "$axiom" build -o "$run/sqlite" "$fixtures/sqlite-demo.ax"
"$AXIOM_GO" build -trimpath -o "$run/peer" ./testdata/m5/peer
"$AXIOM_GO" build -trimpath -o "$run/load" ./testdata/m5/load
"$AXIOM_GO" build -trimpath -o "$run/wirebench" ./testdata/m5/wirebench

# Authority is denied before adapter work.
[ "$("$run/host")" = 3 ]
[ "$("$run/store" "$run/denied-state")" = 3 ]
[ "$("$run/python" /usr/bin/python3)" = 3 ]
[ "$("$run/sqlite" "$run/denied.db")" = 3 ]

# Durable state survives a second process. Unit tests cover corruption and an
# injected pre-rename failure without replacing the acknowledged value.
[ "$(AXIOM_CAPABILITIES=store "$run/store" "$run/state")" = 0 ]
[ "$(AXIOM_CAPABILITIES=store "$run/store" "$run/state")" = 0 ]

# Both directions use an independently compiled peer for every wire format.
for format in protobuf messagepack gob; do
  AXIOM_CAPABILITIES=host "$run/wire" encode "$format" "$run/axiom-$format" >"$run/axiom-$format.stdout"
  "$run/peer" decode "$format" "$run/axiom-$format"
  "$run/peer" encode "$format" "$run/peer-$format"
  "$run/wire" decode "$format" "$run/peer-$format" >"$run/peer-$format.stdout"
  grep -Fxq 0 "$run/axiom-$format.stdout"
  grep -Fxq 0 "$run/peer-$format.stdout"
done
"$run/wirebench" >"$run/wire-report.json"
python3 - "$run/wire-report.json" <<'PY'
import json,sys
report=json.load(open(sys.argv[1]))
assert [row["format"] for row in report] == ["protobuf","messagepack","gob"], report
for row in report:
    assert row["records"] == 10000 and row["wireBytes"] > 0, row
    assert row["encodeRecordsPerSecond"] > 0 and row["decodeRecordsPerSecond"] > 0, row
    assert row["peakHeapBytes"] > 0 and row["terminalStatus"] == 1, row
PY

# Python calls work in both directions and include an exception path inside the
# Axiom demo. Resolve the executable so the adapter's absolute-path contract is explicit.
python_path=$(python3 -c 'import os,sys;print(os.path.realpath(sys.executable))')
[ "$(AXIOM_CAPABILITIES=process "$run/python" "$python_path")" = 0 ]
PYTHONPATH="$fixtures" python3 -c 'import axiom_bridge,sys; assert axiom_bridge.call(sys.argv[1],42)==43' "$run/reverse"

# SQLite crosses the C ABI and exercises a constraint error plus exactly-once
# database/statement cleanup. Ordinary builds above remain CGO-free.
[ "$(AXIOM_CAPABILITIES=database "$run/sqlite" "$run/m5.db")" = 0 ]

# The service reports Darwin's process peak RSS after graceful shutdown.
port=$(python3 -c 'import socket;s=socket.socket();s.bind(("127.0.0.1",0));print(s.getsockname()[1]);s.close()')
AXIOM_CAPABILITIES=network "$run/service" "127.0.0.1:$port" >"$run/service.stdout" 2>"$run/service.stderr" &
service_pid=$!
cleanup() {
  kill -TERM "$service_pid" 2>/dev/null || true
  wait "$service_pid" 2>/dev/null || true
}
trap cleanup EXIT HUP INT TERM
ready=false
for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
  if curl -sS -o /dev/null -X POST --data '42' "http://127.0.0.1:$port/" 2>/dev/null; then
    ready=true
    break
  fi
  sleep 0.1
done
[ "$ready" = true ]
python3 "$fixtures/service_probe.py" "$port" >"$run/service-probe.json"
# Let the deliberately saturated probe finish its response epilogues before
# starting the separately measured steady-state workload.
sleep 1

# Warmup and fixed-duration load use thresholds committed before this run.
warmup=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["warmupRequests"])' "$fixtures/load/config.json")
for unused in $(jot "$warmup"); do
  curl -fsS -o /dev/null -X POST --data '{"value":42}' "http://127.0.0.1:$port/"
done
concurrency=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["concurrency"])' "$fixtures/load/config.json")
duration=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["durationSeconds"])' "$fixtures/load/config.json")
"$run/load" "http://127.0.0.1:$port/" "$concurrency" "$duration" "$run/slow-request-trace.json" >"$run/load-report.json"
kill -TERM "$service_pid"
wait "$service_pid"
trap - EXIT
tail -1 "$run/service.stdout" | grep -Fxq 0

peak_rss=$(python3 -c 'import json,sys;print(json.loads(open(sys.argv[1]).readline())["peakRSSBytes"])' "$run/service.stdout")
python3 - "$fixtures/load/config.json" "$run/load-report.json" "$peak_rss" <<'PY'
import json,sys
config=json.load(open(sys.argv[1]))
report=json.load(open(sys.argv[2]))
peak=int(sys.argv[3])
assert report["failures"] == 0, report
assert report["samples"] >= config["minRequests"], report
assert report["throughputPerSecond"] >= config["minThroughputPerSecond"], report
assert report["p99Milliseconds"] <= config["maxP99Milliseconds"], report
assert peak <= config["maxPeakRSSBytes"], (peak, config)
report["peakRSSBytes"] = peak
json.dump(report,open(sys.argv[2],"w"),sort_keys=True,indent=2)
open(sys.argv[2],"a").write("\n")
PY

"$AXIOM_GO" version >"$run/go-version.txt"
python3 --version >"$run/python-version.txt" 2>&1
sqlite3 --version >"$run/sqlite-version.txt"
uname -a >"$run/host.txt"
shasum -a 256 "$fixtures"/*.ax "$fixtures"/load/config.json >"$run/fixture-sha256.txt"

echo 'PASS M5 service, wire formats, runtime boundaries, load thresholds, regressions, examples, and self-rebuild'
