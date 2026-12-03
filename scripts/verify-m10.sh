#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo 'usage: scripts/verify-m10.sh AXIOM EMPTY_EVIDENCE_DIRECTORY' >&2
  exit 2
fi

axiom=$1
mkdir -p "$2"
evidence=$(cd "$2" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
fixture=$root/testdata/m9/base
work=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m10.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM

snapshot() {
  "$axiom" inspect --workspace "$1" --format json > "$2"
}
snapshot_id() {
  sed -n 's/.*"snapshotId":"\([^"]*\)".*/\1/p' "$1"
}

cp -R "$fixture" "$work/base"
snapshot "$work/base" "$work/base.json"
before_id=$(snapshot_id "$work/base.json")
"$axiom" api emit --view 1 "$work/base" > "$work/api-baseline.json"
api_digest=$(shasum -a 256 "$work/api-baseline.json" | cut -d' ' -f1)

cp -R "$work/base" "$work/rename"
LC_ALL=C perl -0pi -e 's/Quote/Estimate/g' "$work/rename/src/main.ax" "$work/rename/src/quote.ax" "$work/rename/axiom.json"
snapshot "$work/rename" "$work/rename.json"
rename_id=$(snapshot_id "$work/rename.json")
cat > "$work/rename-sidecar.json" <<EOF
{"schema":1,"beforeSnapshotId":"$before_id","afterSnapshotId":"$rename_id","priorIds":[{"key":["example.axiom/quote","quote","function","Quote"],"id":"decl-quote-1"}],"operations":[{"kind":"rename","from":["example.axiom/quote","quote","function","Quote"],"to":["example.axiom/quote","quote","function","Estimate"],"evidence":"reviewed-rename"}]}
EOF
"$axiom" semantic identity --before "$work/base.json" --after "$work/rename.json" --sidecar "$work/rename-sidecar.json" > "$work/rename-identity.json"
grep -F '"id":"decl-quote-1"' "$work/rename-identity.json" >/dev/null
grep -F '"outcome":"renamed"' "$work/rename-identity.json" >/dev/null
set +e
"$axiom" api check --baseline "$work/api-baseline.json" --digest "$api_digest" "$work/rename" > "$work/rename-api.json"
rename_api_status=$?
set -e
[ "$rename_api_status" -eq 1 ]
grep -F '"status":"incompatible"' "$work/rename-api.json" >/dev/null

cp -R "$work/base" "$work/move"
mkdir -p "$work/move/src/pricing"
mv "$work/move/src/quote.ax" "$work/move/src/pricing/quote.ax"
LC_ALL=C perl -0pi -e 's/module quote/module quote.pricing/' "$work/move/src/pricing/quote.ax"
LC_ALL=C perl -0pi -e 's/use quote/use quote.pricing/; s/quote\.Quote/quote.pricing.Quote/' "$work/move/src/main.ax"
LC_ALL=C perl -0pi -e 's/quote\.Quote/quote.pricing.Quote/' "$work/move/axiom.json"
snapshot "$work/move" "$work/move.json"
move_id=$(snapshot_id "$work/move.json")
cat > "$work/move-sidecar.json" <<EOF
{"schema":1,"beforeSnapshotId":"$before_id","afterSnapshotId":"$move_id","priorIds":[{"key":["example.axiom/quote","quote","function","Quote"],"id":"decl-quote-1"}],"operations":[{"kind":"move","from":["example.axiom/quote","quote","function","Quote"],"to":["example.axiom/quote","quote.pricing","function","Quote"],"evidence":"reviewed-move"}]}
EOF
"$axiom" semantic identity --before "$work/base.json" --after "$work/move.json" --sidecar "$work/move-sidecar.json" > "$work/move-identity.json"
grep -F '"id":"decl-quote-1"' "$work/move-identity.json" >/dev/null
grep -F '"outcome":"moved"' "$work/move-identity.json" >/dev/null

cp -R "$work/base" "$work/copy"
cat >> "$work/copy/src/quote.ax" <<'EOF'

fn QuoteCopy(amount i32) -> i32 {
    return amount + seed()
}
EOF
snapshot "$work/copy" "$work/copy.json"
copy_id=$(snapshot_id "$work/copy.json")
cat > "$work/copy-sidecar.json" <<EOF
{"schema":1,"beforeSnapshotId":"$before_id","afterSnapshotId":"$copy_id","priorIds":[{"key":["example.axiom/quote","quote","function","Quote"],"id":"decl-quote-1"}],"operations":[{"kind":"copy","from":["example.axiom/quote","quote","function","Quote"],"to":["example.axiom/quote","quote","function","QuoteCopy"],"evidence":"reviewed-copy"}]}
EOF
"$axiom" semantic identity --before "$work/base.json" --after "$work/copy.json" --sidecar "$work/copy-sidecar.json" > "$work/copy-identity.json"
grep -F '"outcome":"copied"' "$work/copy-identity.json" >/dev/null
[ "$(grep -o 'decl-quote-1' "$work/copy-identity.json" | wc -l | tr -d ' ')" -eq 1 ]

cp -R "$work/base" "$work/ambiguous"
LC_ALL=C perl -0pi -e 's/Quote/Estimate/g' "$work/ambiguous/src/main.ax" "$work/ambiguous/src/quote.ax" "$work/ambiguous/axiom.json"
cat >> "$work/ambiguous/src/quote.ax" <<'EOF'

fn Price(amount i32) -> i32 {
    return amount + seed()
}
EOF
snapshot "$work/ambiguous" "$work/ambiguous.json"
ambiguous_id=$(snapshot_id "$work/ambiguous.json")
cat > "$work/no-intent.json" <<EOF
{"schema":1,"beforeSnapshotId":"$before_id","afterSnapshotId":"$ambiguous_id","priorIds":[{"key":["example.axiom/quote","quote","function","Quote"],"id":"decl-quote-1"}],"operations":[]}
EOF
"$axiom" semantic identity --before "$work/base.json" --after "$work/ambiguous.json" --sidecar "$work/no-intent.json" > "$work/no-intent-report.json"
grep -F '"outcome":"unconfirmed"' "$work/no-intent-report.json" >/dev/null
[ "$(grep -o 'decl-quote-1' "$work/no-intent-report.json" | wc -l | tr -d ' ')" -eq 1 ]
cat > "$work/conflict-a.json" <<EOF
{"schema":1,"beforeSnapshotId":"$before_id","afterSnapshotId":"$ambiguous_id","priorIds":[{"key":["example.axiom/quote","quote","function","Quote"],"id":"decl-quote-1"}],"operations":[{"kind":"rename","from":["example.axiom/quote","quote","function","Quote"],"to":["example.axiom/quote","quote","function","Estimate"],"evidence":"claim-a"},{"kind":"rename","from":["example.axiom/quote","quote","function","Quote"],"to":["example.axiom/quote","quote","function","Price"],"evidence":"claim-b"}]}
EOF
cat > "$work/conflict-b.json" <<EOF
{"schema":1,"beforeSnapshotId":"$before_id","afterSnapshotId":"$ambiguous_id","priorIds":[{"key":["example.axiom/quote","quote","function","Quote"],"id":"decl-quote-1"}],"operations":[{"kind":"rename","from":["example.axiom/quote","quote","function","Quote"],"to":["example.axiom/quote","quote","function","Price"],"evidence":"claim-b"},{"kind":"rename","from":["example.axiom/quote","quote","function","Quote"],"to":["example.axiom/quote","quote","function","Estimate"],"evidence":"claim-a"}]}
EOF
"$axiom" semantic identity --before "$work/base.json" --after "$work/ambiguous.json" --sidecar "$work/conflict-a.json" > "$work/conflict-a-report.json"
"$axiom" semantic identity --before "$work/base.json" --after "$work/ambiguous.json" --sidecar "$work/conflict-b.json" > "$work/conflict-b-report.json"
cmp "$work/conflict-a-report.json" "$work/conflict-b-report.json"
grep -F '"outcome":"conflict"' "$work/conflict-a-report.json" >/dev/null

LC_ALL=C perl -0pe 's/"beforeSnapshotId":"[^"]+"/"beforeSnapshotId":"stale"/' "$work/rename-sidecar.json" > "$work/stale.json"
LC_ALL=C perl -0pe 's/"Estimate"\],"evidence"/"Absent"],"evidence"/' "$work/rename-sidecar.json" > "$work/missing-endpoint.json"
LC_ALL=C perl -0pe 's/\],"operations"/,{"key":["example.axiom\/quote","main","function","main"],"id":"decl-quote-1"}],"operations"/' "$work/rename-sidecar.json" > "$work/duplicate-id.json"
for invalid in stale missing-endpoint duplicate-id; do
  set +e
  "$axiom" semantic identity --before "$work/base.json" --after "$work/rename.json" --sidecar "$work/$invalid.json" > "$work/$invalid.out" 2> "$work/$invalid.err"
  invalid_status=$?
  set -e
  [ "$invalid_status" -eq 2 ] && [ ! -s "$work/$invalid.out" ]
done

LC_ALL=C perl -0pe 's/"declarations":"complete"/"declarations":"partial"/' "$work/base.json" > "$work/incomplete.json"
set +e
"$axiom" semantic identity --before "$work/incomplete.json" --after "$work/rename.json" --sidecar "$work/rename-sidecar.json" > "$work/incomplete-report.json"
incomplete_status=$?
set -e
[ "$incomplete_status" -eq 1 ]
grep -F '"status":"incomplete"' "$work/incomplete-report.json" >/dev/null
grep -F '"mappings":[]' "$work/incomplete-report.json" >/dev/null

cp "$work/rename-identity.json" "$evidence/case-1001-rename.json"
cp "$work/move-identity.json" "$evidence/case-1002-move.json"
cp "$work/copy-identity.json" "$evidence/case-1003-copy.json"
cp "$work/conflict-a-report.json" "$evidence/case-1004-conflict.json"
printf '1001 reviewed rename retained decl-quote-1 and API remained incompatible\n1002 reviewed namespace move retained decl-quote-1\n1003 copy received a distinct deterministic ID\n1004 unconfirmed similarity transferred no ID; competing claims were deterministic conflicts\n1005 stale, missing, duplicate, and incomplete controls rejected continuity\n' > "$evidence/summary.txt"
echo 'PASS M10 reviewed rename, move, copy, conflict, and stale-evidence controls'
