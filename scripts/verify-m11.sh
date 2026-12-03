#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo 'usage: scripts/verify-m11.sh AXIOM EMPTY_EVIDENCE_DIRECTORY' >&2
  exit 2
fi

axiom=$1
mkdir -p "$2"
evidence=$(cd "$2" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
fixture=$root/testdata/m9/base
work=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m11.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM

snapshot() { "$axiom" inspect --workspace "$1" --format json > "$2"; }
snapshot_id() { sed -n 's/.*"snapshotId":"\([^"]*\)".*/\1/p' "$1"; }

cp -R "$fixture" "$work/base"
cp -R "$work/base" "$work/format"
LC_ALL=C perl -0pi -e 's/amount \+ seed\(\)/amount+seed()/' "$work/format/src/quote.ax"
cp -R "$work/base" "$work/comment"
LC_ALL=C perl -0pi -e 's/return amount/\/\/ reviewed comment\n    return amount/' "$work/comment/src/quote.ax"
cp -R "$work/base" "$work/body"
LC_ALL=C perl -0pi -e 's/amount \+ seed\(\)/amount + seed() + 1/' "$work/body/src/quote.ax"
cp -R "$work/base" "$work/signature"
LC_ALL=C perl -0pi -e 's/Quote\(amount i32\)/Quote(amount i32, fee i32)/; s/amount \+ seed\(\)/amount + seed() + fee/' "$work/signature/src/quote.ax"
LC_ALL=C perl -0pi -e 's/Quote\(40\)/Quote(40, 0)/' "$work/signature/src/main.ax"

for name in base format comment body signature; do snapshot "$work/$name" "$work/$name.json"; done
"$axiom" api emit --view 1 "$work/base" > "$work/api-baseline.json"
api_digest=$(shasum -a 256 "$work/api-baseline.json" | cut -d' ' -f1)
for name in format comment body; do
  "$axiom" api check --baseline "$work/api-baseline.json" --digest "$api_digest" "$work/$name" > "$work/$name-api.json"
done
set +e
"$axiom" api check --baseline "$work/api-baseline.json" --digest "$api_digest" "$work/signature" > "$work/signature-api.json"
signature_api_status=$?
set -e
[ "$signature_api_status" -eq 1 ]

for name in format comment body signature; do
  "$axiom" semantic diff --before "$work/base.json" --after "$work/$name.json" --api-report "$work/$name-api.json" > "$work/$name-diff.json"
done
grep -F '"change":"formatting-only"' "$work/format-diff.json" >/dev/null
grep -F '"change":"comment-only"' "$work/comment-diff.json" >/dev/null
grep -F '"change":"changed"' "$work/body-diff.json" >/dev/null
grep -F '["example.axiom/quote","main","function","main"]' "$work/body-diff.json" >/dev/null
grep -F '"impact":"complete"' "$work/body-diff.json" >/dev/null
grep -F '"status":"compatible"' "$work/body-diff.json" >/dev/null
grep -F '"change":"signature-and-body"' "$work/signature-diff.json" >/dev/null
grep -F '"status":"incompatible"' "$work/signature-diff.json" >/dev/null
grep -F '"fingerprintProfiles":["axiom-token-v1","axiom-checked-body-v1"]' "$work/body-diff.json" >/dev/null

LC_ALL=C perl -0pe 's/"directReferences":"complete"/"directReferences":"unavailable"/' "$work/body.json" > "$work/body-unknown.json"
"$axiom" semantic diff --before "$work/base.json" --after "$work/body-unknown.json" > "$work/body-unknown-diff.json"
grep -F '"impact":"unknown"' "$work/body-unknown-diff.json" >/dev/null

cp -R "$work/base" "$work/unchecked"
LC_ALL=C perl -0pi -e 's/return amount \+ seed\(\)/return Missing(seed())/' "$work/unchecked/src/quote.ax"
set +e
snapshot "$work/unchecked" "$work/unchecked.json"
unchecked_status=$?
set -e
[ "$unchecked_status" -eq 1 ]
"$axiom" semantic diff --before "$work/base.json" --after "$work/unchecked.json" > "$work/unchecked-diff.json"
grep -F '"change":"unknown"' "$work/unchecked-diff.json" >/dev/null
grep -F '"uncertainty":"fingerprint-unavailable"' "$work/unchecked-diff.json" >/dev/null

cp -R "$work/base" "$work/rename"
LC_ALL=C perl -0pi -e 's/Quote/Estimate/g' "$work/rename/src/main.ax" "$work/rename/src/quote.ax" "$work/rename/axiom.json"
snapshot "$work/rename" "$work/rename.json"
base_id=$(snapshot_id "$work/base.json")
rename_id=$(snapshot_id "$work/rename.json")
cat > "$work/rename-sidecar.json" <<EOF
{"schema":1,"beforeSnapshotId":"$base_id","afterSnapshotId":"$rename_id","priorIds":[{"key":["example.axiom/quote","quote","function","Quote"],"id":"decl-quote-1"}],"operations":[{"kind":"rename","from":["example.axiom/quote","quote","function","Quote"],"to":["example.axiom/quote","quote","function","Estimate"],"evidence":"reviewed-rename"}]}
EOF
"$axiom" semantic identity --before "$work/base.json" --after "$work/rename.json" --sidecar "$work/rename-sidecar.json" > "$work/rename-mapping.json"
"$axiom" semantic diff --before "$work/base.json" --after "$work/rename.json" --mapping "$work/rename-mapping.json" > "$work/rename-diff.json"
grep -F '"continuity":"renamed"' "$work/rename-diff.json" >/dev/null

cp -R "$work/base" "$work/copy"
cat >> "$work/copy/src/quote.ax" <<'EOF'

fn QuoteCopy(amount i32) -> i32 {
    return amount + seed()
}
EOF
snapshot "$work/copy" "$work/copy.json"
copy_id=$(snapshot_id "$work/copy.json")
cat > "$work/copy-sidecar.json" <<EOF
{"schema":1,"beforeSnapshotId":"$base_id","afterSnapshotId":"$copy_id","priorIds":[{"key":["example.axiom/quote","quote","function","Quote"],"id":"decl-quote-1"}],"operations":[{"kind":"copy","from":["example.axiom/quote","quote","function","Quote"],"to":["example.axiom/quote","quote","function","QuoteCopy"],"evidence":"reviewed-copy"}]}
EOF
"$axiom" semantic identity --before "$work/base.json" --after "$work/copy.json" --sidecar "$work/copy-sidecar.json" > "$work/copy-mapping.json"
"$axiom" semantic diff --before "$work/base.json" --after "$work/copy.json" --mapping "$work/copy-mapping.json" > "$work/copy-diff.json"
grep -F '"change":"added"' "$work/copy-diff.json" >/dev/null

cp -R "$work/base" "$work/root-copy"
snapshot "$work/root-copy" "$work/root-copy.json"
cmp "$work/base.json" "$work/root-copy.json"
"$axiom" semantic diff --before "$work/base.json" --after "$work/body.json" > "$work/repeat-a.json"
"$axiom" semantic diff --before "$work/root-copy.json" --after "$work/body.json" > "$work/repeat-b.json"
cmp "$work/repeat-a.json" "$work/repeat-b.json"

"$root/scripts/verify-m9.sh" "$axiom" "$work/m9-evidence" >/dev/null
"$root/scripts/verify-m10.sh" "$axiom" "$work/m10-evidence" >/dev/null

cp "$work/format-diff.json" "$evidence/case-1101-formatting.json"
cp "$work/comment-diff.json" "$evidence/case-1101-comment.json"
cp "$work/body-diff.json" "$evidence/case-1102-body.json"
cp "$work/signature-diff.json" "$evidence/case-1103-signature.json"
cp "$work/rename-diff.json" "$evidence/case-1104-rename.json"
printf '1101 token and checked fingerprints ignored formatting and comments while trivia evidence distinguished them\n1102 body change listed main.main and compatible API; incomplete references made impact unknown\n1103 signature and body changed with incompatible API\n1104 reviewed rename followed continuity; copy remained an addition\n1105 reports were root-independent and unsupported bodies were unknown\n' > "$evidence/summary.txt"
echo 'PASS M11 fingerprints, semantic changes, direct impact, API separation, and uncertainty'
