#!/usr/bin/env bash
# run_tests.sh — run every test script listed in tests/expected.txt and compare
# its exit code and PASS/FAIL verdict-line counts with the recorded baseline.
# Most testbenches end with $finish, so exit codes alone cannot be trusted;
# counting verdict lines catches silent failures and silent test removals.
#
#   ./run_tests.sh             check against tests/expected.txt (CI mode)
#   ./run_tests.sh --baseline  re-record tests/expected.txt from this run
set -u
cd "$(dirname "$0")"
mkdir -p build/test-logs
mode="${1:-check}"

count() {  # $1 = log -> "pass fail"
  local p f
  p=$(grep -aE '\bPASS(ED)?\b' "$1" | wc -l)
  f=$(grep -aE '\bFAIL(ED|URE)?\b' "$1" | grep -avE 'FAIL=0x' | wc -l)
  echo "$p $f"
}

if [ "$mode" = "--baseline" ]; then
  scripts=$(ls *.sh | grep -v '^run_tests\.sh$')
  : > tests/expected.txt.new
  for s in $scripts; do
    log="build/test-logs/${s%.sh}.log"
    timeout 3600 bash "$s" > "$log" 2>&1; rc=$?
    read -r p f < <(count "$log")
    known=$(grep -E "^$s " tests/expected.txt 2>/dev/null | sed -n 's/.*# KNOWN: //p')
    printf '%s %s %s %s%s\n' "$s" "$rc" "$p" "$f" "${known:+ # KNOWN: $known}" | tee -a tests/expected.txt.new
  done
  mv tests/expected.txt.new tests/expected.txt
  exit 0
fi

status=0
while read -r s erc ep ef rest; do
  case "$s" in ''|\#*) continue ;; esac
  log="build/test-logs/${s%.sh}.log"
  timeout 3600 bash "$s" > "$log" 2>&1; rc=$?
  read -r p f < <(count "$log")
  known=$(echo "$rest" | sed -n 's/.*# KNOWN: //p')
  if [ "$rc" = "$erc" ] && [ "$p" = "$ep" ] && [ "$f" = "$ef" ]; then
    if [ -n "$known" ]; then echo "KNOWN   $s  ($known)"; else echo "PASS    $s"; fi
  else
    echo "FAIL    $s  exit=$rc (expected $erc)  PASS lines=$p (expected $ep)  FAIL lines=$f (expected $ef)  log: $log"
    status=1
  fi
done < tests/expected.txt
exit $status
