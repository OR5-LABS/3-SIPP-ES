#!/usr/bin/env bash
# run.sh <vtop binary> <elf dir> <results file>   run every self-checking ELF on the RTL
# (limits are simulated cycles and CPU seconds, never wall-clock time)
set -uo pipefail
X=$1 D=$2 R=$3; export X D
one(){ o=$(ulimit -t 600; "$X" "$1" +max=${MAX:-8000000} ${COV:+"+cov=$COV/$(basename "$1").dat"} 2>&1); s=$?
  v=FAIL; [ $s = 0 ] && grep -aq 'RVCP-SUMMARY: TEST PASSED' <<<"$o" && v=PASS; [ $s = 3 ] && v=TIMEOUT
  echo "$v ${1#$D/}"; [ $v = PASS ] || grep -a -m16 -iE 'test info|failure:|mismatching|expected|actual|bad value|instruction:|register:|xepc|xcause|xtval|xstatus|VTOP' <<<"$o" | sed 's/^/    /'; }
export -f one
find "$D" -name '*.elf' | sort | xargs -P "${J:-1}" -I{} bash -c 'one {}' > "$R"
awk '/^(PASS|FAIL|TIMEOUT) /{split($2,a,"/"); g=a[1]; for(i=2;i<length(a);i++) g=g"/"a[i]; n[g]++; if($1=="PASS")p[g]++; t++; if($1=="PASS")q++} END{for(g in n) printf "%-28s %d/%d\n",g,p[g],n[g] | "sort"; close("sort"); printf "TOTAL %d/%d passed\n",q,t}' "$R"
