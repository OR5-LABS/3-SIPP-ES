# verdict.sh — shared verdict check and test runner for Brahmastra (Verilator).
#
# check_run <name> <PASS regex> <command...>
# Runs the command (output shown and saved in sim/<name>.log) and fails unless
# it exits 0, prints a line matching the PASS regex, and prints no
# FAIL / TIMEOUT / MISMATCH / %Error line.
check_run() {
  local name="$1" pat="$2" rc=0; shift 2
  mkdir -p sim
  "$@" 2>&1 | tee "sim/$name.log" || rc=$?     # pipefail: the command's status
  if [[ $rc -ne 0 ]]; then echo "$name: FAILED (exit $rc)"; exit 1; fi
  if grep -aE '\bFAIL|TIMEOUT|MISMATCH|%Error' "sim/$name.log" | grep -avE 'FAIL=0x' | grep -q .; then
    echo "$name: FAILED (failure reported)"; exit 1
  fi
  if ! grep -aqE "$pat" "sim/$name.log"; then
    echo "$name: FAILED (no PASS verdict)"; exit 1
  fi
}

# check_verdict <log> <simulator exit code>
# Retained for backwards compatibility with any scripts that call it directly.
check_verdict() {
  local log="$1" rc="${2:-0}" bad
  if [ ! -s "$log" ]; then
    echo "VERDICT: no simulator output in $log"; return 1
  fi
  if [ "$rc" -ne 0 ]; then
    echo "VERDICT: simulator exited $rc (log: $log)"; return 1
  fi
  bad=$(grep -aEn 'FAIL|TIMEOUT|MISMATCH|FATAL|ERROR|%Error' "$log" | grep -avE 'FAIL=0x' || true)
  if [ -n "$bad" ]; then
    echo "VERDICT: failure lines in $log:"; echo "$bad"; return 1
  fi
  if ! grep -aqE '\bPASS\b' "$log"; then
    echo "VERDICT: no PASS verdict in $log"; return 1
  fi
  echo "VERDICT: ok ($log)"
  return 0
}

# compile <output log> <command...>
compile() {
  local log="$1"; shift
  if ! "$@" > "$log" 2>&1; then
    echo "COMPILE ERROR:"; cat "$log"; return 1
  fi
  grep -viE "sorry|warning" "$log" || true
  return 0
}
