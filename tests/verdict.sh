# verdict.sh — shared verdict check, sourced by the test scripts.
# Icarus testbenches end with $finish, so vvp exits 0 even when the testbench
# printed FAIL or timed out. check_verdict turns the testbench's own words into
# the script's exit status.
#
#   check_verdict <log> <simulator exit code>
#
# Returns non-zero unless ALL of these hold:
#   * the simulator itself exited 0,
#   * the log contains no FAIL / TIMEOUT / MISMATCH / FATAL / ERROR line,
#   * the log contains a PASS verdict.

check_verdict() {
  local log="$1" rc="${2:-0}" bad
  if [ ! -s "$log" ]; then
    echo "VERDICT: no simulator output in $log"; return 1
  fi
  if [ "$rc" -ne 0 ]; then
    echo "VERDICT: simulator exited $rc (log: $log)"; return 1
  fi
  bad=$(grep -aEn 'FAIL|TIMEOUT|MISMATCH|FATAL|ERROR' "$log" | grep -avE 'FAIL=0x' || true)
  if [ -n "$bad" ]; then
    echo "VERDICT: failure lines in $log:"; echo "$bad"; return 1
  fi
  if ! grep -aqE '\bPASS\b' "$log"; then
    echo "VERDICT: no PASS verdict in $log"; return 1
  fi
  echo "VERDICT: ok ($log)"
  return 0
}

# compile <output log> <iverilog command...> — run Icarus, hide the noisy
# "sorry"/warning lines it always prints for this RTL, but still fail the
# script when the compile itself fails (the old `| grep ... || true` pipeline
# swallowed compile errors).
compile() {
  local log="$1"; shift
  if ! "$@" > "$log" 2>&1; then
    echo "COMPILE ERROR:"; cat "$log"; return 1
  fi
  grep -viE "sorry|warning" "$log" || true
  return 0
}
