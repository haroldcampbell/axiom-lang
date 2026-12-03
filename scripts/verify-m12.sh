#!/bin/sh
set -eu

if [ "$#" -ne 2 ]; then
  echo 'usage: scripts/verify-m12.sh AXIOM EMPTY_EVIDENCE_DIRECTORY' >&2
  exit 2
fi

axiom=$1
mkdir -p "$2"
evidence=$(cd "$2" && pwd -P)
[ -z "$(ls -A "$evidence")" ] || { echo 'evidence directory must be empty' >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
fixture=$root/testdata/m9/base
work=$(mktemp -d "${TMPDIR:-/tmp}/axiom-m12.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM

snapshot() { "$axiom" inspect --workspace "$1" --format json > "$2"; }

cp -R "$fixture" "$work/base"
cp -R "$work/base" "$work/format"
LC_ALL=C perl -0pi -e 's/amount \+ seed\(\)/amount+seed()/' "$work/format/src/quote.ax"
cp -R "$work/base" "$work/comment"
LC_ALL=C perl -0pi -e 's/return amount/\/\/ implementation note\n    return amount/' "$work/comment/src/quote.ax"
cp -R "$work/base" "$work/body"
LC_ALL=C perl -0pi -e 's/amount \+ seed\(\)/amount + seed() + 1/' "$work/body/src/quote.ax"
cp -R "$work/base" "$work/signature"
LC_ALL=C perl -0pi -e 's/Quote\(amount i32\)/Quote(amount i32, fee i32)/; s/amount \+ seed\(\)/amount + seed() + fee/' "$work/signature/src/quote.ax"
LC_ALL=C perl -0pi -e 's/Quote\(40\)/Quote(40, 0)/' "$work/signature/src/main.ax"
cp -R "$work/base" "$work/callee"
LC_ALL=C perl -0pi -e 's/return 2/return 3/' "$work/callee/src/quote.ax"
for name in base format comment body signature callee; do snapshot "$work/$name" "$work/$name.json"; done

key='["example.axiom/quote","quote","function","Quote"]'
"$axiom" semantic freeze emit --snapshot "$work/base.json" --key "$key" > "$work/freeze-baseline.json"
freeze_digest=$(shasum -a 256 "$work/freeze-baseline.json" | cut -d' ' -f1)
"$axiom" api emit --view 1 "$work/base" > "$work/api-baseline.json"
api_digest=$(shasum -a 256 "$work/api-baseline.json" | cut -d' ' -f1)
for name in base format comment body callee; do
  "$axiom" api check --baseline "$work/api-baseline.json" --digest "$api_digest" "$work/$name" > "$work/$name-api.json"
done
set +e
"$axiom" api check --baseline "$work/api-baseline.json" --digest "$api_digest" "$work/signature" > "$work/signature-api.json"
signature_api_status=$?
set -e
[ "$signature_api_status" -eq 1 ]

for name in base format comment callee; do
  "$axiom" semantic freeze check --candidate "$work/$name.json" --baseline "$work/freeze-baseline.json" --digest "$freeze_digest" --api-report "$work/$name-api.json" > "$work/$name-freeze.json"
  grep -F '"freeze":"satisfied"' "$work/$name-freeze.json" >/dev/null
  grep -F '"status":"compatible"' "$work/$name-freeze.json" >/dev/null
done

set +e
"$axiom" semantic freeze check --candidate "$work/body.json" --baseline "$work/freeze-baseline.json" --digest "$freeze_digest" --api-report "$work/body-api.json" > "$work/body-freeze.json"
body_status=$?
"$axiom" semantic freeze check --candidate "$work/signature.json" --baseline "$work/freeze-baseline.json" --digest "$freeze_digest" --api-report "$work/signature-api.json" > "$work/signature-freeze.json"
signature_status=$?
set -e
[ "$body_status" -eq 1 ] && [ "$signature_status" -eq 1 ]
grep -F '"freeze":"violated"' "$work/body-freeze.json" >/dev/null
grep -F '"reason":"body-changed"' "$work/body-freeze.json" >/dev/null
grep -F '"status":"compatible"' "$work/body-freeze.json" >/dev/null
grep -F '"reason":"signature-changed"' "$work/signature-freeze.json" >/dev/null
grep -F '"status":"incompatible"' "$work/signature-freeze.json" >/dev/null

cp -R "$work/base" "$work/unchecked"
LC_ALL=C perl -0pi -e 's/return amount \+ seed\(\)/return Missing(seed())/' "$work/unchecked/src/quote.ax"
set +e
snapshot "$work/unchecked" "$work/unchecked.json"
unchecked_snapshot_status=$?
"$axiom" semantic freeze check --candidate "$work/unchecked.json" --baseline "$work/freeze-baseline.json" --digest "$freeze_digest" > "$work/unchecked-freeze.json"
unchecked_status=$?
set -e
[ "$unchecked_snapshot_status" -eq 1 ] && [ "$unchecked_status" -eq 1 ]
grep -F '"freeze":"unknown"' "$work/unchecked-freeze.json" >/dev/null
grep -F '"reason":"fingerprint-unavailable"' "$work/unchecked-freeze.json" >/dev/null

cp "$work/freeze-baseline.json" "$work/tampered.json"
LC_ALL=C perl -0pi -e 's/bodyDigest/bodyDigesu/' "$work/tampered.json"
LC_ALL=C perl -0pe 's/"version":1/"version":2/' "$work/freeze-baseline.json" > "$work/stale.json"
stale_digest=$(shasum -a 256 "$work/stale.json" | cut -d' ' -f1)
set +e
"$axiom" semantic freeze check --candidate "$work/base.json" --baseline "$work/tampered.json" --digest "$freeze_digest" > "$work/untrusted.json"
untrusted_status=$?
"$axiom" semantic freeze check --candidate "$work/base.json" --baseline "$work/absent.json" --digest "$freeze_digest" > "$work/missing.json"
missing_status=$?
"$axiom" semantic freeze check --candidate "$work/base.json" --baseline "$work/stale.json" --digest "$stale_digest" > "$work/stale-report.json"
stale_status=$?
set -e
[ "$untrusted_status" -eq 2 ] && [ "$missing_status" -eq 2 ] && [ "$stale_status" -eq 2 ]
grep -F '"freeze":"baseline-untrusted"' "$work/untrusted.json" >/dev/null
grep -F '"freeze":"baseline-missing"' "$work/missing.json" >/dev/null
grep -F '"freeze":"baseline-stale"' "$work/stale-report.json" >/dev/null

"$axiom" build -o "$work/callee.axb" "$work/callee"
[ "$("$axiom" run "$work/callee.axb")" = 43 ]
grep -F '"freeze":"satisfied"' "$work/callee-freeze.json" >/dev/null
grep -F '"callees"' "$work/callee-freeze.json" >/dev/null
grep -F '"behavior"' "$work/callee-freeze.json" >/dev/null

cp -R "$work/base" "$work/other-root"
snapshot "$work/other-root" "$work/other-root.json"
cmp "$work/base.json" "$work/other-root.json"
"$axiom" semantic freeze check --candidate "$work/other-root.json" --baseline "$work/freeze-baseline.json" --digest "$freeze_digest" --api-report "$work/base-api.json" > "$work/other-root-freeze.json"
cmp "$work/base-freeze.json" "$work/other-root-freeze.json"
cmp "$fixture/axiom.json" "$work/base/axiom.json"
cmp "$fixture/src/main.ax" "$work/base/src/main.ax"
cmp "$fixture/src/quote.ax" "$work/base/src/quote.ax"

"$root/scripts/verify-m11.sh" "$axiom" "$work/m11-evidence" >/dev/null

cp "$work/base-freeze.json" "$evidence/case-1201-satisfied.json"
cp "$work/body-freeze.json" "$evidence/case-1202-body.json"
cp "$work/signature-freeze.json" "$evidence/case-1202-signature.json"
cp "$work/untrusted.json" "$evidence/case-1203-untrusted.json"
cp "$work/callee-freeze.json" "$evidence/case-1204-callee.json"
printf '1201 base, formatting, and comments satisfied the selected declaration freeze; unavailable evidence was unknown\n1202 body changed only the freeze; signature changed the freeze and API\n1203 tampered, missing, and authenticated-stale baselines skipped comparison\n1204 unchecked seed changed runtime output to 43 while freeze and API stayed satisfied\n1205 roots and inputs were preserved with byte-identical reports\n' > "$evidence/summary.txt"
echo 'PASS M12 trusted declaration freeze, API separation, trust failures, and unchecked-callee limit'
