#!/usr/bin/env bash
# ./bench.sh [-b coremark|dhrystone] [-f CLK_MHZ]
# Builds the firmware and bitstream (fails if timing is not met), programs the Arty
# A7-100T and records the board's own report in results/. Needs vivado and
# riscv-none-elf-gcc on PATH. Clocks: 40..120 MHz in steps of 5.
set -euo pipefail
D=$(cd "$(dirname "$0")" && pwd); B=coremark; MHZ=60
while getopts b:f: o; do case $o in b) B=$OPTARG;; f) MHZ=$OPTARG;; *) exit 1;; esac; done
O=$D/build/${B}_${MHZ}MHz; mkdir -p "$O" "$D/results"
bash "$D/sw/build.sh" $B -f $MHZ -o "$O/$B.mem"
vivado -mode batch -nojournal -log "$O/build.log" -source "$D/scripts/build.tcl" -tclargs "$O/$B.mem" $MHZ "$O" > /dev/null \
  || { grep -hE '^RESULT|^ERROR' "$O/build.log"; exit 1; }
grep '^RESULT' "$O/build.log" | tee "$D/results/${B}_${MHZ}MHz.timing.txt"
bash "$D/board.sh" "$O/core.bit" "$D/results/${B}_${MHZ}MHz.uart.log" $B
