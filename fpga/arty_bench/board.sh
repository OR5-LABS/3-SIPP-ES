#!/usr/bin/env bash
# ./board.sh <core.bit> <log file> [coremark|dhrystone]
# Programs the Arty A7-100T and records its UART report. Succeeds only if the board
# itself printed "Correct operation validated".
set -uo pipefail
D=$(cd "$(dirname "$0")" && pwd); BIT=$(realpath "$1"); LOG=$2; B=${3:-coremark}
case $B in coremark) KEY='CoreMark/MHz *:';; dhrystone) KEY='DMIPS/MHz *:';; *) echo "unknown benchmark"; exit 1;; esac
VIVADO=${VIVADO:-vivado}; UART=${UART:-$(bash "$D/scripts/find_uart.sh")} || exit 1
[ -r "$UART" ] || { echo "no permission for $UART"; exit 1; }
stty -F "$UART" 115200 raw -echo -hupcl || exit 1
: > "$LOG"; cat "$UART" > "$LOG" & CAT=$!; trap 'kill $CAT 2>/dev/null' EXIT
W=$(mktemp -d); (cd "$W" && "$VIVADO" -mode batch -nojournal -log p.log -source "$D/scripts/program.tcl" -tclargs "$BIT" >/dev/null 2>&1) \
  || { grep -m5 '^ERROR' "$W/p.log"; echo PROGRAM_FAILED; exit 1; }
for i in $(seq 90); do grep -aq "$KEY" "$LOG" && break; sleep 1; done; sleep 1
tr -d '\r' < "$LOG"
grep -aq 'Correct operation validated' "$LOG" && echo "BOARD: PASS" || { echo "BOARD: FAIL"; exit 1; }
