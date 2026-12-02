#!/bin/sh
set -eu
export LC_ALL=C LANG=C

if [ "$#" -ne 2 ]; then
  echo 'usage: sh scripts/compare-m63.sh BASELINE_EVIDENCE CANDIDATE_EVIDENCE' >&2
  exit 2
fi

baseline=$1/samples.tsv
candidate=$2/samples.tsv
median() {
  awk -F '\t' -v workload="$2" -v command="$3" -v column="$4" '
    $1 == workload && $2 == command {
      if ($column !~ /^[0-9]+([.][0-9]+)?$/) exit 2
      print $column
    }
  ' "$1" | sort -n | awk 'NR == 3 { median=$1 } END { if (NR != 5) exit 2; print median }'
}

printf 'workload\tcommand\tbaseline_s\tcandidate_s\tchange_pct\tbaseline_peak_rss_bytes\tcandidate_peak_rss_bytes\tbudget\n'
failed=0
for workload in fibonacci wire-interchange compiler; do
  for command in check build; do
    before=$(median "$baseline" "$workload" "$command" 4)
    after=$(median "$candidate" "$workload" "$command" 4)
    base_rss=$(median "$baseline" "$workload" "$command" 7)
    cand_rss=$(median "$candidate" "$workload" "$command" 7)
    if ! awk -v w="$workload" -v op="$command" -v before="$before" -v after="$after" \
      -v base_rss="$base_rss" -v cand_rss="$cand_rss" 'BEGIN {
        if (before <= 0 || base_rss <= 0) exit 2
        limit = w == "fibonacci" ? before * 1.10 + 0.10 : before * 0.80
        passed = after <= limit && cand_rss <= base_rss * 1.15
        printf "%s\t%s\t%s\t%s\t%.1f\t%s\t%s\t%s\n", w,op,before,after,(after/before-1)*100,base_rss,cand_rss,passed ? "pass" : "fail"
        if (!passed) exit 1
      }'; then failed=1; fi
  done
done
exit "$failed"
