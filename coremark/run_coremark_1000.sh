#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
echo "Building CoreMark for simulation (1000 iterations)..."
./src/build_coremark.sh 1000
echo "Running CoreMark on 3-SIPP-ES simulation..."
# The testbench ends with $finish either way: fail unless it reported PASS,
# CoreMark validated its results, and no failure was reported.
LOG=src/coremark_sim.log
../sim/tb_three_sipp_es +IMEM=src/coremark.hex | tee "$LOG"
if grep -aqE '\[TB\] (FAIL|TIMEOUT)|Errors detected' "$LOG" \
   || ! grep -aqE '^\[TB\] PASS$' "$LOG" \
   || ! grep -aq 'Correct operation validated' "$LOG"; then
  echo "CoreMark: FAIL"; exit 1
fi
echo "CoreMark: PASS"
